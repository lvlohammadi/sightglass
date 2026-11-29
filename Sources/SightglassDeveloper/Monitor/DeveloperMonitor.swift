import Foundation
import SightglassEngine

/// Everything the developer module knows at one moment.
public struct DeveloperSnapshot: Sendable, Codable, Equatable {
    /// Wall-clock time of the poll.
    public var takenAt: Date
    /// Monotonic seconds since the previous poll; rates are over this window. Nil on the first poll.
    public var windowSeconds: Double?
    /// Every worktree found, with git state and activity.
    public var worktrees: [Worktree]
    /// Running coding-agent sessions.
    public var agents: [AgentSession]
    /// Container runtimes and their containers.
    public var runtimes: [RuntimeState]
    /// Set when git is not installed; worktrees are then empty.
    public var gitUnavailableReason: String?
    /// Builds, test runs, installs, pulls, agent and simulator sessions still running.
    public var workUnits: [WorkUnit] = []
    /// Units that ended since the previous snapshot, for the history store to record.
    public var finishedWorkUnits: [WorkUnit] = []

    /// An empty snapshot.
    public static func empty(at date: Date = Date()) -> DeveloperSnapshot {
        DeveloperSnapshot(takenAt: date, windowSeconds: nil, worktrees: [], agents: [], runtimes: [], gitUnavailableReason: nil)
    }

    /// A value with every field given.
    public init(takenAt: Date, windowSeconds: Double? = nil, worktrees: [Worktree], agents: [AgentSession], runtimes: [RuntimeState], gitUnavailableReason: String? = nil, workUnits: [WorkUnit] = [], finishedWorkUnits: [WorkUnit] = []) {
        self.takenAt = takenAt
        self.windowSeconds = windowSeconds
        self.worktrees = worktrees
        self.agents = agents
        self.runtimes = runtimes
        self.gitUnavailableReason = gitUnavailableReason
        self.workUnits = workUnits
        self.finishedWorkUnits = finishedWorkUnits
    }
}

/// How often each part is read while something is watching.
public struct DeveloperConfiguration: Sendable, Equatable {
    /// Folders the user added; repositories are found up to three levels down.
    public var folders: [String]
    /// Agents, container statistics and the activity map.
    public var interval: Duration
    /// Worktree git state (PRD: slow tier, 10 to 60 seconds).
    public var gitInterval: Duration
    /// How often to look for a runtime socket while none is found.
    public var runtimeProbeInterval: Duration
    /// How often folders the user added are rescanned for new repositories.
    public var folderScanInterval: Duration
    /// Whether worktree sizes are measured (lazily, at low priority).
    public var measureSizes: Bool
    /// Folders never read: repositories inside them are not discovered, from folders or from processes.
    public var excludedPaths: [String]
    /// Where Xcode's DerivedData is; nil means Xcode's own setting or its default.
    public var derivedDataRoot: String? = nil

    /// A configuration; the defaults poll every 2 s and read git every 15 s.
    public init(folders: [String] = [], interval: Duration = .seconds(2), gitInterval: Duration = .seconds(15),
                runtimeProbeInterval: Duration = .seconds(10), folderScanInterval: Duration = .seconds(60),
                measureSizes: Bool = true, excludedPaths: [String] = []) {
        self.folders = folders; self.interval = interval; self.gitInterval = gitInterval
        self.runtimeProbeInterval = runtimeProbeInterval; self.folderScanInterval = folderScanInterval
        self.measureSizes = measureSizes; self.excludedPaths = excludedPaths
    }
}

