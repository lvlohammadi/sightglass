import Foundation
import SightglassDeveloper
import SightglassEngine
import Synchronization

/// Where a list's data stands. Every list in the developer views shows one of these.
enum FeedPhase: Equatable {
    case loading
    case ready
    /// The last values, kept on screen dimmed, with the time they stopped updating.
    case stale(since: Date)
    case unavailable(String)
}

/// A change the user asked for. Each goes through `ConfirmationCard` first.
enum DeveloperAction: Equatable, Identifiable {
    case restartContainer(id: String, name: String, runtime: ContainerRuntimeEndpoint)
    case stopContainer(id: String, name: String, runtime: ContainerRuntimeEndpoint)
    case removeWorktree(path: String, branch: String?)
    /// Removal with uncommitted changes, after an explicit override: `git worktree remove --force`.
    /// Confirmed twice; the second card names the number of changed files.
    case removeWorktreeDiscardingChanges(path: String, branch: String?, changedFiles: Int)
    /// A worktree git still lists although its folder is gone: `git worktree remove` run from the
    /// repository, which then only drops git's record of it.
    case removeMissingWorktree(path: String, repositoryRoot: String)
    /// A clean, idle worktree and then its branch: `git worktree remove`, then `git branch -d`
    /// from the repository. The safe delete only: git keeps a branch that is not fully merged.
    case removeWorktreeAndBranch(path: String, branch: String, repositoryRoot: String)
    case quitProcess(pid: Int32, name: String, port: UInt16)
    /// The runtime's own prune command for one category; its output is streamed into the view.
    case prune(kind: PruneKind, runtime: ContainerRuntimeEndpoint, command: PruneCommand, reclaimable: String?)
    /// Starting a stopped container changes nothing that was running, so it needs no confirmation.
    case startContainer(id: String, name: String, runtime: ContainerRuntimeEndpoint)

    /// Whether a second, separate confirmation follows the first.
    var needsSecondConfirmation: Bool { if case .removeWorktreeDiscardingChanges = self { true } else { false } }

    /// Whether the action goes through `ConfirmationCard` first.
    var needsConfirmation: Bool { if case .startContainer = self { false } else { true } }

    var id: String {
        switch self {
        case .startContainer(let id, _, _): "start:\(id)"
        case .restartContainer(let id, _, _): "restart:\(id)"
        case .stopContainer(let id, _, _): "stop:\(id)"
        case .removeWorktree(let path, _): "remove:\(path)"
        case .removeWorktreeDiscardingChanges(let path, _, _): "remove-force:\(path)"
        case .removeMissingWorktree(let path, _): "remove-missing:\(path)"
        case .removeWorktreeAndBranch(let path, _, _): "remove-with-branch:\(path)"
        case .quitProcess(let pid, _, _): "quit:\(pid)"
        case .prune(let kind, let runtime, _, _): "prune:\(kind.rawValue):\(runtime.resolvedPath)"
        }
    }
}

/// What the developer views read. The live feed wraps `DeveloperMonitor`; previews and tests
/// use `PreviewDeveloperFeed`. Replaced by an adapter over `model.developer` once that store exists.
protocol DeveloperFeed: Sendable {
    /// Snapshots for as long as the stream is iterated; polling stops when it ends.
    func snapshots() -> AsyncStream<DeveloperEvent>
    /// Carries out a confirmed action.
    func perform(_ action: DeveloperAction) async throws
    /// The last lines a container wrote, bounded; read only while a view shows them.
    func logTail(containerID: String, runtime: ContainerRuntimeEndpoint) async throws -> [String]
    /// Each runtime's disk use (`/system/df`); slow on the runtime's side, so read on demand.
    func runtimeDisk(_ runtimes: [ContainerRuntimeEndpoint]) async -> [RuntimeDiskRow]
    /// The processes inside a running container; read only while its detail is shown.
    func containerProcesses(containerID: String, runtime: ContainerRuntimeEndpoint) async throws -> [ContainerProcess]
    /// Runs a confirmed prune command, handing each output line to `line`; returns the exit status.
    func prune(_ command: PruneCommand, line: @escaping @Sendable (String) -> Void) async throws -> Int32
    /// The current Kubernetes context through `kubectl`; nil when it is not installed or no context is set.
    func kubernetes() async -> KubernetesState?
}

/// One runtime's disk use, or why it could not be read.
struct RuntimeDiskRow: Identifiable, Sendable {
    var id: String { runtime.resolvedPath }
    var runtime: ContainerRuntimeEndpoint
    var disk: Reading<RuntimeDisk>
}

