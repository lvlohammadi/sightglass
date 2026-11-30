import Foundation
import Observation
import SightglassAI
import SightglassEngine

/// Where the AI views get their data: the AI module live, fixed data in tests.
protocol AIFeedSource: Sendable {
    func poll() async -> AISnapshot
    func setProviders(_ providers: [StatusProvider]) async
    func providerStatuses() async -> [ProviderStatus]
    func speedTest(_ endpoint: ModelServerEndpoint, model: String) async -> Result<SightglassAI.SpeedTestResult, SourceError>
    func unload(_ endpoint: ModelServerEndpoint, model: String) async -> String?
    /// Probes the endpoints the user added (default ports are the shared store's job).
    func models(_ endpoints: [ModelServerEndpoint]) async -> ModelServersReport
}

final class LiveAISource: AIFeedSource {
    private let monitor: AIMonitor
    private let status: ProviderStatusMonitor

    init() {
        status = ProviderStatusMonitor()
        monitor = AIMonitor(status: status)
    }

    func poll() async -> AISnapshot { await monitor.poll() }
    func setProviders(_ providers: [StatusProvider]) async { await status.setEnabled(providers) }
    func providerStatuses() async -> [ProviderStatus] { await status.poll() }

    func speedTest(_ endpoint: ModelServerEndpoint, model: String) async -> Result<SightglassAI.SpeedTestResult, SourceError> {
        do { return .success(try await SpeedTest().run(endpoint, model: model)) } catch { return .failure(SourceError("\(error)")) }
    }

    private let userModels = ModelServerMonitor(configuration: ModelServerConfiguration(probeDefaultPorts: false))
    func models(_ endpoints: [ModelServerEndpoint]) async -> ModelServersReport {
        await userModels.setUserEndpoints(endpoints)
        return await userModels.poll()
    }

    /// Ollama unloads a model when asked to keep it for zero seconds. Loopback only.
    func unload(_ endpoint: ModelServerEndpoint, model: String) async -> String? {
        await ModelServerActions.unload(endpoint, model: model, http: RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts))
    }
}

/// One limit window of a coding tool, ready to show. Built the way `sightglass ai usage` prints it.
struct LimitLine: Equatable, Identifiable {
    var id: String
    var label: String
    /// 0…1 when current; nil when stale or unknown.
    var used: Double?
    /// "38% used", "stale since Nov 17 21:12 (last 64%)", "— reason".
    var usedText: String
    /// "resets in 2 h 10 m", "window ended Nov 17 23:40", "no reset time".
    var resetText: String
    /// "written 11 d 16 h ago".
    var ageText: String?
    var isStale: Bool
}

enum AIRows {
    static func lines(_ tool: ToolUsage, now: Date) -> [LimitLine] {
        tool.limits.map { w in
            let usedText: String
            if let v = w.used.current.value {
                usedText = Format.percent(v) + "% used"
            } else if let since = w.used.staleSince {
                let last = w.used.lastKnown?.value.map { " (last \(Format.percent($0))%)" } ?? ""
                usedText = "stale since \(stamp(since, now: now))\(last)"
            } else {
                usedText = "— " + (w.used.current.reason ?? "")
            }
            let reset: String
            if let v = w.countdownSeconds.value, w.resetsAt != nil {
                reset = "resets in \(AITime.duration(v))"
            } else if let at = w.resetsAt {
                reset = "window ended \(stamp(at, now: now))"
            } else {
                reset = String(localized: "no reset time")
            }
            return LimitLine(id: w.id, label: w.label, used: w.used.current.value, usedText: usedText, resetText: reset,
                             ageText: w.used.ageSeconds.map { "written \(AITime.duration($0)) ago" }, isStale: w.used.isStale)
        }
    }

    /// The figure on the card: the first current window's countdown; a dash when no current limit is known.
    static func mainFigure(_ tool: ToolUsage, now: Date) -> String {
        guard let first = lines(tool, now: now).first(where: { !$0.isStale }) else { return "—" }
        return first.resetText.hasPrefix("resets in ") ? String(first.resetText.dropFirst("resets in ".count)) : first.resetText
    }

    /// Why no limit is shown, in a few words (the full reason is the tooltip).
    static func shortReason(_ tool: ToolUsage) -> String {
        guard tool.limits.isEmpty else { return "" }
        switch tool.tool {
        case .cursor: return String(localized: "Limit not reported locally")
        case .openCode: return String(localized: "No plan limit")
        case .claudeCode, .codex: return String(localized: "Limit unknown")
        }
    }

    /// Where the limits came from, in one or two words.
    /// Memory a model holds: a dash with the reason when it is not loaded, or when the server
    /// reports nothing for it, never "0 B" for something absent.
    /// The server's own figure in its own units, since `ollama ps` counts 1,000,000 bytes per MB
    /// and Sightglass, like Activity Monitor, 1,048,576.
    static func memoryHelp(_ m: LocalModel) -> String {
        guard let bytes = m.memoryHeldBytes.value, bytes > 0 else { return "" }
        return String(localized: "The server reports \(Format.diskBytes(bytes).text) (1,000,000 bytes per MB); shown here as Activity Monitor counts memory")
    }

