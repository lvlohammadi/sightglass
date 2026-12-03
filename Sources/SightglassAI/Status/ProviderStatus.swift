import Foundation
import SightglassEngine

/// An AI provider with a public status page.
public struct StatusProvider: Sendable, Codable, Hashable, Identifiable {
    /// "anthropic", "openai" …
    public var id: String
    /// "Anthropic" …
    public var name: String
    /// The page's Statuspage-format summary, `…/api/v2/summary.json`.
    public var summaryURL: URL
    /// The page people open.
    public var pageURL: URL

    /// A provider.
    public init(id: String, name: String, summaryURL: URL, pageURL: URL) {
        self.id = id; self.name = name; self.summaryURL = summaryURL; self.pageURL = pageURL
    }

    /// Providers Sightglass knows. None is contacted until the user enables it.
    public static let known: [StatusProvider] = [
        ("anthropic", "Anthropic", "https://status.claude.com"),
        ("openai", "OpenAI", "https://status.openai.com"),
        ("cursor", "Cursor", "https://status.cursor.com"),
        ("github", "GitHub (Copilot)", "https://www.githubstatus.com"),
    ].compactMap { id, name, base in
        guard let page = URL(string: base), let summary = URL(string: base + "/api/v2/summary.json") else { return nil }
        return StatusProvider(id: id, name: name, summaryURL: summary, pageURL: page)
    }
}

/// How bad things are, in the page's own words.
public enum StatusIndicator: String, Sendable, Codable, Comparable {
    case none, maintenance, minor, major, critical

    var rank: Int {
        switch self {
        case .none: 0
        case .maintenance: 1
        case .minor: 2
        case .major: 3
        case .critical: 4
        }
    }

    public static func < (a: StatusIndicator, b: StatusIndicator) -> Bool { a.rank < b.rank }
}

/// An open incident.
public struct StatusIncident: Sendable, Codable, Equatable, Identifiable {
    /// The page's id.
    public var id: String
    /// Its title.
    public var name: String
    /// "investigating", "identified", "monitoring" …
    public var status: String
    /// "none", "minor", "major", "critical".
    public var impact: String
    /// Link to the incident.
    public var url: URL?
    /// When it was last updated.
    public var updatedAt: Date?
}

/// One provider's status at one read.
public struct ProviderStatus: Sendable, Codable, Equatable, Identifiable {
    /// The provider's id.
    public var id: String { provider.id }
    /// The provider.
    public var provider: StatusProvider
    /// The overall indicator, with its age; stale after a failed read.
    public var indicator: Aged<StatusIndicator>
    /// "All Systems Operational" …
    public var description: String?
    /// Incidents not yet resolved.
    public var incidents: [StatusIncident]
    /// Components not operational: name → status.
    public var degradedComponents: [String: String]
    /// When the read was attempted.
    public var checkedAt: Date

    /// True when an incident or a degraded indicator should badge the AI section.
    public var needsAttention: Bool {
        !incidents.isEmpty || (indicator.current.value.map { $0 >= .minor } ?? false)
    }
}

/// Parses Statuspage's `/api/v2/summary.json`.
public enum StatusPageParser {
    /// What a summary holds.
    public struct Summary: Sendable, Equatable {
        /// Overall indicator.
        public var indicator: StatusIndicator
        /// Overall description.
        public var description: String?
        /// When the page was last updated.
        public var updatedAt: Date?
        /// Unresolved incidents.
        public var incidents: [StatusIncident]
        /// Components not operational.
        public var degradedComponents: [String: String]
    }

