import Foundation
import SightglassEngine
import SightglassHistory

/// What an alert rule watches.
public enum AlertSubject: Sendable, Hashable, Codable {
    /// A system series, judged on its level in display units (cores busy, bytes, °C...).
    case series(SeriesDescriptor)
    /// One owner's measure, judged on its level in display units (share of one core, watts, bytes...).
    case owner(OwnerID, OwnerMeasure)
}

/// Above or below the threshold.
public enum AlertComparison: String, Sendable, Codable {
    /// The level is above the threshold.
    case above
    /// The level is below the threshold.
    case below
}

/// A daily stretch when nothing fires, by minute of the local day. A stretch whose start is
/// later than its end runs across midnight (22:00–07:00).
public struct QuietHours: Sendable, Hashable, Codable {
    /// First quiet minute of the day, 0...1439.
    public var startMinute: Int
    /// First minute that is no longer quiet, 0...1439.
    public var endMinute: Int

    /// Creates quiet hours from "HH:mm"-style hours and minutes.
    public init(from start: (hour: Int, minute: Int), to end: (hour: Int, minute: Int)) {
        startMinute = ((start.hour * 60 + start.minute) % 1_440 + 1_440) % 1_440
        endMinute = ((end.hour * 60 + end.minute) % 1_440 + 1_440) % 1_440
    }

    /// True when `date` falls in the quiet stretch in `timeZone`. Equal start and end mean never quiet.
    public func contains(_ date: Date, timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        if startMinute == endMinute { return false }
        if startMinute < endMinute { return minute >= startMinute && minute < endMinute }
        return minute >= startMinute || minute < endMinute
    }
}

/// A rule: when the subject is above (or below) the threshold for at least `duration`, fire,
/// except in quiet hours and not sooner than `minimumInterval` after the last firing.
public struct AlertRule: Sendable, Hashable, Codable, Identifiable {
    /// Stable identity.
    public var id: String
    /// Shown name.
    public var name: String
    /// What is watched.
    public var subject: AlertSubject
    /// Above or below.
    public var comparison: AlertComparison
    /// The threshold in the subject's display units.
    public var threshold: Double
    /// How long the condition must hold, in seconds.
    public var duration: TimeInterval
    /// When nothing fires; a condition met in quiet hours fires when they end if it still holds.
    public var quietHours: QuietHours?
    /// Shortest time between two firings, in seconds.
    public var minimumInterval: TimeInterval
    /// Off rules cost nothing.
    public var enabled: Bool

    /// Creates a rule.
    public init(id: String, name: String, subject: AlertSubject, comparison: AlertComparison = .above, threshold: Double,
                duration: TimeInterval, quietHours: QuietHours? = nil, minimumInterval: TimeInterval = 3_600, enabled: Bool = true) {
        self.id = id; self.name = name; self.subject = subject; self.comparison = comparison; self.threshold = threshold
        self.duration = duration; self.quietHours = quietHours; self.minimumInterval = minimumInterval; self.enabled = enabled
    }

    /// Width of the steps the rule is judged on: one minute, the finest width history keeps
    /// for system series over 7 days, so live firing and a 7-day backtest read the same buckets.
    public static let step: TimeInterval = 60
}

/// One firing.
public struct AlertFiring: Sendable, Hashable, Codable {
    /// The rule.
    public var ruleID: String
    /// When it fired: the end of the step where the condition had held for the rule's duration
    /// (later if that fell in quiet hours or too soon after the previous firing).
    public var time: Date
    /// When the condition started holding.
    public var since: Date
    /// The level of the step it fired on, in display units.
    public var level: Double
    /// The furthest level reached in the run so far.
    public var extreme: Double
    /// Numbers behind it.
    public var facts: [Fact]

    /// Creates a firing.
    public init(ruleID: String, time: Date, since: Date, level: Double, extreme: Double, facts: [Fact]) {
        self.ruleID = ruleID; self.time = time; self.since = since; self.level = level; self.extreme = extreme; self.facts = facts
    }
}

