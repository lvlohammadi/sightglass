import AppKit
import Foundation
import Observation
import SightglassEngine
import SightglassHistory
import SightglassInsights

/// A stretch another area asked the Timeline to show. The Timeline picks it up when it opens.
@MainActor @Observable
final class TimelineFocus {
    static let shared = TimelineFocus()
    private(set) var pending: TimeRange?

    /// Opens the Timeline on `range` (the smallest range that holds it, the stretch selected).
    func show(_ range: TimeRange) {
        pending = range
        (NSApp.delegate as? AppDelegate)?.openWindow(.timeline)
    }

    func take() -> TimeRange? {
        defer { pending = nil }
        return pending
    }
}

/// Settings of the Insights area kept between launches: rule switches and the ledger.
@MainActor
enum InsightsPreferences {
    private static let rulesKey = "insights.disabledRules"
    private static let ledgerKey = "insights.ledger"
    private static let notifyKey = "insights.notifyCritical"
    private static let notifierLedgerKey = "insights.notifierLedger"
    private static let postedKey = "insights.posted"

    /// "Notify for critical findings", on unless turned off.
    static var notifyFindings: Bool {
        get { UserDefaults.standard.object(forKey: notifyKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: notifyKey) }
    }

    static var notifierLedger: FindingLedger {
        get {
            guard let data = UserDefaults.standard.data(forKey: notifierLedgerKey),
                  let ledger = try? JSONDecoder().decode(FindingLedger.self, from: data) else { return FindingLedger() }
            return ledger
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: notifierLedgerKey) }
    }

    static var posted: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: postedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: postedKey) }
    }

    static var disabledRules: Set<FindingRule> {
        get { Set((UserDefaults.standard.stringArray(forKey: rulesKey) ?? []).compactMap(FindingRule.init(rawValue:))) }
        set { UserDefaults.standard.set(newValue.map(\.rawValue).sorted(), forKey: rulesKey) }
    }

    static var ledger: FindingLedger {
        get {
            guard let data = UserDefaults.standard.data(forKey: ledgerKey),
                  let ledger = try? JSONDecoder().decode(FindingLedger.self, from: data) else { return FindingLedger() }
            return ledger
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: ledgerKey) }
    }
}

/// A small evidence graph for a finding card.
struct EvidenceGraph: Equatable, Sendable {
    var values: [Double?]
    var ceiling: Double
}

/// The Insights area's state.
@MainActor @Observable
final class InsightsViewModel {
    private(set) var findings: [Finding] = []
    private(set) var notes: [RuleNote] = []
    private(set) var evaluatedAt: Date?
    private(set) var disabled: Set<FindingRule>
    var showResolved = true
    private(set) var chains: [WhyQuestion: CauseChain] = [:]
    private(set) var asking: WhyQuestion?
    private(set) var graphs: [String: EvidenceGraph] = [:]

    @ObservationIgnored private var ledger: FindingLedger
    @ObservationIgnored private let report: @MainActor () -> (InsightsReport?, StoreState)
    @ObservationIgnored private let history: @MainActor () -> (any HistoryQuerying)?
    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private let now: @Sendable () -> Date
    /// Cores of the Mac the history was recorded on; tests pin it so "busy" does not depend on the test machine.
    @ObservationIgnored private let coreCount: Int

    init(report: @escaping @MainActor () -> (InsightsReport?, StoreState), history: @escaping @MainActor () -> (any HistoryQuerying)?,
         persist: Bool = true, now: @escaping @Sendable () -> Date = { Date() },
         coreCount: Int = ProcessInfo.processInfo.activeProcessorCount) {
        self.report = report
        self.history = history
        self.persist = persist
        self.now = now
        self.coreCount = coreCount
        ledger = persist ? InsightsPreferences.ledger : FindingLedger()
        disabled = persist ? InsightsPreferences.disabledRules : []
    }

    /// Where the findings stand.
    var phase: AreaPhase {
        let (value, state) = report()
        switch state {
        case .idle, .loading: return value == nil ? .loading : .ready
        case .ready: return .ready
        case .stale(let since): return .stale(since: since)
        case .unavailable(let reason): return value == nil ? .unavailable(reason) : .stale(since: evaluatedAt ?? Date())
        }
    }

