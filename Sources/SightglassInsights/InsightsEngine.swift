import Darwin
import Foundation
import SightglassEngine
import SightglassHistory

/// What one evaluation should compute. Anything not asked for is not read.
public struct InsightsRequest: Sendable {
    /// Finding rules to run.
    public var rules: Set<FindingRule>
    /// Questions to answer.
    public var why: Set<WhyQuestion>
    /// Subjects to judge against their usual range.
    public var normal: [NormalRequest]
    /// Whether to compute battery impact.
    public var batteryImpact: Bool
    /// macOS's own battery time remaining, if the caller has it (for battery impact).
    public var batteryRemainingSeconds: Double?

    /// Creates a request; the default asks for nothing.
    public init(rules: Set<FindingRule> = [], why: Set<WhyQuestion> = [], normal: [NormalRequest] = [],
                batteryImpact: Bool = false, batteryRemainingSeconds: Double? = nil) {
        self.rules = rules; self.why = why; self.normal = normal; self.batteryImpact = batteryImpact
        self.batteryRemainingSeconds = batteryRemainingSeconds
    }

    /// Every finding rule.
    public static let allFindings = InsightsRequest(rules: Set(FindingRule.allCases))

    /// True when nothing is asked for.
    public var isEmpty: Bool { rules.isEmpty && why.isEmpty && normal.isEmpty && !batteryImpact }
}

/// What one evaluation cost.
public struct EvaluationCost: Sendable, Hashable, Codable {
    /// History queries made.
    public var queries: Int
    /// Queries by kind ("series", "ownerTotals"...).
    public var queriesByKind: [String: Int]
    /// Wall-clock time of the evaluation, in seconds.
    public var wallSeconds: Double
    /// CPU time of the whole process during the evaluation (user + system), in seconds. Other
    /// threads of the process count too, so this is an upper bound.
    public var processCPUSeconds: Double

    /// Nothing was read.
    public static let zero = EvaluationCost(queries: 0, queriesByKind: [:], wallSeconds: 0, processCPUSeconds: 0)
}

/// Everything one evaluation produced.
public struct InsightsReport: Sendable, Hashable, Codable {
    /// The evaluation time.
    public var evaluatedAt: Date
    /// Findings of this evaluation, most severe first. Fold them into a `FindingLedger` to keep
    /// identities and lifecycle across evaluations.
    public var findings: [Finding]
    /// Rules that could not judge, and why.
    public var notes: [RuleNote]
    /// Cause chains, in question order.
    public var chains: [CauseChain]
    /// Marks against the usual range, in request order.
    public var normal: [NormalReport]
    /// Battery impact, when asked for.
    public var batteryImpact: BatteryImpactResult?
    /// What it cost.
    public var cost: EvaluationCost
}

/// Runs the insights over recorded history. It holds no timer and samples nothing: the caller
/// decides when to evaluate (on demand, or at a slow cadence while a view or rule needs it),
/// and an empty request reads nothing.
public struct InsightsEngine: Sendable {
    /// Where history comes from.
    public var history: any HistoryQuerying
    /// Rule thresholds.
    public var thresholds: InsightThresholds
    /// Cause-chain settings.
    public var whySettings: WhySettings
    /// Baseline-mark settings.
    public var normalSettings: NormalSettings
    /// The zone for clock times and hours of day.
    public var timeZone: TimeZone
    /// Logical cores of the Mac the history was recorded on.
    public var coreCount: Int
    /// Disk held by worktrees and models, from the modules that size them.
    public var diskHoldings: [DiskHolding]

    /// Creates an engine.
    public init(history: any HistoryQuerying, thresholds: InsightThresholds = InsightThresholds(),
                whySettings: WhySettings = WhySettings(), normalSettings: NormalSettings = NormalSettings(),
                timeZone: TimeZone = .current, coreCount: Int = ProcessInfo.processInfo.activeProcessorCount,
                diskHoldings: [DiskHolding] = []) {
        self.history = history; self.thresholds = thresholds; self.whySettings = whySettings
        self.normalSettings = normalSettings; self.timeZone = timeZone; self.coreCount = coreCount
        self.diskHoldings = diskHoldings
    }

    /// Evaluates `request` as of `now`. The output depends only on history up to `now`, the
    /// request and the settings.
    public func evaluate(_ request: InsightsRequest, at now: Date) async throws -> InsightsReport {
        guard !request.isEmpty else {
            return InsightsReport(evaluatedAt: now, findings: [], notes: [], chains: [], normal: [], batteryImpact: nil, cost: .zero)
        }
        let meter = QueryMeter()
        let clock = ContinuousClock()
        let started = clock.now
        let cpuBefore = Self.processCPUSeconds()
        let context = RuleContext(history: MeteredHistory(base: history, meter: meter), now: now, thresholds: thresholds,
                                  timeZone: timeZone, coreCount: coreCount, diskHoldings: diskHoldings)
        var findings: [Finding] = []
        var notes: [RuleNote] = []
        for rule in request.rules.sorted() {
            let result = try await Rules.run(rule, context)
            findings += result.findings
            notes += result.notes
        }
        var chains: [CauseChain] = []
        for question in WhyQuestion.allCases where request.why.contains(question) {
            chains.append(try await Why.chain(question, context: context, settings: whySettings))
        }
        var normal: [NormalReport] = []
        for item in request.normal {
            normal.append(try await NormalForThisMac.report(item, context: context, settings: normalSettings))
        }
        let battery = request.batteryImpact
            ? try await BatteryImpact.evaluate(context: context, remainingSeconds: request.batteryRemainingSeconds) : nil
        let elapsed = clock.now - started
        let cost = EvaluationCost(queries: meter.total, queriesByKind: meter.byQuery,
                                  wallSeconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18,
                                  processCPUSeconds: max(0, Self.processCPUSeconds() - cpuBefore))
        return InsightsReport(evaluatedAt: now, findings: findings.ordered(),
                              notes: notes.sorted { ($0.rule, $0.text) < ($1.rule, $1.text) },
                              chains: chains, normal: normal, batteryImpact: battery, cost: cost)
    }

    static func processCPUSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
    }
}