    static func memoryHeld(_ m: LocalModel) -> Shown {
        if m.loaded.value == false { return .dash(String(localized: "Not loaded")) }
        switch m.memoryHeldBytes {
        case .unavailable(let reason): return .dash(reason)
        case .measured(0), .estimated(0):
            return .dash(m.loaded.value == true ? String(localized: "The server reports no memory for this model")
                                                : String(localized: "Not known whether it is loaded"))
        default: return Shown.bytes(m.memoryHeldBytes)
        }
    }

    static func sourceChip(_ source: UsageSource) -> String {
        switch source {
        case .toolCLI: String(localized: "CLI")
        case .statusLine: String(localized: "Live")
        case .localLimitFile: String(localized: "Local files")
        case .usageLogs: String(localized: "Estimate")
        case .signIn: String(localized: "Sign-in")
        case .none: "—"
        }
    }

    /// "15:42" today, "Nov 17 15:42" otherwise: the same stamps as the command-line tool.
    static func stamp(_ date: Date, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "HH:mm" : "MMM d HH:mm"
        return f.string(from: date)
    }
}

/// What the AI panel and area show. Model servers and limit files are read only while a view is open.
@MainActor @Observable
final class AIPanelModel {
    fileprivate(set) var snapshot: AISnapshot?
    private(set) var providers: [ProviderStatus] = []
    private(set) var speed: [String: Result<SightglassAI.SpeedTestResult, SourceError>] = [:]
    private(set) var busy: Set<String> = []
    private(set) var actionNote: String?
    private(set) var isActive = false
    /// Provider status pages are contacted only when this is on (off by default).
    /// Remembered across launches; while on, the status pages are read every 5 minutes, and new
    /// incidents are posted as notifications when `notifyIncidents` is on.
    /// Shared with Settings › Privacy › Connections: one stored value.
    var providerStatusOn: Bool {
        get { connections.isOn(.providerStatus) }
        set { connections.set(.providerStatus, newValue) }
    }
    var notifyIncidents = true {
        didSet { defaults.set(notifyIncidents, forKey: Self.notifyKey) }
    }
    /// Codex: run `codex app-server` every 5 minutes for the plan's limits (off by default; Codex contacts its server).
    /// Shared with Settings › Privacy › Connections ("Codex live limits").
    var codexCLIOn: Bool {
        get { connections.isOn(.codexLimits) }
        set { connections.set(.codexLimits, newValue) }
    }
    /// The owner's per-tool answer to "read this tool's usage files?", shared with Settings › Privacy.
    let consent: LocalFileConsent
    @ObservationIgnored let connections: OutboundConnections
    /// Claude Code: whether Sightglass's relay is Claude Code's status line.
    /// Set by `refreshClaudeLiveState()`; the gallery sets it to draw the switch on.
    var claudeLiveState: ClaudeStatusLineHook.State = .off
    private(set) var claudeLiveProblem: String?

    /// The `sightglass` command next to the app (inside the bundle, or beside a development build).
    static func sightglassExecutable() -> String? {
        let bundled = Bundle.main.bundlePath + "/Contents/Helpers/sightglass"
        if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
        let beside = (Bundle.main.executablePath.map { ($0 as NSString).deletingLastPathComponent } ?? "") + "/sightglass"
        return FileManager.default.isExecutableFile(atPath: beside) ? beside : nil
    }

    private var claudeHook: ClaudeStatusLineHook? {
        Self.sightglassExecutable().map { ClaudeStatusLineHook(command: ClaudeStatusLineHook.command(forExecutable: $0)) }
    }

    func refreshClaudeLiveState() {
        claudeLiveState = claudeHook?.state ?? .off
    }

    /// Turns Claude Code's live limits on or off by adding or removing Sightglass's status line.
    func setClaudeLive(_ on: Bool) {
        guard let hook = claudeHook else { claudeLiveProblem = String(localized: "The sightglass command was not found"); return }
        do {
            try on ? hook.install() : hook.uninstall()
            claudeLiveProblem = nil
        } catch {
            claudeLiveProblem = (error as? SourceError)?.message ?? "\(error)"
        }
        refreshClaudeLiveState()
    }

    static let providerStatusKey = "ai.providerStatus.on.v1"
    static let notifyKey = "ai.providerStatus.notify.v1"
    @ObservationIgnored private var providerLoop: Task<Void, Never>?
    @ObservationIgnored var notifier: ProviderIncidentNotifier?
    /// Seconds between status reads while provider status is on.
    @ObservationIgnored var providerInterval: Double = 300

    private func startProviderLoop() {
        guard providerLoop == nil else { return }
        let source = self.source
        providerLoop = Task { [weak self] in
            await source.setProviders(StatusProvider.known)
            var first = true
            while !Task.isCancelled {
                let list = await source.providerStatuses()
                guard let self else { return }
                self.providers = list
                if self.notifyIncidents { (self.notifier ?? self.makeNotifier()).consider(list, firstLook: first) }
                first = false
                try? await Task.sleep(for: .seconds(self.providerInterval))
            }
        }
    }

