import Foundation
import Observation
import SightglassEngine
import SightglassHistory
import SightglassInsights

/// What an alert can watch, as offered in the editor, with the unit the threshold is typed in.
struct AlertTarget: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var subject: AlertSubject
    /// The unit shown after the threshold field.
    var unit: String
    /// Typed value × factor = the subject's display units.
    var factor: Double

    static let series: [AlertTarget] = [
        AlertTarget(id: "cpu.total", title: String(localized: "CPU"), subject: .series(.cpuTotal), unit: String(localized: "cores busy"), factor: 1),
        AlertTarget(id: "memory.used", title: String(localized: "memory used"), subject: .series(.memoryUsed), unit: "GB", factor: 1_073_741_824),
        AlertTarget(id: "memory.swap", title: String(localized: "swap"), subject: .series(.swapUsed), unit: "GB", factor: 1_073_741_824),
        AlertTarget(id: "memory.pressure", title: String(localized: "memory pressure"), subject: .series(.memoryPressure), unit: String(localized: "(1 warning, 2 critical)"), factor: 1),
        AlertTarget(id: "thermal.pressure", title: String(localized: "thermal state"), subject: .series(.thermalPressure), unit: String(localized: "(1 fair, 2 serious, 3 critical)"), factor: 1),
        AlertTarget(id: "thermal.cpu", title: String(localized: "CPU temperature"), subject: .series(.cpuTemperature), unit: "°C", factor: 1),
        AlertTarget(id: "power.system", title: String(localized: "system power"), subject: .series(.systemEnergy), unit: "W", factor: 1),
        AlertTarget(id: "network.in", title: String(localized: "download"), subject: .series(.networkIn), unit: "MB/s", factor: 1e6),
        AlertTarget(id: "disk.write", title: String(localized: "disk writes"), subject: .series(.diskWrite), unit: "MB/s", factor: 1e6),
    ]

    /// An owner's CPU, memory or energy.
    static func owner(_ owner: Owner, _ measure: OwnerMeasure) -> AlertTarget {
        let (what, unit, factor): (String, String, Double) = switch measure {
        case .memory: (String(localized: "memory"), "GB", 1_073_741_824)
        case .energy: (String(localized: "power"), "W", 1)
        default: (String(localized: "CPU"), String(localized: "% of a core"), 0.01)
        }
        return AlertTarget(id: "owner:\(owner.id.kind.rawValue):\(owner.id.key):\(measure.rawValue)", title: "\(owner.name) \(what)",
                           subject: .owner(owner.id, measure), unit: unit, factor: factor)
    }

    /// The target of an existing rule (owner names come from the rule's own name when unknown).
    static func of(_ rule: AlertRule, owners: [Owner]) -> AlertTarget {
        switch rule.subject {
        case .series(let d):
            return series.first { $0.id == d.key.rawValue }
                ?? AlertTarget(id: d.key.rawValue, title: d.key.rawValue, subject: rule.subject, unit: "", factor: 1)
        case .owner(let id, let m):
            return owner(owners.first { $0.id == id } ?? Owner(id: id, name: id.key), m)
        }
    }
}

