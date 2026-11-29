import Foundation
import Synchronization
import SightglassEngine
import SightglassHistory

/// Counts the history queries an evaluation makes, so its cost can be reported.
final class QueryMeter: Sendable {
    private let state = Mutex<[String: Int]>([:])

    func count(_ name: String) { state.withLock { $0[name, default: 0] += 1 } }

    var total: Int { state.withLock { $0.values.reduce(0, +) } }
    var byQuery: [String: Int] { state.withLock { $0 } }
}

/// A history reader that counts every query and forwards it unchanged.
struct MeteredHistory: HistoryQuerying {
    let base: any HistoryQuerying
    let meter: QueryMeter

    func series(_ descriptor: SeriesDescriptor, in range: DateInterval, step: TimeInterval) async throws -> SeriesResult {
        meter.count("series"); return try await base.series(descriptor, in: range, step: step)
    }
    func stackedOwners(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) async throws -> StackedOwners {
        meter.count("stackedOwners"); return try await base.stackedOwners(measure, in: range, step: step, top: top)
    }
    func ranking(_ measure: OwnerMeasure, at time: Date, limit: Int) async throws -> OwnerRanking? {
        meter.count("ranking"); return try await base.ranking(measure, at: time, limit: limit)
    }
    func totals(_ descriptor: SeriesDescriptor, in range: DateInterval) async throws -> SeriesTotals {
        meter.count("totals"); return try await base.totals(descriptor, in: range)
    }
    func ownerTotals(_ measure: OwnerMeasure, in range: DateInterval, limit: Int) async throws -> OwnerTotals {
        meter.count("ownerTotals"); return try await base.ownerTotals(measure, in: range, limit: limit)
    }
    func markers(in range: DateInterval, kinds: Set<MarkerKind>) async throws -> [Marker] {
        meter.count("markers"); return try await base.markers(in: range, kinds: kinds)
    }
    func gaps(in range: DateInterval) async throws -> [Gap] {
        meter.count("gaps"); return try await base.gaps(in: range)
    }
    func baseline(_ subject: BaselineSubject, window: BaselineWindow, asOf: Date, timeZone: TimeZone) async throws -> Baseline {
        meter.count("baseline"); return try await base.baseline(subject, window: window, asOf: asOf, timeZone: timeZone)
    }
    func sustained(_ subject: BaselineSubject, above threshold: Double, minutes: Double,
                   in range: DateInterval) async throws -> SustainedRun? {
        meter.count("sustained"); return try await base.sustained(subject, above: threshold, minutes: minutes, in: range)
    }
    func receipt(_ subject: ReceiptSubject, in range: DateInterval) async throws -> Receipt {
        meter.count("receipt"); return try await base.receipt(subject, in: range)
    }
    func replayFrames(series: [SeriesDescriptor], measures: [OwnerMeasure], in range: DateInterval,
                      step: TimeInterval, top: Int) async throws -> [ReplayFrame] {
        meter.count("replayFrames")
        return try await base.replayFrames(series: series, measures: measures, in: range, step: step, top: top)
    }
}

/// Everything a rule may read: history, the evaluation time and the thresholds. Rules read
/// nothing else, so a rule's output is a function of history and time.
public struct RuleContext: Sendable {
    /// Where history comes from.
    public var history: any HistoryQuerying
    /// The evaluation time; nothing after it is read.
    public var now: Date
    /// Thresholds of every rule.
    public var thresholds: InsightThresholds
    /// The zone that defines clock times in sentences and hours of day.
    public var timeZone: TimeZone
    /// Logical cores of the Mac the history was recorded on.
    public var coreCount: Int
    /// Disk held by worktrees and models, from the modules that size them.
    public var diskHoldings: [DiskHolding]

    /// Creates a context.
    public init(history: any HistoryQuerying, now: Date, thresholds: InsightThresholds = InsightThresholds(),
                timeZone: TimeZone = .current, coreCount: Int = ProcessInfo.processInfo.activeProcessorCount,
                diskHoldings: [DiskHolding] = []) {
        self.history = history; self.now = now; self.thresholds = thresholds; self.timeZone = timeZone
        self.coreCount = max(1, coreCount); self.diskHoldings = diskHoldings
    }

    /// The last `lookback` seconds before `now`.
    var lookback: DateInterval { DateInterval(start: now.addingTimeInterval(-thresholds.lookback), end: now) }

    /// "14:02" in the context's zone.
    func clock(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// "14:02–14:14".
    func span(_ range: TimeRange) -> String { "\(clock(range.start))–\(clock(range.end))" }

    /// Steps of a series, the last one cut at the evaluation time: a bucket still filling never
    /// claims time that has not passed.
    func steps(_ points: [SeriesPoint]) -> [Step] { clamp(points.map(Step.init)) }

    /// Steps of an owner layer, cut at the evaluation time.
    func layer(_ stacked: StackedOwners, index: Int) -> [Step] { clamp(Step.layer(stacked, index: index)) }

    func clamp(_ steps: [Step]) -> [Step] {
        steps.compactMap { step in
            guard step.start < now else { return nil }
            var cut = step
            if cut.end > now { cut.width = now.timeIntervalSince(cut.start) }
            return cut
        }
    }

    /// True when a stretch ending at `end` still holds at the evaluation time.
    func isOngoing(_ end: Date, step: TimeInterval = 0) -> Bool {
        end >= now.addingTimeInterval(-(thresholds.ongoingSlack + step))
    }
}

/// A note on a rule that produced nothing because its data is missing, so silence is never
/// mistaken for "all clear".
public struct RuleNote: Sendable, Hashable, Codable {
    /// The rule.
    public var rule: FindingRule
    /// Why it could not judge.
    public var text: String
}