    private func makeNotifier() -> ProviderIncidentNotifier {
        let n = ProviderIncidentNotifier(defaults: defaults)
        notifier = n
        return n
    }

    private func stopProviderLoop() {
        providerLoop?.cancel()
        providerLoop = nil
        providers = []
        let source = self.source
        Task { await source.setProviders([]) }
    }

    /// Resumes provider status after launch when the owner had it on. Reads nothing otherwise.
    func resume() {
        if providerStatusOn { startProviderLoop() }
    }

    private let source: any AIFeedSource
    private var loop: Task<Void, Never>?
    private var users = 0
    let interval: Double

    init(source: any AIFeedSource, interval: Double = 5, defaults: UserDefaults = .standard,
         connections: OutboundConnections? = nil, consent: LocalFileConsent? = nil) {
        self.source = source
        self.interval = interval
        let standard = defaults === UserDefaults.standard
        self.connections = connections ?? (standard ? .shared : OutboundConnections(defaults: defaults))
        self.consent = consent ?? (standard ? .shared : LocalFileConsent(defaults: defaults))
        load(from: defaults)
        self.connections.observe { [weak self] connection, on in
            guard let self, connection == .providerStatus else { return }
            on ? self.startProviderLoop() : self.stopProviderLoop()
        }
    }

    static let shared: AIPanelModel = {
        // A render reads the shared AI store before drawing (as the app does), so this model
        // never blocks the main thread on a read of its own.
        AIPanelModel(source: DemoMode.isOn ? DemoMode.aiSource() : LiveAISource())
    }()

    /// What the AI views draw: the shared store's read, or this model's own before the store has one.
    func displayed(_ store: AISnapshot?) -> AISnapshot? { store ?? snapshot }

    func activate() {
        users += 1
        refreshClaudeLiveState()
        guard loop == nil else { return }
        isActive = true
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(self?.interval ?? 5))
            }
        }
    }

    func deactivate() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        loop?.cancel()
        loop = nil
        isActive = false
    }

    /// Probes the endpoints the user added; with none, reads nothing.
    func refresh() async {
        guard !endpoints.isEmpty else { userModels = nil; return }
        userModels = await source.models(endpoints)
    }

    /// Model server endpoints the user added, remembered across launches. Loopback only.
    private(set) var endpoints: [ModelServerEndpoint] = []
    /// What those endpoints answered.
    private(set) var userModels: ModelServersReport?
    static let endpointsKey = "ai.modelEndpoints.v1"
    @ObservationIgnored private var defaults: UserDefaults = .standard

    /// Adds an endpoint; returns why it was refused, or nil.
    @discardableResult
    func addEndpoint(kind: ModelServerKind, host: String, port: String) -> String? {
        guard let p = UInt16(port.trimmingCharacters(in: .whitespaces)), p > 0 else { return "Port must be 1 to 65535" }
        do {
            let e = try ModelServerEndpoint(kind: kind, host: host.trimmingCharacters(in: .whitespaces), port: p, userAdded: true)
            guard !endpoints.contains(where: { $0.id == e.id }) else { return "Already added" }
            endpoints.append(e)
            save()
            Task { await refresh() }
            return nil
        } catch {
            return (error as? SourceError)?.message ?? "\(error)"
        }
    }

    func removeEndpoint(_ id: String) {
        endpoints.removeAll { $0.id == id }
        save()
        Task { await refresh() }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(endpoints), forKey: Self.endpointsKey)
    }

    func load(from defaults: UserDefaults) {
        self.defaults = defaults
        notifyIncidents = defaults.object(forKey: Self.notifyKey) as? Bool ?? true
        endpoints = defaults.data(forKey: Self.endpointsKey).flatMap { try? JSONDecoder().decode([ModelServerEndpoint].self, from: $0) } ?? []
    }

    /// The shared store's report with the user endpoints' servers merged in (one row per server).
    func mergedModels(_ store: ModelServersReport?) -> ModelServersReport? {
        guard let user = userModels else { return store }
        guard var merged = store else { return user }
        for server in user.servers where !merged.servers.contains(where: { $0.id == server.id }) { merged.servers.append(server) }
        return merged
    }

    func testSpeed(_ server: ModelServer, _ model: LocalModel) {
        let key = server.id + "/" + model.name
        guard !busy.contains(key) else { return }
        busy.insert(key)
        Task {
            speed[key] = await source.speedTest(server.endpoint, model: model.name)
            busy.remove(key)
        }
    }

    func unload(_ server: ModelServer, _ model: LocalModel) {
        let key = server.id + "/" + model.name
        busy.insert(key)
        Task {
            actionNote = await source.unload(server.endpoint, model: model.name)
            busy.remove(key)
            await refresh()
        }
    }

    var tools: [ToolUsage] { (snapshot?.usage ?? []).filter(\.installed) }
    var servers: [ModelServer] { snapshot?.models?.servers.filter(\.reachable) ?? [] }
    var modelsState: String? {
        guard let models = snapshot?.models else { return isActive ? "Looking" : "Open to look" }
        return models.servers.contains(where: \.reachable) ? nil : (models.noneFoundReason ?? "No model server running")
    }
}
