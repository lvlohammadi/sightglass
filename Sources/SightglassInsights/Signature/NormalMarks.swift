import Foundation
import SightglassEngine
import SightglassHistory

/// A quiet mark that a value is outside what is usual on this Mac (DESIGN 15.4).
public struct NormalMark: Sendable, Hashable, Codable {
    /// Which kind of mark.
    public enum Kind: String, Sendable, Codable {
        /// "2.1× its usual memory".
        case aboveUsual
        /// "first time above 80% for 10 minutes".
        case firstTime
    }
    /// Which kind of mark.
    public var kind: Kind
    /// The mark as shown.
    public var text: String
    /// The numbers behind it.
    public var facts: [Fact]
}

/// What was found for one subject.
public struct NormalReport: Sendable, Hashable, Codable {
    /// The subject's name, as shown ("Xcode memory").
    public var subject: String
    /// The value judged, in display units, and the stretch it is the average of.
    public var value: Fact?
    /// Marks to show; empty when the value is usual or nothing can be claimed.
    public var marks: [NormalMark]
    /// What could not be claimed and why ("7 days of history are needed; 2 d 4 h recorded").
    public var unclaimed: [String]
}

/// What to check for one subject.
public struct NormalRequest: Sendable {
    /// What is judged.
    public var subject: BaselineSubject
    /// Its name as shown ("Xcode memory").
    public var name: String
    /// The noun in the mark ("memory" in "2.1× its usual memory").
    public var noun: String
    /// How to show the value.
    public var unit: FactUnit
    /// The value to judge, in display units; nil to use its average over the last `valueWindow`.
    public var value: Double?
    /// For "first time above": the threshold in display units, its text ("80%"), and minutes.
    public var firstTime: (threshold: Double, label: String, minutes: Double)?

    /// Creates a request.
    public init(subject: BaselineSubject, name: String, noun: String, unit: FactUnit, value: Double? = nil,
                firstTime: (threshold: Double, label: String, minutes: Double)? = nil) {
        self.subject = subject; self.name = name; self.noun = noun; self.unit = unit; self.value = value
        self.firstTime = firstTime
    }
}

/// Settings for the marks.
public struct NormalSettings: Sendable, Equatable {
    /// The baseline window.
    public var window: BaselineWindow = .week
    /// Fewest past hours at this hour of day before a band is used; never below the window's own minimum.
    public var minimumHours: Int = 4
    /// Smallest ratio to the median that is marked.
    public var minimumRatio: Double = 1.5
    /// A value must also be above the band's upper quartile by this many band widths.
    public var minimumSpreads: Double = 0
    /// Recorded history needed before "first time" is claimed.
    public var firstTimeHistory: TimeInterval = 7 * 86_400
    /// How far back the latest run above the threshold is looked for.
    public var firstTimeLookback: TimeInterval = 3_600
    /// The stretch averaged when the value is not given.
    public var valueWindow: TimeInterval = 900
    /// Product defaults.
    public init() {}
}

/// Turns the history module's baselines into marks.
public enum NormalForThisMac {
    /// Judges one subject at `context.now`.
    public static func report(_ request: NormalRequest, context c: RuleContext,
                              settings s: NormalSettings = NormalSettings()) async throws -> NormalReport {
        var report = NormalReport(subject: request.name, value: nil, marks: [], unclaimed: [])
        let valueRange = TimeRange(start: c.now.addingTimeInterval(-s.valueWindow), end: c.now)
        let value: Double?
        if let given = request.value { value = given } else { value = try await average(request.subject, valueRange, c) }
        if let value {
            report.value = Fact("value", value, request.unit, range: request.value == nil ? valueRange : nil, at: request.value == nil ? nil : c.now)
            let baseline = try await c.history.baseline(request.subject, window: s.window, asOf: c.now, timeZone: c.timeZone)
            let need = max(s.minimumHours, s.window.minimumHours)
            switch baseline.status(at: c.now) {
            case .notEnoughHistory(let have, _):
                report.unclaimed.append("Not enough history at this hour of day: \(have) of \(need) hours.")
            case .ready(let band) where band.hours < need:
                report.unclaimed.append("Not enough history at this hour of day: \(band.hours) of \(need) hours.")
            case .ready(let band):
                if let comparison = baseline.compare(value, at: c.now), comparison.position == .above,
                   let ratio = comparison.ratio, ratio >= s.minimumRatio, (comparison.spreads ?? .infinity) >= s.minimumSpreads {
                    let facts = [Fact("value", value, request.unit, range: report.value?.range),
                                 Fact("usual (median)", band.median, request.unit),
                                 Fact("usual range top", band.upper, request.unit),
                                 Fact("ratio", ratio, .ratio),
                                 Fact("hours behind the band", Double(band.hours), .count)]
                    report.marks.append(NormalMark(kind: .aboveUsual, text: "\(FactFormat.text(ratio, .ratio)) its usual \(request.noun)",
                                                   facts: facts))
                }
            }
        } else {
            report.unclaimed.append("No value recorded in the last \(Format.duration(seconds: s.valueWindow)).")
        }
        if let check = request.firstTime {
            let range = DateInterval(start: c.now.addingTimeInterval(-s.firstTimeLookback), end: c.now)
            if let run = try await c.history.sustained(request.subject, above: check.threshold, minutes: check.minutes, in: range) {
                let history = c.now.timeIntervalSince(run.historyCheckedFrom)
                if !run.isFirst {
                    // Not the first time: nothing to mark.
                } else if history < s.firstTimeHistory {
                    report.unclaimed.append("Above \(check.label) for \(Format.fixed(check.minutes, decimals: 0)) minutes, but only "
                                            + "\(Format.duration(seconds: history)) of history is recorded; "
                                            + "\(Format.duration(seconds: s.firstTimeHistory)) are needed to call it the first time.")
                } else {
                    let span = TimeRange(start: run.start, end: run.end)
                    let facts = [Fact("above \(check.label) for", run.duration, .seconds, range: span),
                                 Fact("peak", run.peak, request.unit, range: span),
                                 Fact("history checked from", run.historyCheckedFrom.timeIntervalSince1970, .date, at: run.historyCheckedFrom),
                                 Fact("coarsest step checked", run.coarsestWidthChecked, .seconds)]
                    report.marks.append(NormalMark(kind: .firstTime,
                                                   text: "first time above \(check.label) for \(Format.fixed(check.minutes, decimals: 0)) minutes",
                                                   facts: facts))
                }
            }
        }
        return report
    }

    /// The subject's average over a stretch, from stored sums.
    static func average(_ subject: BaselineSubject, _ range: TimeRange, _ c: RuleContext) async throws -> Double? {
        switch subject {
        case .series(let descriptor):
            return try await c.history.totals(descriptor, in: range.interval).average
        case .owner(let id, let measure):
            let totals = try await c.history.ownerTotals(measure, in: range.interval, limit: 50)
            return totals.owners.first { $0.owner?.id == id }?.average
        case .worktree:
            return nil
        }
    }
}