extension DeveloperFeed {
    func kubernetes() async -> KubernetesState? {
        await Task.detached(priority: .utility) { KubernetesReader.installed()?.read() }.value
    }

    func containerProcesses(containerID: String, runtime: ContainerRuntimeEndpoint) async throws -> [ContainerProcess] {
        if runtime.kind == .appleContainer { throw CommandError(String(localized: "Apple container does not list the processes inside a container")) }
        return try await Task.detached(priority: .utility) {
            try DockerClient(socketPath: runtime.socketPath, timeout: .seconds(5)).processes(containerID)
        }.value
    }

    func prune(_ command: PruneCommand, line: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        try await StreamingCommand.run(command.executable, command.arguments,
                                       environment: ["PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", "HOME": NSHomeDirectory()], line: line)
    }

    func logTail(containerID: String, runtime: ContainerRuntimeEndpoint) async throws -> [String] {
        try await Task.detached(priority: .utility) {
            if let apple = appleRuntime(runtime) { return try apple.logTail(containerID, tail: 200) }
            return try DockerClient(socketPath: runtime.socketPath, timeout: .seconds(5)).logTail(containerID, tail: 200)
        }.value
    }

    func runtimeDisk(_ runtimes: [ContainerRuntimeEndpoint]) async -> [RuntimeDiskRow] {
        await Task.detached(priority: .utility) {
            runtimes.map { r in
                if r.kind == .appleContainer {
                    return RuntimeDiskRow(runtime: r, disk: .unavailable(String(localized: "Apple container does not report its disk use")))
                }
                do { return RuntimeDiskRow(runtime: r, disk: .measured(try DockerClient(socketPath: r.socketPath, timeout: .seconds(60)).diskUsage())) }
                catch { return RuntimeDiskRow(runtime: r, disk: .unavailable("\(error)")) }
            }
        }.value
    }
}

/// What a feed's stream carries.
enum DeveloperEvent: Sendable {
    case update(DeveloperUpdate)
    case unavailable(String)
    /// Nothing new as of this moment, from a feed that is still checking: the view model uses
    /// it to notice that its values have stopped updating.
    case idle(Date)
}

/// One update: the module's snapshot plus every listening port.
struct DeveloperUpdate: Sendable {
    var snapshot: DeveloperSnapshot
    var ports: [ListeningPort]
}

/// The real Mac: `DeveloperMonitor` plus the engine's port source. Nothing runs until a view iterates.
final class LiveDeveloperFeed: DeveloperFeed {
    let monitor: DeveloperMonitor
    private let ports: any PortSource

    init(monitor: DeveloperMonitor = DeveloperMonitor(configuration: DeveloperConfiguration(folders: ScanFolders.paths())),
         ports: any PortSource = SystemPortSource()) {
        self.monitor = monitor; self.ports = ports
    }