/// The evaluation state of one rule: where it has read to and what it is in the middle of.
/// Persist it between live evaluations; a backtest starts from a fresh one.
public struct AlertMachine: Sendable, Hashable, Codable {
    /// The last firing.
    public private(set) var lastFiredAt: Date?
    /// End of the last step consumed; the next evaluation reads from here.
    public private(set) var consumedThrough: Date?
    private var runStart: Date?
    private var runElapsed: TimeInterval = 0
    private var runFired = false
    private var runExtreme: Double = 0
    private var lastStep: StepRef?

    private struct StepRef: Sendable, Hashable, Codable { var start: Date; var width: TimeInterval }

    /// A fresh machine.
    public init() {}

    /// Consumes steps in time order and returns the firings. Steps that end at or before
    /// `consumedThrough` are skipped, so overlapping reads never fire twice.
    mutating func consume(_ steps: [Step], gaps: [Gap], rule: AlertRule, timeZone: TimeZone) -> [AlertFiring] {
        var firings: [AlertFiring] = []
        for step in steps {
            if let through = consumedThrough, step.end <= through { continue }
            let holds = (rule.comparison == .above ? step.level > rule.threshold : step.level < rule.threshold)
                && step.covered >= step.width * 0.5
            let continues = lastStep.map { Runs.contiguous(Step(start: $0.start, width: $0.width, level: 0, peak: 0, low: 0, peakAt: $0.start,
                                                                covered: $0.width, estimated: false), step, gaps: gaps) } ?? false
            if holds {
                if runStart == nil || !continues {
                    runStart = step.start; runElapsed = 0; runFired = false; runExtreme = step.level
                }
                runElapsed += step.width
                runExtreme = rule.comparison == .above ? max(runExtreme, step.level) : min(runExtreme, step.level)
                let time = step.end
                if !runFired, runElapsed >= rule.duration, !(rule.quietHours?.contains(time, timeZone: timeZone) ?? false),
                   lastFiredAt.map({ time.timeIntervalSince($0) >= rule.minimumInterval }) ?? true, let since = runStart {
                    let run = TimeRange(start: since, end: time)
                    let unit = AlertEvaluator.unit(rule.subject)
                    firings.append(AlertFiring(ruleID: rule.id, time: time, since: since, level: step.level, extreme: runExtreme,
                                               facts: [Fact("level", step.level, unit, range: step.range),
                                                       Fact(rule.comparison == .above ? "highest" : "lowest", runExtreme, unit, range: run),
                                                       Fact("held for", runElapsed, .seconds, range: run)]))
                    runFired = true
                    lastFiredAt = time
                }
            } else {
                runStart = nil; runElapsed = 0; runFired = false
            }
            lastStep = StepRef(start: step.start, width: step.width)
            consumedThrough = step.end
        }
        return firings
    }
}

/// How many times a rule would have fired over a stretch.
public struct AlertBacktest: Sendable, Hashable, Codable {
    /// The rule.
    public var rule: AlertRule
    /// The stretch replayed.
    public var range: TimeRange
    /// Every firing, oldest first.
    public var firings: [AlertFiring]
    /// Recorded time in the stretch, in seconds; firings can only come from recorded time.
    public var coveredSeconds: Double
    /// Steps judged on coarser buckets than one minute (older owner history is kept at 5 minutes).
    public var coarseSteps: Int
}

/// Evaluates alert rules as a pure function of history and time.
public enum AlertEvaluator {
    /// How long after a step ends before it is judged live, so samples still being written are in.
    public static let settle: TimeInterval = 10

    static func unit(_ subject: AlertSubject) -> FactUnit {
        switch subject {
        case .series(let d):
            switch d.unit {
            case .coreNanoseconds: .cores
            case .nanojoules: .watts
            // A counter's level is its rate per second, so traffic reads "2.4 MB/s", not "2.4 MB".
            case .bytes: d.kind == .counter ? .transferRate : .bytes
            case .millidegreesCelsius: .celsius
            case .partsPerMillion: .fraction
            case .level: .level
            case .microseconds: .milliseconds
            }
        case .owner(_, let measure):
            switch measure {
            case .cpuTime: .shareOfCore
            case .energy: .watts
            case .memory: .bytes
            case .diskRead, .diskWrite, .networkIn, .networkOut: .transferRate
            }
        }
    }