/// Watches worktrees, agent sessions and container runtimes.
///
/// Nothing runs until someone watches: `snapshots()` starts polling with the first
/// stream and stops when the last stream ends. `poll()` reads once without a timer.
/// With no runtime, repository or agent present a poll is a process sweep and a
/// few `stat` calls: no socket is opened and no git process is started.
public actor DeveloperMonitor {
    /// The current configuration.
    public private(set) var configuration: DeveloperConfiguration
    private let processes: any ProcessSource
    private let portSource: any PortSource
    private let git: GitReader?
    private let scanner: WorktreeScanner?
    private let locator: ContainerRuntimeLocator
    private let sampler: ContainerSampler
    private let detector: AgentSessionDetector
    private let clock: any EngineClock

    private var classifier = OwnerClassifier()
    private var resolver = WorktreeResolver()
    private var lastSweep: ProcessSweep?
    private var lastSweepAt: MonotonicTime?
    private var endpoints: [ContainerRuntimeEndpoint] = []
    private var lastProbe: MonotonicTime?
    private var lastGit: MonotonicTime?
    private var lastFolderScan: MonotonicTime?
    private var folderRoots: [String] = []
    private var worktrees: [Worktree] = []
    private var latest: DeveloperSnapshot?
    private let workUnits: WorkUnitTracker?
    /// Apple's `container` tool when installed; nil otherwise, and then nothing about it is read.
    private let appleContainer: AppleContainerRuntime?
    private var recentUnits: [WorkUnit] = []
    /// Finished units kept in memory for `previousSimilarRun(to:)`.
    public static let recentUnitLimit = 500
    private let statusPolicy: StatusPolicy

    private var watchers: [UUID: AsyncStream<DeveloperSnapshot>.Continuation] = [:]
    private var loop: Task<Void, Never>?

    /// A monitor over the given sources; the defaults read this Mac.
    public init(configuration: DeveloperConfiguration = DeveloperConfiguration(),
                processes: any ProcessSource = SystemProcessSource(),
                ports: any PortSource = SystemPortSource(),
                git: GitReader? = GitReader.system(),
                sizes: WorktreeSizeCache = WorktreeSizeCache(),
                locator: ContainerRuntimeLocator = ContainerRuntimeLocator(),
                sampler: ContainerSampler = ContainerSampler(),
                detector: AgentSessionDetector = AgentSessionDetector(),
                statusPolicy: StatusPolicy = StatusPolicy(),
                workUnits: WorkUnitTracker? = WorkUnitTracker(),
                appleContainer: AppleContainerRuntime? = AppleContainerRuntime(),
                clock: any EngineClock = SystemClock()) {
        self.statusPolicy = statusPolicy
        self.workUnits = workUnits
        self.appleContainer = appleContainer
        self.configuration = configuration
        self.processes = processes
        self.portSource = ports
        self.git = git
        self.scanner = git.map { WorktreeScanner(git: $0, sizes: sizes) }
        self.locator = locator
        self.sampler = sampler
        self.detector = detector
        self.clock = clock
    }

    /// True while at least one stream is being watched.
    public var isPolling: Bool { loop != nil }

    /// The most recent snapshot, if any poll has run.
    public var current: DeveloperSnapshot? { latest }

    /// Replaces the user's folders; they are scanned on the next poll. The same list again
    /// changes nothing, so a caller may pass the current setting before every poll.
    public func setFolders(_ folders: [String]) {
        guard folders != configuration.folders else { return }
        configuration.folders = folders
        lastFolderScan = nil
        lastGit = nil
    }

    /// A stream of snapshots, one per `configuration.interval`, for as long as it is iterated.
    public func snapshots() -> AsyncStream<DeveloperSnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<DeveloperSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeWatcher(id) }
        }
        watchers[id] = continuation
        if let latest { continuation.yield(latest) }
        startIfNeeded()
        return stream
    }

    private func removeWatcher(_ id: UUID) {
        watchers[id] = nil
        if watchers.isEmpty {
            loop?.cancel()
            loop = nil
        }
    }

    private func startIfNeeded() {
        guard loop == nil else { return }
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let snapshot = await self.poll()
                await self.publish(snapshot)
                let interval = await self.configuration.interval
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func publish(_ snapshot: DeveloperSnapshot) {
        for continuation in watchers.values { continuation.yield(snapshot) }
    }

    /// Reads once. Rates cover the time since the previous poll; on the first poll they are unavailable.
    public func poll() async -> DeveloperSnapshot {
        let now = clock.now()
        let sweep = processes.sweep(includeThreads: false)
        let elapsed = lastSweepAt.map { now.seconds(since: $0) } ?? 0
        let window = ProcessWindow(previous: lastSweep, current: sweep, elapsedSeconds: elapsed)
        lastSweep = sweep
        lastSweepAt = now
        let classification = classifier.classify(sweep.processes)

        // Agents, and units of work (events between polls, this sweep for what they missed).
        let agents = detector.sessions(in: window, classification: classification, resolver: &resolver)
        workUnits?.ingest(sweep, classification: classification)
        let finishedUnits = workUnits?.drainFinished() ?? []
        recentUnits.append(contentsOf: finishedUnits)
        if recentUnits.count > Self.recentUnitLimit { recentUnits.removeFirst(recentUnits.count - Self.recentUnitLimit) }

        // Runtimes: look for sockets only now and then while none is found.
        if endpoints.isEmpty {
            if lastProbe.map({ now.seconds(since: $0) >= Self.seconds(configuration.runtimeProbeInterval) }) ?? true {
                endpoints = locator.locate()
                lastProbe = now
            }
        }
        var runtimes: [RuntimeState] = []
        for endpoint in endpoints {
            var state = sampler.sample(endpoint)
            if let key = endpoint.kind.ownerKey {
                state.hostCost = window.hostCost(ownerKey: key, owners: classification.owners)
            }
            runtimes.append(state)
        }
        if let apple = appleContainer {
            var state = apple.sample()
            state.hostCost = window.hostCost(ownerKey: ContainerRuntimeEndpoint.Kind.appleContainer.ownerKey ?? "", owners: classification.owners)
            runtimes.append(state)
        }
        // A runtime that went away is looked for again on the next probe.
        if runtimes.contains(where: { $0.error != nil && $0.endpoint.kind != .appleContainer }) {
            endpoints = locator.locate()
            lastProbe = now
        }

        // Worktrees: git state on the slow tier; the activity map every poll.
        if let scanner {
            if lastGit.map({ now.seconds(since: $0) >= Self.seconds(configuration.gitInterval) }) ?? true {
                if !configuration.folders.isEmpty,
                   lastFolderScan.map({ now.seconds(since: $0) >= Self.seconds(configuration.folderScanInterval) }) ?? true {
                    folderRoots = RepositoryDiscovery.worktreeRoots(inFolders: configuration.folders)
                    lastFolderScan = now
                }
                resolver.invalidate()
                let fromProcesses = RepositoryDiscovery.worktreeRoots(
                    fromWorkingDirectories: sweep.processes.compactMap(\.workingDirectory), resolver: &resolver)
                let excluded = configuration.excludedPaths.map(Paths.real)
                let candidates = (folderRoots + fromProcesses).filter { c in !excluded.contains { Paths.contains($0, c) } }
                // Worktrees with a process in them are refreshed every time; the rest take turns.
                let known = worktrees.filter { !$0.isPrunable }.map(\.path)
                let cwds = sweep.processes.compactMap(\.workingDirectory)
                let active = Set(cwds.compactMap { Paths.deepest(containing: $0, in: known + fromProcesses) })
                statusPolicy.begin(active: active, candidates: known)
                worktrees = candidates.isEmpty ? [] : await scanner.scan(candidates: candidates,
                                                                         measureSizes: configuration.measureSizes,
                                                                         policy: statusPolicy, excluded: excluded)
                DerivedData.attach(DerivedData.folders(in: derivedDataRoot), to: &worktrees,
                                   sizes: configuration.measureSizes ? scanner.sizes : nil)
                lastGit = now
            } else if configuration.measureSizes {
                for i in worktrees.indices where !worktrees[i].isPrunable {
                    let (size, at) = scanner.sizes.size(of: worktrees[i].path)
                    worktrees[i].size = size; worktrees[i].sizeMeasuredAt = at
                }
                DerivedData.attach(DerivedData.folders(in: derivedDataRoot), to: &worktrees, sizes: scanner.sizes)
            }
        }
        var mapped = worktrees
        if !mapped.isEmpty {
            var containers = runtimes.flatMap(\.containers)
            let ports = portSource.listeningPorts(includeUDP: false)
            ActivityMapper.apply(processes: sweep.processes, owners: classification.owners, ports: ports,
                                 worktrees: &mapped, containers: &containers)
            let byID = Dictionary(containers.map { ($0.id, $0.worktree) }, uniquingKeysWith: { a, _ in a })
            for r in runtimes.indices {
                for c in runtimes[r].containers.indices {
                    runtimes[r].containers[c].worktree = byID[runtimes[r].containers[c].id] ?? nil
                }
            }
        }

        let snapshot = DeveloperSnapshot(
            takenAt: Date(), windowSeconds: window.previous == nil ? nil : elapsed,
            worktrees: mapped, agents: agents, runtimes: runtimes,
            gitUnavailableReason: git == nil ? "git is not installed (looked in \(GitLocator.candidates.joined(separator: ", ")))" : nil,
            workUnits: workUnits?.active ?? [], finishedWorkUnits: finishedUnits)
        latest = snapshot
        return snapshot
    }

    /// The most recent finished unit like `unit` (same kind, worktree and command shape, or
    /// failing that the same tool and first word) among the last `recentUnitLimit`.
    public func previousSimilarRun(to unit: WorkUnit) -> WorkUnitHistory.Match? {
        WorkUnitHistory.previous(similarTo: unit, in: recentUnits)
    }

    /// Finished units still in memory, oldest first.
    public var recentWorkUnits: [WorkUnit] { recentUnits }

    private var derivedDataRoot: String { configuration.derivedDataRoot ?? DerivedData.defaultRoot() }

    static func seconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}