    func snapshots() -> AsyncStream<DeveloperEvent> {
        let monitor = monitor, ports = ports
        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                for await snapshot in await monitor.snapshots() {
                    continuation.yield(.update(DeveloperUpdate(snapshot: snapshot, ports: ports.listeningPorts(includeUDP: false))))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func perform(_ action: DeveloperAction) async throws { try await DeveloperActions.perform(action) }
}

/// Apple's `container` tool for an endpoint of that kind (the endpoint's path is the binary).
func appleRuntime(_ endpoint: ContainerRuntimeEndpoint) -> AppleContainerRuntime? {
    endpoint.kind == .appleContainer ? AppleContainerRuntime(executable: endpoint.socketPath) : nil
}

/// Carries out confirmed actions against the real Mac.
enum DeveloperActions {
    static func perform(_ action: DeveloperAction) async throws {
        switch action {
        case .startContainer(let id, _, let runtime):
            if let apple = appleRuntime(runtime) { try apple.start(id) } else {
                try DockerClient(socketPath: runtime.socketPath, timeout: .seconds(30)).start(id)
            }
        case .restartContainer(let id, _, let runtime):
            if let apple = appleRuntime(runtime) { try apple.restart(id) } else {
                try DockerClient(socketPath: runtime.socketPath, timeout: .seconds(30)).restart(id)
            }
        case .stopContainer(let id, _, let runtime):
            if let apple = appleRuntime(runtime) { try apple.stop(id) } else {
                try DockerClient(socketPath: runtime.socketPath, timeout: .seconds(30)).stop(id)
            }
        case .removeWorktree(let path, _), .removeWorktreeDiscardingChanges(let path, _, _):
            // Forced only after the two confirmations of the override; otherwise git refuses a
            // worktree with changes, and that refusal is shown.
            guard let git = GitLocator.locate() else { throw CommandError(String(localized: "git is not installed")) }
            let force = action.needsSecondConfirmation ? ["--force"] : []
            let result = try SystemCommandRunner().run(git, ["-C", path, "worktree", "remove"] + force + [path],
                                                       environment: ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()],
                                                       directory: nil, timeout: .seconds(30))
            guard result.status == 0 else { throw CommandError(String(decoding: result.stderr, as: UTF8.self)) }
        case .removeMissingWorktree(let path, let repositoryRoot):
            // The worktree's own folder is gone, so git runs from the repository that lists it.
            guard let git = GitLocator.locate() else { throw CommandError(String(localized: "git is not installed")) }
            let result = try SystemCommandRunner().run(git, ["-C", repositoryRoot, "worktree", "remove", path],
                                                       environment: ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()],
                                                       directory: nil, timeout: .seconds(30))
            guard result.status == 0 else { throw CommandError(String(decoding: result.stderr, as: UTF8.self)) }
        case .removeWorktreeAndBranch(let path, let branch, let repositoryRoot):
            guard let git = GitLocator.locate() else { throw CommandError(String(localized: "git is not installed")) }
            try removeWorktreeAndBranch(path: path, branch: branch, repositoryRoot: repositoryRoot, git: git, runner: SystemCommandRunner())
        case .quitProcess(let pid, _, _):
            guard kill(pid, SIGTERM) == 0 else { throw CommandError(String(cString: strerror(errno))) }
        case .prune(_, _, let command, _):
            // The views run prunes through the feed, to stream the output; this path only reports.
            let status = try await StreamingCommand.run(command.executable, command.arguments) { _ in }
            guard status == 0 else { throw CommandError(String(localized: "\(command.displayString) exited with status \(String(status))")) }
        }
    }
}

extension DeveloperActions {
    /// The two git command lines of "Remove worktree and branch…", in the order they run. The
    /// branch goes with `-d`, git's safe delete: never `-D`, and nothing here is ever forced.
    static func worktreeAndBranchSteps(path: String, branch: String, repositoryRoot: String) -> [[String]] {
        [["-C", path, "worktree", "remove", path], ["-C", repositoryRoot, "branch", "-d", branch]]
    }

    /// Removes the worktree, then asks git to delete its branch. When git refuses the worktree
    /// nothing else runs. When git refuses the branch (not fully merged) the worktree is already
    /// removed, and git's own message is thrown as the result; nothing is retried.
    static func removeWorktreeAndBranch(path: String, branch: String, repositoryRoot: String, git: String,
                                        runner: any CommandRunning) throws {
        let steps = worktreeAndBranchSteps(path: path, branch: branch, repositoryRoot: repositoryRoot)
        let environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        let removed = try runner.run(git, steps[0], environment: environment, directory: nil, timeout: .seconds(30))
        guard removed.status == 0 else { throw CommandError(String(decoding: removed.stderr, as: UTF8.self)) }
        let deleted = try runner.run(git, steps[1], environment: environment, directory: nil, timeout: .seconds(30))
        guard deleted.status == 0 else {
            let said = String(decoding: deleted.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let message = said.isEmpty ? String(localized: "git branch -d exited with status \(String(deleted.status))") : said
            throw CommandError(String(localized: "The worktree was removed; git kept branch \(branch): \(message)"))
        }
    }
}

/// Fixed data for previews, renders and tests. Records actions instead of carrying them out.
final class PreviewDeveloperFeed: DeveloperFeed {
    let update: DeveloperUpdate?
    private let performed = Mutex<[DeveloperAction]>([])

    init(_ update: DeveloperUpdate? = DeveloperPreviewData.update) { self.update = update }

    var actions: [DeveloperAction] { performed.withLock { $0 } }

    func snapshots() -> AsyncStream<DeveloperEvent> {
        let update = update
        return AsyncStream { continuation in
            if let update { continuation.yield(.update(update)) }
        }
    }

    func perform(_ action: DeveloperAction) async throws { performed.withLock { $0.append(action) } }