    /// Folds a new report into the ledger once.
    func sync() {
        guard let r = report().0, r.evaluatedAt != evaluatedAt else { return }
        evaluatedAt = r.evaluatedAt
        notes = r.notes
        findings = ledger.apply(r.findings, at: r.evaluatedAt)
        if persist { InsightsPreferences.ledger = ledger }
    }

    /// Findings shown: enabled rules only; open first, then dismissed and resolved.
    var shown: [Finding] {
        let rank: (Finding) -> Int = { f in
            switch f.status { case .open: 0; case .dismissed: 2; case .resolved: 1 }
        }
        return findings.filter { !disabled.contains($0.rule) && (showResolved || $0.status.isOpen) }
            .sorted { rank($0) != rank($1) ? rank($0) < rank($1) : ($0.severity != $1.severity ? $0.severity > $1.severity : $0.episode.end > $1.episode.end) }
    }

    func dismiss(_ finding: Finding) {
        ledger.dismiss(finding.id, at: now())
        findings = ledger.current
        if persist { InsightsPreferences.ledger = ledger }
    }

    func setRule(_ rule: FindingRule, on: Bool) {
        if on { disabled.remove(rule) } else { disabled.insert(rule) }
        if persist { InsightsPreferences.disabledRules = disabled }
    }

    func note(for rule: FindingRule) -> String? { notes.first { $0.rule == rule }?.text }

    // MARK: Why

    func ask(_ question: WhyQuestion) async {
        guard let reader = history() else {
            chains[question] = CauseChain(question: question, window: TimeRange(start: now(), end: now()), links: [],
                                          stop: ChainStop(kind: .notEnoughData, text: String(localized: "No recorded history yet."), facts: []))
            return
        }
        asking = question
        defer { asking = nil }
        if let chain = try? await Why.chain(question, context: RuleContext(history: reader, now: now(), coreCount: coreCount)) { chains[question] = chain }
    }

    // MARK: Evidence graphs

    /// Loads the card's small graph once: its first series, else its owner measure, over the evidence stretch.
    func loadGraph(for finding: Finding) async {
        guard graphs[finding.id] == nil, let reader = history() else { return }
        let range = finding.evidence.range.interval
        // Never finer than a minute: owner history is sampled every few seconds to minutes, and a
        // finer step leaves empty slots that break the graph into blocks.
        let step = max(60, range.duration / 60)
        var values: [Double?] = []
        if let key = finding.evidence.series.first,
           let descriptor = Self.descriptor(key), let result = try? await reader.series(descriptor, in: range, step: step) {
            values = Self.slots(result.points.map { ($0.start, $0.average) }, range: range, step: step)
        } else if case .owner(let owner) = finding.entity, let measure = finding.evidence.measures.first,
                  let stacked = try? await reader.stackedOwners(measure, in: range, step: step, top: 20),
                  let index = stacked.owners.firstIndex(where: { $0.id == owner.id }) {
            values = Self.slots(stacked.points.map { ($0.start, index < $0.values.count ? $0.values[index] : 0) }, range: range, step: step)
        }
        let top = values.compactMap { $0 }.max() ?? 0
        graphs[finding.id] = EvidenceGraph(values: values, ceiling: max(top * 1.1, 1e-9))
    }

    static func slots(_ points: [(Date, Double)], range: DateInterval, step: TimeInterval) -> [Double?] {
        let count = max(1, Int((range.duration / step).rounded(.up)))
        var out = [Double?](repeating: nil, count: count)
        for (start, value) in points {
            let i = Int(start.timeIntervalSince(range.start) / step)
            if (0..<count).contains(i) { out[i] = value }
        }
        return out
    }

    static func descriptor(_ key: SeriesKey) -> SeriesDescriptor? {
        let known: [SeriesDescriptor] = [.cpuTotal, .memoryUsed, .swapUsed, .memoryPressure, .networkIn, .networkOut, .diskWrite,
                                         .systemEnergy, .cpuTemperature, .thermalPressure, .batteryCharge,
                                         InsightSeries.diskAvailable, InsightSeries.networkConnected, InsightSeries.fanSpeed]
        return known.first { $0.key == key }
    }
}
