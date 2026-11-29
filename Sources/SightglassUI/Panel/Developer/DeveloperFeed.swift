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
    case quitProcess(pid: Int32, name: String, port: UInt16)

    var id: String {
        switch self {
        case .restartContainer(let id, _, _): "restart:\(id)"
        case .stopContainer(let id, _, _): "stop:\(id)"
        case .removeWorktree(let path, _): "remove:\(path)"
        case .quitProcess(let pid, _, _): "quit:\(pid)"
        }
    }
}

/// What the developer views read. The live feed wraps `DeveloperMonitor`; previews and tests
/// use `PreviewDeveloperFeed`. Replaced by an adapter over `model.developer` once that store exists.
protocol DeveloperFeed: Sendable {
    /// Snapshots for as long as the stream is iterated; polling stops when it ends.
    func snapshots() -> AsyncStream<DeveloperUpdate>
    /// Carries out a confirmed action.
    func perform(_ action: DeveloperAction) async throws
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

    init(monitor: DeveloperMonitor = DeveloperMonitor(configuration: DeveloperConfiguration(folders: [NSHomeDirectory() + "/Developer"])),
         ports: any PortSource = SystemPortSource()) {
        self.monitor = monitor; self.ports = ports
    }

    func snapshots() -> AsyncStream<DeveloperUpdate> {
        let monitor = monitor, ports = ports
        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                for await snapshot in await monitor.snapshots() {
                    continuation.yield(DeveloperUpdate(snapshot: snapshot, ports: ports.listeningPorts(includeUDP: false)))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func perform(_ action: DeveloperAction) async throws {
        switch action {
        case .restartContainer(let id, _, let runtime):
            try DockerClient(socketPath: runtime.socketPath, timeout: .seconds(30)).restart(id)
        case .stopContainer(let id, _, let runtime):
            try DockerClient(socketPath: runtime.socketPath, timeout: .seconds(30)).stop(id)
        case .removeWorktree(let path, _):
            // Never forced: git refuses a worktree with changes, and that refusal is shown.
            guard let git = GitLocator.locate() else { throw CommandError("git is not installed") }
            let result = try SystemCommandRunner().run(git, ["-C", path, "worktree", "remove", path],
                                                       environment: ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()],
                                                       directory: nil, timeout: .seconds(30))
            guard result.status == 0 else { throw CommandError(String(decoding: result.stderr, as: UTF8.self)) }
        case .quitProcess(let pid, _, _):
            guard kill(pid, SIGTERM) == 0 else { throw CommandError(String(cString: strerror(errno))) }
        }
    }
}

/// Fixed data for previews, renders and tests. Records actions instead of carrying them out.
final class PreviewDeveloperFeed: DeveloperFeed {
    let update: DeveloperUpdate?
    private let performed = Mutex<[DeveloperAction]>([])

    init(_ update: DeveloperUpdate? = DeveloperPreviewData.update) { self.update = update }

    var actions: [DeveloperAction] { performed.withLock { $0 } }

    func snapshots() -> AsyncStream<DeveloperUpdate> {
        let update = update
        return AsyncStream { continuation in
            if let update { continuation.yield(update) }
        }
    }

    func perform(_ action: DeveloperAction) async throws { performed.withLock { $0.append(action) } }
}

/// Owns the developer views' state. `activate()` starts the feed, `deactivate()` stops it.
@MainActor @Observable
final class DeveloperViewModel {
    private(set) var phase: FeedPhase = .loading
    private(set) var update: DeveloperUpdate?
    /// Finished units, newest first, kept while the view model lives (the history store keeps them for good).
    private(set) var finishedUnits: [WorkUnit] = []
    var query = ""
    var pending: DeveloperAction?
    private(set) var lastError: String?
    private(set) var isActive = false

    @ObservationIgnored let feed: any DeveloperFeed
    @ObservationIgnored private var task: Task<Void, Never>?
    /// After this long without an update the values are marked stale.
    @ObservationIgnored var staleAfter: TimeInterval = 10
    @ObservationIgnored private var lastUpdate: Date?

    init(feed: any DeveloperFeed) { self.feed = feed }

    func activate() {
        guard task == nil else { return }
        isActive = true
        let stream = feed.snapshots()
        task = Task { [weak self] in
            for await update in stream {
                self?.receive(update)
            }
        }
    }

    func deactivate() {
        task?.cancel()
        task = nil
        isActive = false
    }

    func receive(_ update: DeveloperUpdate, at now: Date = Date()) {
        self.update = update
        lastUpdate = now
        if !update.snapshot.finishedWorkUnits.isEmpty {
            finishedUnits = Array((update.snapshot.finishedWorkUnits.reversed() + finishedUnits).prefix(100))
        }
        phase = .ready
    }

    /// Marks the values stale when no update came for `staleAfter` seconds.
    func checkStale(now: Date = Date()) {
        guard let last = lastUpdate, phase == .ready, now.timeIntervalSince(last) > staleAfter else { return }
        phase = .stale(since: last)
    }

    func markUnavailable(_ reason: String) { phase = .unavailable(reason) }

    var rows: DeveloperRows { DeveloperRows(update: update, query: query) }

    func confirm() async {
        guard let action = pending else { return }
        pending = nil
        do { try await feed.perform(action); lastError = nil } catch { lastError = "\(error)" }
    }
}