/// Text of the rule sentence and the notification, tested without views.
enum AlertText {
    /// "5 m", "1 h", "1 h 30 m", with no-break spaces so a number never wraps away from its unit.
    static func duration(_ seconds: TimeInterval) -> String {
        var text = Format.duration(seconds: seconds)
        if text.hasSuffix(" 0 m") { text.removeLast(4) }
        return text.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// "When CPU is above 80% of all cores for at least 5 m; but not 22:00–07:00, at most once every 1 h."
    /// States are named ("memory pressure is warning or worse"), CPU is a share of the Mac.
    static func sentence(_ rule: AlertRule, target: AlertTarget, cores: Int = ProcessInfo.processInfo.activeProcessorCount) -> String {
        var s = String(localized: "When \(condition(rule, target: target, cores: cores)) for at least \(duration(rule.duration))")
        if let q = rule.quietHours { s += String(localized: "; but not \(clock(q.startMinute))–\(clock(q.endMinute))") }
        s += String(localized: ", at most once every \(duration(rule.minimumInterval)).")
        return s
    }

    /// The states a state series steps through, from 0.
    static func states(_ target: AlertTarget) -> [String]? {
        switch target.id {
        case "memory.pressure": [String(localized: "normal"), String(localized: "warning"), String(localized: "critical")]
        case "thermal.pressure": [String(localized: "nominal"), String(localized: "fair"), String(localized: "serious"), String(localized: "critical")]
        default: nil
        }
    }

    /// "memory pressure is warning or worse", "CPU is above 80% of all cores", "swap is above 8 GB".
    static func condition(_ rule: AlertRule, target: AlertTarget, cores: Int) -> String {
        if let names = states(target) {
            let level = rule.comparison == .above ? Int(rule.threshold.rounded(.down)) + 1 : Int(rule.threshold.rounded(.up)) - 1
            let index = min(max(level, 0), names.count - 1)
            let tail = rule.comparison == .above ? (index == names.count - 1 ? "" : String(localized: " or worse")) : (index == 0 ? "" : String(localized: " or better"))
            return String(localized: "\(target.title) is \(names[index])\(tail)")
        }
        if target.id == "cpu.total" {
            let share = rule.threshold / Double(max(cores, 1))
            return String(localized: "\(target.title) is \(comparison(rule)) \(Format.percent(share))% of all cores")
        }
        return String(localized: "\(target.title) is \(comparison(rule)) \(Format.trimmed(rule.threshold / target.factor)) \(target.unit)")
    }

    /// "above" or "below", as the editor's picker words them.
    static func comparison(_ rule: AlertRule) -> String {
        rule.comparison == .above ? String(localized: "above") : String(localized: "below")
    }

    /// What the notification says: the rule, and the numbers of the firing (or of the threshold).
    static func notification(_ rule: AlertRule, firing: AlertFiring?) -> (title: String, body: String) {
        guard let f = firing else { return (rule.name, String(localized: "Held for \(duration(rule.duration)) or more")) }
        return (rule.name, f.facts.map { "\($0.label) \($0.text)" }.joined(separator: " · "))
    }

    /// "would have fired 3 times in the last 7 days".
    static func backtest(_ b: AlertBacktest?) -> String {
        guard let b else { return "—" }
        if b.coveredSeconds == 0 { return String(localized: "no history recorded in the last 7 days") }
        let n = b.firings.count
        let recorded = b.coveredSeconds < 7 * 86_400 * 0.9 ? String(localized: " (\(duration(b.coveredSeconds)) recorded)") : ""
        if n == 0 { return String(localized: "would not have fired in the last 7 days\(recorded)") }
        let times = n == 1 ? String(localized: "once") : String(localized: "\(n) times")
        return String(localized: "would have fired \(times) in the last 7 days\(recorded)")
    }
}

/// Alert rules kept between launches.
@MainActor
enum AlertStore {
    private static let key = "alerts.rules"

    /// The rules the app starts with: the same examples as `sightglass alerts`.
    static func defaults(coreCount: Int = ProcessInfo.processInfo.activeProcessorCount) -> [AlertRule] {
        let night = QuietHours(from: (22, 0), to: (7, 0))
        return [
            AlertRule(id: "cpu-busy", name: "CPU busy", subject: .series(.cpuTotal), threshold: 0.8 * Double(coreCount), duration: 300,
                      quietHours: night, minimumInterval: 3_600),
            AlertRule(id: "memory-pressure", name: "Memory pressure", subject: .series(.memoryPressure), threshold: 0.5, duration: 120,
                      minimumInterval: 3_600),
            AlertRule(id: "throttling", name: "Throttling", subject: .series(.thermalPressure), threshold: 1.5, duration: 60, minimumInterval: 3_600),
            AlertRule(id: "hot", name: "CPU hot", subject: .series(.cpuTemperature), threshold: 90, duration: 300, minimumInterval: 3_600),
            AlertRule(id: "swap", name: "Swap large", subject: .series(.swapUsed), threshold: 8 * 1_073_741_824, duration: 600,
                      minimumInterval: 6 * 3_600),
        ]
    }