    /// Fails with a readable reason on anything that is not a summary.
    public static func parse(_ data: Data) throws -> Summary {
        struct Response: Decodable {
            var page: Page?
            var status: Status?
            var incidents: [Incident]?
            var components: [Component]?
        }
        struct Page: Decodable { var updated_at: String? }
        struct Status: Decodable { var indicator: String?; var description: String? }
        struct Incident: Decodable {
            var id: String?
            var name: String?
            var status: String?
            var impact: String?
            var shortlink: String?
            var updated_at: String?
        }
        struct Component: Decodable { var name: String?; var status: String?; var group: Bool? }
        let r: Response
        do { r = try JSONDecoder().decode(Response.self, from: data) } catch {
            throw SourceError("The status page did not answer with its summary")
        }
        guard let raw = r.status?.indicator else { throw SourceError("The status page's summary has no indicator") }
        guard let indicator = StatusIndicator(rawValue: raw) else { throw SourceError("Unknown status indicator \"\(raw)\"") }
        let open = (r.incidents ?? []).filter { !["resolved", "postmortem", "completed"].contains($0.status ?? "") }
        let incidents = open.compactMap { i -> StatusIncident? in
            guard let id = i.id, let name = i.name else { return nil }
            return StatusIncident(id: id, name: name, status: i.status ?? "unknown", impact: i.impact ?? "none",
                                  url: i.shortlink.flatMap(URL.init(string:)), updatedAt: i.updated_at.flatMap(AITime.parseISO8601))
        }
        var degraded: [String: String] = [:]
        for c in r.components ?? [] where c.group != true {
            guard let name = c.name, let status = c.status, status != "operational" else { continue }
            degraded[name] = status
        }
        return Summary(indicator: indicator, description: r.status?.description,
                       updatedAt: r.page?.updated_at.flatMap(AITime.parseISO8601), incidents: incidents, degradedComponents: degraded)
    }
}

/// Settings for provider status.
public struct ProviderStatusConfiguration: Sendable, Equatable {
    /// Providers the user enabled. Empty by default: no status page is contacted.
    public var enabled: [StatusProvider]
    /// Time between reads while watched.
    public var interval: Duration
    /// Seconds before a read is abandoned.
    public var timeout: Double
    /// A status older than this, with no successful read since, is stale.
    public var maxAge: TimeInterval

    /// Nothing enabled; five minutes between reads; 10 s timeout.
    public init(enabled: [StatusProvider] = [], interval: Duration = .seconds(300), timeout: Double = 10, maxAge: TimeInterval = 900) {
        self.enabled = enabled; self.interval = interval; self.timeout = timeout; self.maxAge = maxAge
    }
}