    /// The processes `containerProcesses` returns.
    static let sampleProcesses = [ContainerProcess(pid: "1", parentPid: "0", command: "postgres -c config_file=/etc/postgresql.conf", time: "00:00:04"),
                                  ContainerProcess(pid: "27", parentPid: "1", command: "postgres: checkpointer", time: "00:00:00"),
                                  ContainerProcess(pid: "28", parentPid: "1", command: "postgres: walwriter", time: "00:00:01")]

    func containerProcesses(containerID: String, runtime: ContainerRuntimeEndpoint) async throws -> [ContainerProcess] { Self.sampleProcesses }

    func kubernetes() async -> KubernetesState? { DeveloperPreviewData.kubernetes }

    /// Records the command and answers with fixed lines; nothing runs.
    func prune(_ command: PruneCommand, line: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        performed.withLock { $0.append(.prune(kind: .buildCache, runtime: DeveloperPreviewData.runtime, command: command, reclaimable: nil)) }
        ["Deleted build cache objects:", "q1w2e3r4t5y6", "Total reclaimed space: 222.4MB"].forEach(line)
        return 0
    }

    /// The lines `logTail` returns.
    static let sampleLog = ["2026-11-29T10:00:01Z ready to accept connections", "2026-11-29T10:00:05Z checkpoint complete"]

    func logTail(containerID: String, runtime: ContainerRuntimeEndpoint) async throws -> [String] { Self.sampleLog }

    func runtimeDisk(_ runtimes: [ContainerRuntimeEndpoint]) async -> [RuntimeDiskRow] {
        runtimes.map { RuntimeDiskRow(runtime: $0, disk: .measured(DeveloperPreviewData.disk)) }
    }
}

/// Owns the developer views' state. `activate()` starts the feed, `deactivate()` stops it.
@MainActor @Observable
final class DeveloperViewModel {
    private(set) var phase: FeedPhase = .loading
    private(set) var update: DeveloperUpdate?
    /// Finished units, newest first, kept while the view model lives (the history store keeps them for good).
    private(set) var finishedUnits: [WorkUnit] = []
    var query = ""
    /// The action waiting for confirmation. A different action always starts at its first card:
    /// an override accepted for one worktree never carries over to another.
    var pending: DeveloperAction? {
        didSet { if pending != oldValue { firstStepAccepted = false } }
    }
    private(set) var lastError: String?
    private(set) var isActive = false

    @ObservationIgnored let feed: any DeveloperFeed
    /// Reads the feed while active; tests await it when the feed ends.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// After this long without an update the values are marked stale.
    @ObservationIgnored var staleAfter: TimeInterval = 10
    @ObservationIgnored private var lastUpdate: Date?
    /// When the feed was last started: the wait for an update is counted from then at the
    /// earliest, so values kept from an earlier opening are not stale the moment a view reopens.
    @ObservationIgnored private var activatedAt: Date?
    /// The last update of this activation, and the time between its last few updates.
    @ObservationIgnored private var previousUpdate: Date?
    @ObservationIgnored private var recentGaps: [TimeInterval] = []
    /// False in renders, whose fixed data never updates and is not stale for that.
    @ObservationIgnored var watchesForStale = true
    /// When each agent session was first seen in its state, from the snapshots received.
    @ObservationIgnored private(set) var agentClock = AgentStateClock()

    init(feed: any DeveloperFeed) { self.feed = feed }

    func activate() {
        guard task == nil else { return }
        isActive = true
        activatedAt = Date()
        previousUpdate = nil
        recentGaps = []
        let stream = feed.snapshots()
        task = Task { [weak self] in
            for await event in stream {
                switch event {
                case .update(let update): self?.receive(update)
                case .unavailable(let reason): self?.markUnavailable(reason)
                case .idle(let now): self?.feedIsIdle(at: now)
                }
            }
        }
    }

    func deactivate() {
        task?.cancel()
        task = nil
        isActive = false
    }

    /// Starts the feed again after it went stale or failed; the panel's Retry button.
    func retry() {
        deactivate()
        phase = .loading
        activate()
    }

    func receive(_ update: DeveloperUpdate, at now: Date = Date()) {
        // Before `update` is set, so the rows drawn for it already have this snapshot's times.
        agentClock.record(update.snapshot.agents, at: update.snapshot.takenAt)
        self.update = update
        if let previous = previousUpdate, now > previous {
            recentGaps = Array((recentGaps + [now.timeIntervalSince(previous)]).suffix(5))
        }
        previousUpdate = now
        lastUpdate = now
        // A snapshot can arrive twice (what the store already held, then the stream's first
        // delivery of it): a unit already kept is not listed again.
        let kept = Set(finishedUnits.map(\.id))
        let new = update.snapshot.finishedWorkUnits.filter { !kept.contains($0.id) }
        if !new.isEmpty {
            finishedUnits = Array((new.reversed() + finishedUnits).prefix(100))
        }
        phase = .ready
    }