    /// The rule's steps over a range, with the gaps that overlap it.
    static func steps(_ rule: AlertRule, history: any HistoryQuerying, in range: DateInterval) async throws -> (steps: [Step], gaps: [Gap]) {
        switch rule.subject {
        case .series(let descriptor):
            let result = try await history.series(descriptor, in: range, step: AlertRule.step)
            return (result.points.map(Step.init), result.gaps)
        case .owner(let id, let measure):
            let stacked = try await history.stackedOwners(measure, in: range, step: AlertRule.step, top: 50)
            guard let index = stacked.owners.firstIndex(where: { $0.id == id }) else {
                // Not among the top owners anywhere in the range: its level is never known by name.
                let zero = stacked.points.map { Step(start: $0.start, width: $0.width, level: 0, peak: 0, low: 0, peakAt: $0.start,
                                                     covered: $0.coveredSeconds, estimated: true) }
                return (rule.comparison == .above ? zero : [], stacked.gaps)
            }
            let named = Dictionary(Step.layer(stacked, index: index).map { ($0.start, $0) }, uniquingKeysWith: { a, _ in a })
            // A step where the owner has no value by name counts as zero for "above" (it is not
            // above anything the top owners are not) and is unknown, so skipped, for "below".
            let steps = stacked.points.compactMap { point -> Step? in
                if let step = named[point.start] { return step }
                guard rule.comparison == .above else { return nil }
                return Step(start: point.start, width: point.width, level: 0, peak: 0, low: 0, peakAt: point.start,
                            covered: point.coveredSeconds, estimated: true)
            }
            return (steps, stacked.gaps)
        }
    }

    /// Every firing over `range`, from a fresh machine: "would have fired N times".
    public static func backtest(_ rule: AlertRule, history: any HistoryQuerying, in range: DateInterval,
                                timeZone: TimeZone = .current) async throws -> AlertBacktest {
        var machine = AlertMachine()
        let read = try await steps(rule, history: history, in: range)
        let complete = read.steps.filter { $0.end <= range.end }
        let firings = machine.consume(complete, gaps: read.gaps, rule: rule, timeZone: timeZone)
        return AlertBacktest(rule: rule, range: TimeRange(start: range.start, end: range.end), firings: firings,
                             coveredSeconds: complete.reduce(0) { $0 + $1.covered },
                             coarseSteps: complete.filter { $0.width > AlertRule.step + 0.5 }.count)
    }

    /// Live evaluation: reads only the steps completed since the machine's last read and
    /// returns new firings. A fresh machine starts `duration` plus two steps before `now`.
    public static func evaluate(_ rule: AlertRule, history: any HistoryQuerying, at now: Date, machine: inout AlertMachine,
                                timeZone: TimeZone = .current) async throws -> [AlertFiring] {
        guard rule.enabled else { return [] }
        let step = AlertRule.step
        let endSeconds = ((now.timeIntervalSince1970 - settle) / step).rounded(.down) * step
        let end = Date(timeIntervalSince1970: endSeconds)
        let fresh = Date(timeIntervalSince1970: ((now.timeIntervalSince1970 - rule.duration - 2 * step) / step).rounded(.down) * step)
        // Read from one step before the resume point so contiguity with the last step can be judged.
        let start = machine.consumedThrough.map { $0.addingTimeInterval(-step) } ?? fresh
        guard end > start else { return [] }
        let read = try await steps(rule, history: history, in: DateInterval(start: start, end: end))
        return machine.consume(read.steps.filter { $0.end <= end }, gaps: read.gaps, rule: rule, timeZone: timeZone)
    }
}