    static func load() -> [AlertRule] {
        // Rule by rule, fields added since filled from a default rule; a rule this version cannot
        // read is left out (and the stored list kept), not every rule replaced by the defaults.
        let template = defaults()[0]
        return StoredSettings.list(key, in: .standard, element: template) ?? defaults()
    }

    static func save(_ rules: [AlertRule]) { UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: key) }
}

/// The Alerts area's state.
@MainActor @Observable
final class AlertsViewModel {
    private(set) var rules: [AlertRule]
    var selection: String?
    /// The rule being edited, with its threshold in the target's typed unit.
    var draft: AlertRule?
    var draftThreshold: Double = 0
    private(set) var backtests: [String: AlertBacktest] = [:]
    private(set) var phase: AreaPhase = .loading
    var owners: [Owner] = []

    @ObservationIgnored private let history: @MainActor () -> (any HistoryQuerying)?
    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private let now: @Sendable () -> Date

    init(history: @escaping @MainActor () -> (any HistoryQuerying)?, rules: [AlertRule]? = nil, persist: Bool = true,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.history = history
        self.persist = persist
        self.now = now
        self.rules = rules ?? (persist ? AlertStore.load() : AlertStore.defaults())
    }

    var targets: [AlertTarget] {
        AlertTarget.series + owners.prefix(12).flatMap { o in [OwnerMeasure.cpuTime, .memory].map { AlertTarget.owner(o, $0) } }
    }

    func target(of rule: AlertRule) -> AlertTarget { AlertTarget.of(rule, owners: owners) }

    /// Replays every enabled rule over the last 7 days, with the module's own evaluator.
    func refreshBacktests() async {
        guard let reader = history() else { phase = .unavailable(String(localized: "Recorded history could not be opened")); return }
        let end = now()
        let range = DateInterval(start: end.addingTimeInterval(-7 * 86_400), end: end)
        for rule in rules where rule.enabled {
            if let b = try? await AlertEvaluator.backtest(rule, history: reader, in: range) { backtests[rule.id] = b }
        }
        phase = backtests.values.allSatisfy({ $0.coveredSeconds == 0 }) && !backtests.isEmpty ? .empty(String(localized: "No history recorded yet")) : .ready
    }

    func edit(_ rule: AlertRule) {
        selection = rule.id
        draft = rule
        draftThreshold = rule.threshold / target(of: rule).factor
    }

    func newRule() {
        let rule = AlertRule(id: UUID().uuidString, name: String(localized: "New rule"), subject: .series(.cpuTotal), threshold: 4, duration: 300)
        draft = rule
        draftThreshold = 4
        selection = rule.id
    }

    func setTarget(_ t: AlertTarget) {
        guard var d = draft else { return }
        d.subject = t.subject
        draft = d
    }

    /// Saves the draft (new or edited) and replays it.
    func save() async {
        guard var d = draft else { return }
        d.threshold = draftThreshold * target(of: d).factor
        if let i = rules.firstIndex(where: { $0.id == d.id }) { rules[i] = d } else { rules.append(d) }
        draft = d
        if persist { AlertStore.save(rules) }
        backtests[d.id] = nil
        if let reader = history() {
            let end = now()
            backtests[d.id] = try? await AlertEvaluator.backtest(d, history: reader, in: DateInterval(start: end.addingTimeInterval(-7 * 86_400), end: end))
        }
    }

    func setEnabled(_ id: String, _ on: Bool) {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[i].enabled = on
        // The rule in the editor is a copy: without this, saving it would put the old switch back.
        if draft?.id == id { draft?.enabled = on }
        if persist { AlertStore.save(rules) }
    }

    func delete(_ id: String) {
        rules.removeAll { $0.id == id }
        backtests[id] = nil
        if draft?.id == id { draft = nil; selection = nil }
        if persist { AlertStore.save(rules) }
    }
}