    /// How long without an update before the values are stale: `staleAfter`, or three times the
    /// slowest of the last few reads where that is longer, so a Mac whose reads are slow is not
    /// marked stale between two of them.
    var staleThreshold: TimeInterval { max(staleAfter, 3 * (recentGaps.max() ?? 0)) }

    /// Marks the values stale when no update came for `staleThreshold` seconds. The next
    /// update makes them current again.
    func checkStale(now: Date = Date()) {
        guard let last = lastUpdate, phase == .ready else { return }
        let waitingSince = max(last, activatedAt ?? last)
        guard now.timeIntervalSince(waitingSince) > staleThreshold else { return }
        phase = .stale(since: last)
    }

    /// The feed looked and had nothing new: the moment to check how old the values are.
    func feedIsIdle(at now: Date) {
        if watchesForStale { checkStale(now: now) }
    }

    func markUnavailable(_ reason: String) { phase = .unavailable(reason) }

    /// The store behind the feed stopped refreshing at `since`.
    func markStale(since: Date) { phase = .stale(since: since) }

    /// The owner's choices (Settings › Developer). The view that owns the model hands them over
    /// and keeps them current; the panel and the area read them here, never from the defaults.
    var settings = DeveloperSettings()

    var rows: DeveloperRows { DeveloperRows(update: update, query: query, settings: settings, clock: agentClock) }

    /// The finished builds, tests and installs as the recent list shows them, newest first.
    var workUnitRows: [WorkUnitRow] { WorkUnitRow.rows(finishedUnits, query: query) }

    /// Asks for an action: destructive ones wait for `confirm()`, others run at once.
    func request(_ action: DeveloperAction) async {
        guard action.needsConfirmation else {
            do { try await feed.perform(action); lastError = nil } catch { lastError = "\(error)" }
            return
        }
        pending = action
    }

    /// Runtime disk use, read when a view asks (on open and every minute while it stays open).
    private(set) var disk: [RuntimeDiskRow] = []

    /// Sets the disk rows directly, for renders and tests.
    func receiveDisk(_ rows: [RuntimeDiskRow]) { disk = rows }

    /// The current Kubernetes context, read with the disk use; nil hides the section.
    private(set) var kubernetes: KubernetesState?

    func refreshKubernetes() async { kubernetes = await feed.kubernetes() }

    /// Sets the Kubernetes state directly, for renders and tests.
    func receiveKubernetes(_ state: KubernetesState?) { kubernetes = state }

    func refreshDisk() async {
        let runtimes = update?.snapshot.runtimes.filter { $0.error == nil }.map(\.endpoint) ?? []
        disk = runtimes.isEmpty ? [] : await feed.runtimeDisk(runtimes)
    }

    /// Everything the runtimes say they could free; nil while unknown.
    var reclaimableInRuntimes: Reading<UInt64>? {
        guard !disk.isEmpty else { return nil }
        return disk.reduce(Reading<UInt64>.measured(0)) { total, row in total.combined(with: row.disk.value?.reclaimable ?? .unavailable(row.disk.reason ?? ""), +) }
    }

    /// Set once the first of two confirmations was accepted.
    private(set) var firstStepAccepted = false

    /// The card to show for `pending`: the first, or the second of an override.
    var pendingConfirmation: Confirmation? {
        guard let pending else { return nil }
        return firstStepAccepted ? Confirmation.second(pending) ?? .of(pending) : .of(pending)
    }

    func cancelPending() { pending = nil; firstStepAccepted = false }

    /// The branch the pending worktree removal may delete as well, or nil when that is not
    /// offered: decided from the worktree as the last snapshot has it, whatever the search shows.
    var pendingBranch: (branch: String, repositoryRoot: String)? {
        guard let pending else { return nil }
        let path: String
        switch pending {
        case .removeWorktree(let p, _), .removeWorktreeAndBranch(let p, _, _): path = p
        default: return nil
        }
        guard let row = DeveloperRows(update: update, query: "").worktrees.first(where: { $0.id == path }),
              let branch = row.branchToRemove else { return nil }
        return (branch, row.repositoryRoot)
    }

