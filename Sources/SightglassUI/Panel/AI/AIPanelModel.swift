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

    /// Ollama unloads a model when asked to keep it for zero seconds. Loopback only.
    func unload(_ endpoint: ModelServerEndpoint, model: String) async -> String? {
        guard endpoint.kind == .ollama, let url = endpoint.url("/api/generate") else { return "This server has no unload request" }
        let body = try? JSONSerialization.data(withJSONObject: ["model": model, "keep_alive": 0])
        let http = RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts)
        do {
            let response = try await http.send(HTTPRequest(url: url, method: "POST", body: body, timeout: 10))
            return (200..<300).contains(response.status) ? nil : "The server answered \(response.status)"
        } catch { return "\(error)" }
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
    /// "resets in 2 h 10 m", "window ended Nov 17 23:40", "no countdown".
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
                reset = "no countdown"
            }
            return LimitLine(id: w.id, label: w.label, used: w.used.current.value, usedText: usedText, resetText: reset,
                             ageText: w.used.ageSeconds.map { "written \(AITime.duration($0)) ago" }, isStale: w.used.isStale)
        }
    }

    /// The figure on the card: the first window's countdown, or "no countdown".
    static func mainFigure(_ tool: ToolUsage, now: Date) -> String {
        guard let first = lines(tool, now: now).first else { return tool.installed ? "no limit" : "—" }
        if first.isStale { return "stale" }
        return first.resetText.hasPrefix("resets in ") ? String(first.resetText.dropFirst("resets in ".count)) : first.resetText
    }

    static func sourceChip(_ source: UsageSource) -> String {
        switch source {
        case .localLimitFile: "local files"
        case .usageLogs: "estimate"
        case .signIn: "sign-in"
        case .none: "none"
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
    var providerStatusOn = false {
        didSet {
            let on = providerStatusOn
            Task { await source.setProviders(on ? StatusProvider.known : []); if on { providers = await source.providerStatuses() } else { providers = [] } }
        }
    }

    private let source: any AIFeedSource
    private var loop: Task<Void, Never>?
    private var users = 0
    let interval: Double

    init(source: any AIFeedSource, interval: Double = 5) {
        self.source = source
        self.interval = interval
    }

    static let shared: AIPanelModel = {
        let model = AIPanelModel(source: LiveAISource())
        if RenderPrefill.isRendering {
            let source = model.source
            model.snapshot = RenderPrefill.wait(timeout: 20) { await source.poll() }
        }
        return model
    }()

    func activate() {
        users += 1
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

    func refresh() async {
        snapshot = await source.poll()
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
