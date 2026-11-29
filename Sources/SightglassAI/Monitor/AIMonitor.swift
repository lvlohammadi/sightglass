import Foundation
import SightglassDeveloper
import SightglassEngine

/// A running coding-agent session, as `SightglassDeveloper` found it. Linked here, not detected again.
public struct AgentLink: Sendable, Codable, Equatable, Identifiable {
    /// `AgentSession.id`.
    public var id: String
    /// "Claude Code" …
    public var tool: String
    /// The engine's key, such as `claude-code`.
    public var toolKey: String
    /// The session's root process.
    public var pid: Int32
    /// The coding tool whose usage it counts against, when known.
    public var codingTool: CodingTool?

    /// A link to `session`.
    public init(_ session: AgentSession) {
        id = session.id; tool = session.tool; toolKey = session.toolKey; pid = session.pid
        codingTool = CodingTool.allCases.first { $0.agentKeys.contains(session.toolKey) }
    }
}

/// Where the AI module gets running agent sessions: the developer module's latest snapshot.
public protocol AgentSessionProviding: Sendable {
    /// Sessions running now.
    func currentSessions() async -> [AgentSession]
}

/// Reads agent sessions from a `DeveloperMonitor` without polling it: its latest snapshot, if any.
public struct DeveloperMonitorAgents: AgentSessionProviding {
    private let monitor: DeveloperMonitor
    /// Links to `monitor`.
    public init(_ monitor: DeveloperMonitor) { self.monitor = monitor }
    public func currentSessions() async -> [AgentSession] { await monitor.current?.agents ?? [] }
}

/// Everything the AI view shows at one moment.
public struct AISnapshot: Sendable, Codable, Equatable {
    /// When it was made.
    public var takenAt: Date
    /// Local model servers; nil until the first read.
    public var models: ModelServersReport?
    /// One entry per coding tool.
    public var usage: [ToolUsage]
    /// Enabled providers only; empty when none is enabled.
    public var providers: [ProviderStatus]
    /// Agent sessions running now (from `SightglassDeveloper`).
    public var agents: [AgentLink]

    /// A snapshot.
    public init(takenAt: Date, models: ModelServersReport?, usage: [ToolUsage], providers: [ProviderStatus], agents: [AgentLink]) {
        self.takenAt = takenAt; self.models = models; self.usage = usage; self.providers = providers; self.agents = agents
    }
}

/// How often each part is read while something watches.
public struct AIConfiguration: Sendable, Equatable {
    /// Model servers (process figures need two samples, so this is also their rate window).
    public var modelsInterval: Duration
    /// Coding-tool files.
    public var usageInterval: Duration

    /// Models every 5 s, usage every 60 s. Provider status has its own 5-minute timer.
    public init(modelsInterval: Duration = .seconds(5), usageInterval: Duration = .seconds(60)) {
        self.modelsInterval = modelsInterval; self.usageInterval = usageInterval
    }
}

/// The AI module: local models, coding-tool usage and provider status.
///
/// Nothing runs until someone watches: `snapshots()` starts the readers and the last stream to
/// end stops them, so an unused module costs nothing.
public actor AIMonitor {
    private let configuration: AIConfiguration
    private let models: ModelServerMonitor
    private let usage: CodingToolUsageReader
    private let status: ProviderStatusMonitor
    private let agents: (any AgentSessionProviding)?
    private let clock: any AIClock
    private let timeZone: @Sendable () -> TimeZone

    private var latest: AISnapshot?
    private var lastUsageRead: Date?
    private var watchers: [UUID: AsyncStream<AISnapshot>.Continuation] = [:]
    private var loop: Task<Void, Never>?
    private var statusLoop: Task<Void, Never>?
    private var providers: [ProviderStatus] = []

    /// A monitor over the given readers; the defaults read this Mac and contact no status page.
    public init(configuration: AIConfiguration = AIConfiguration(), models: ModelServerMonitor = ModelServerMonitor(),
                usage: CodingToolUsageReader = CodingToolUsageReader(), status: ProviderStatusMonitor = ProviderStatusMonitor(),
                agents: (any AgentSessionProviding)? = nil, clock: any AIClock = SystemAIClock(),
                timeZone: @escaping @Sendable () -> TimeZone = { TimeZone.current }) {
        self.configuration = configuration; self.models = models; self.usage = usage; self.status = status
        self.agents = agents; self.clock = clock; self.timeZone = timeZone
    }

    /// True while a stream is watched.
    public var isPolling: Bool { loop != nil }

    /// The most recent snapshot.
    public var current: AISnapshot? { latest }

    /// Snapshots for as long as the stream is iterated.
    public func snapshots() -> AsyncStream<AISnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<AISnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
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
        guard watchers.isEmpty else { return }
        loop?.cancel(); loop = nil
        statusLoop?.cancel(); statusLoop = nil
    }

    private func startIfNeeded() {
        guard loop == nil else { return }
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let snapshot = await self.poll()
                await self.publish(snapshot)
                try? await Task.sleep(for: self.configuration.modelsInterval)
            }
        }
        let status = self.status
        statusLoop = Task(priority: .utility) { [weak self] in
            for await list in await status.statuses() {
                guard let self else { return }
                await self.setProviders(list)
            }
        }
    }

    private func setProviders(_ list: [ProviderStatus]) { providers = list }

    private func publish(_ snapshot: AISnapshot) {
        for c in watchers.values { c.yield(snapshot) }
    }

    /// Reads once: model servers always, coding-tool files when their interval has passed.
    public func poll() async -> AISnapshot {
        let now = clock.now()
        let report = await models.poll()
        let sessions = await agents?.currentSessions() ?? []
        var tools = latest?.usage ?? []
        let usageSeconds = Double(configuration.usageInterval.components.seconds)
        if await usage.consentChanged() || tools.isEmpty || lastUsageRead.map({ now.timeIntervalSince($0) >= usageSeconds || now < $0 }) ?? true {
            tools = await usage.read(now: now, timeZone: timeZone(), agents: sessions)
            lastUsageRead = now
        }
        let snapshot = AISnapshot(takenAt: now, models: report, usage: tools, providers: providers, agents: sessions.map(AgentLink.init))
        latest = snapshot
        return snapshot
    }
}