/// Reads the status pages the user enabled, only while something watches.
///
/// `statuses()` starts polling with the first stream and stops with the last. With no provider
/// enabled the loop never contacts anything. The HTTP client may only reach the enabled pages' hosts.
public actor ProviderStatusMonitor {
    private var configuration: ProviderStatusConfiguration
    private let makeClient: @Sendable (Set<String>) -> any HTTPClient
    private let clock: any AIClock
    private var client: (any HTTPClient)?
    private var lastGood: [String: ProviderStatus] = [:]
    private var latest: [ProviderStatus] = []
    private var watchers: [UUID: AsyncStream<[ProviderStatus]>.Continuation] = [:]
    private var loop: Task<Void, Never>?

    /// A monitor. `makeClient` builds a client limited to the given hosts (tests pass a mock-server client).
    public init(configuration: ProviderStatusConfiguration = ProviderStatusConfiguration(),
                clock: any AIClock = SystemAIClock(),
                makeClient: @escaping @Sendable (Set<String>) -> any HTTPClient = { RestrictedHTTPClient(allowedHosts: $0) }) {
        self.configuration = configuration; self.clock = clock; self.makeClient = makeClient
    }

    /// True while a stream is watched and at least one provider is enabled.
    public var isPolling: Bool { loop != nil }

    /// Replaces the enabled providers; polling starts or stops to match.
    public func setEnabled(_ providers: [StatusProvider]) {
        configuration.enabled = providers
        client = nil
        lastGood = lastGood.filter { id, _ in providers.contains { $0.id == id } }
        // A provider that was turned off is no longer shown, without waiting for the next read (and
        // with nothing enabled there is no next read). Nothing is contacted here.
        let kept = latest.filter { status in providers.contains { $0.id == status.id } }
        if kept.count != latest.count {
            latest = kept
            publish(kept)
        }
        if providers.isEmpty { stopLoop() } else if !watchers.isEmpty { startIfNeeded() }
    }

    /// Snapshots for as long as the stream is iterated.
    public func statuses() -> AsyncStream<[ProviderStatus]> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<[ProviderStatus]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeWatcher(id) }
        }
        watchers[id] = continuation
        if !latest.isEmpty { continuation.yield(latest) }
        startIfNeeded()
        return stream
    }

    private func removeWatcher(_ id: UUID) {
        watchers[id] = nil
        if watchers.isEmpty { stopLoop() }
    }

    private func stopLoop() {
        loop?.cancel()
        loop = nil
    }

    private func startIfNeeded() {
        guard loop == nil, !configuration.enabled.isEmpty, !watchers.isEmpty else { return }
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let result = await self.poll()
                await self.publish(result)
                let interval = await self.configuration.interval
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func publish(_ statuses: [ProviderStatus]) {
        for c in watchers.values { c.yield(statuses) }
    }

    /// Reads every enabled page once. Nothing is contacted when none is enabled.
    public func poll() async -> [ProviderStatus] {
        let providers = configuration.enabled
        guard !providers.isEmpty else { latest = []; return [] }
        let http: any HTTPClient
        if let client { http = client } else {
            http = makeClient(Set(providers.compactMap { $0.summaryURL.host?.lowercased() }))
            client = http
        }
        let timeout = configuration.timeout
        let now = clock.now()
        let results = await withTaskGroup(of: (String, Result<StatusPageParser.Summary, SourceError>).self) { group in
            for p in providers {
                group.addTask {
                    do {
                        let r = try await http.send(HTTPRequest(url: p.summaryURL, timeout: timeout))
                        guard r.status == 200 else { return (p.id, .failure(SourceError("The status page answered HTTP \(r.status)"))) }
                        return (p.id, Result { try StatusPageParser.parse(r.body) }.mapError { ($0 as? SourceError) ?? SourceError("\($0)") })
                    } catch let e as HTTPClientError {
                        return (p.id, .failure(SourceError(e.message)))
                    } catch {
                        return (p.id, .failure(SourceError("\(error)")))
                    }
                }
            }
            var out: [String: Result<StatusPageParser.Summary, SourceError>] = [:]
            for await (id, r) in group { out[id] = r }
            return out
        }
        var statuses: [ProviderStatus] = []
        for p in providers {
            switch results[p.id] {
            case .success(let s)?:
                // The read itself is the age: the summary is the page's state as served now.
                let status = ProviderStatus(provider: p, indicator: .judge(.measured(s.indicator), asOf: now, now: now, maxAge: configuration.maxAge),
                                            description: s.description, incidents: s.incidents,
                                            degradedComponents: s.degradedComponents, checkedAt: now)
                lastGood[p.id] = status
                statuses.append(status)
            case .failure(let error)?:
                statuses.append(staleCopy(p, reason: error.message, now: now))
            case nil:
                statuses.append(staleCopy(p, reason: "Not read", now: now))
            }
        }
        latest = statuses
        return statuses
    }

    private func staleCopy(_ p: StatusProvider, reason: String, now: Date) -> ProviderStatus {
        guard var old = lastGood[p.id] else {
            return ProviderStatus(provider: p, indicator: .unavailable(reason), description: nil, incidents: [],
                                  degradedComponents: [:], checkedAt: now)
        }
        old.indicator = old.indicator.failed(reason, now: now)
        // Incidents from an old read are not shown as current; the indicator keeps the last known state.
        old.incidents = []
        old.degradedComponents = [:]
        old.checkedAt = now
        return old
    }
}