    /// Whether the pending removal also deletes the branch.
    var pendingRemovesBranch: Bool { if case .some(.removeWorktreeAndBranch) = pending { true } else { false } }

    /// Switches the pending removal between keeping its branch and deleting it. The card is
    /// rebuilt from the new action, so both command lines are listed before anything runs.
    func setPendingRemovesBranch(_ on: Bool) {
        guard let pending, let offer = pendingBranch else { return }
        switch pending {
        case .removeWorktree(let path, _):
            if on { self.pending = .removeWorktreeAndBranch(path: path, branch: offer.branch, repositoryRoot: offer.repositoryRoot) }
        case .removeWorktreeAndBranch(let path, let branch, _):
            if !on { self.pending = .removeWorktree(path: path, branch: branch) }
        default:
            break
        }
    }

    /// The checkbox on a plain worktree removal's card: "Also delete branch …".
    var pendingBranchOption: ConfirmationOption? {
        guard let offer = pendingBranch else { return nil }
        return ConfirmationOption(label: String(localized: "Also delete branch \(offer.branch)"), isOn: pendingRemovesBranch,
                                  set: { [weak self] on in self?.setPendingRemovesBranch(on) })
    }

    /// The command a prune ran and its output so far, streamed line by line.
    private(set) var pruneOutput: [String] = []
    private(set) var pruneRunning = false

    func confirm() async {
        guard let action = pending else { return }
        if action.needsSecondConfirmation && !firstStepAccepted {
            firstStepAccepted = true
            return
        }
        pending = nil
        firstStepAccepted = false
        if case .prune(_, _, let command, _) = action {
            pruneOutput = ["$ " + command.displayString]
            pruneRunning = true
            defer { pruneRunning = false }
            do {
                let status = try await feed.prune(command) { [weak self] line in Task { @MainActor in self?.pruneOutput.append(line) } }
                // Lines are appended on the main actor; let them land before the status line.
                await Task.yield()
                pruneOutput.append(status == 0 ? String(localized: "Done.") : String(localized: "Exited with status \(String(status))."))
                lastError = nil
            } catch { lastError = "\(error)"; pruneOutput.append("\(error)") }
            await refreshDisk()
            return
        }
        do { try await feed.perform(action); lastError = nil } catch { lastError = "\(error)" }
    }
}

/// The app's developer store (`model.developer`) as a feed. Activating the stream activates the
/// store, so it polls only while a developer view is open; ports are read with each new snapshot.
final class StoreDeveloperFeed: DeveloperFeed {
    let store: ModuleStore<DeveloperSnapshot>
    private let ports: any PortSource

    init(store: ModuleStore<DeveloperSnapshot>, ports: any PortSource = SystemPortSource()) {
        self.store = store; self.ports = ports
    }

    func snapshots() -> AsyncStream<DeveloperEvent> {
        let store = store, ports = ports
        return AsyncStream { continuation in
            let task = Task { @MainActor in
                store.activate()
                var delivered: Date?
                var idleChecks = 0
                while !Task.isCancelled {
                    if case .unavailable(let reason) = store.state { continuation.yield(.unavailable(reason)) }
                    if let value = store.value, let at = store.updatedAt, at != delivered {
                        delivered = at
                        idleChecks = 0
                        let open = await Task.detached(priority: .utility) { ports.listeningPorts(includeUDP: false) }.value
                        DeveloperPortCache.latest = open
                        continuation.yield(.update(DeveloperUpdate(snapshot: value, ports: open)))
                    } else {
                        // This loop already looks twice a second; every fourth look without
                        // news tells the view model, which then notices a read that hangs.
                        idleChecks += 1
                        if idleChecks % 4 == 0 { continuation.yield(.idle(Date())) }
                    }
                    // Checks the store's own timestamp; the store itself reads every 2 s.
                    try? await Task.sleep(for: .milliseconds(500))
                }
                store.deactivate()
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func perform(_ action: DeveloperAction) async throws { try await DeveloperActions.perform(action) }

    /// What the store already holds, so a view drawn right away shows it instead of "loading".
    /// Ports are the last list read (views are rebuilt often; reading ports each time would cost).
    @MainActor var current: DeveloperUpdate? {
        store.value.map { DeveloperUpdate(snapshot: $0, ports: DeveloperPortCache.latest) }
    }
}

/// The last listening ports a developer view read.
@MainActor enum DeveloperPortCache {
    static var latest: [ListeningPort] = []
}
