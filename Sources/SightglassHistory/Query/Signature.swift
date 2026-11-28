import Foundation
import SightglassEngine

// MARK: Baselines (DESIGN 15.4, "Normal for this Mac")

/// How far back a baseline looks.
public enum BaselineWindow: Int, Sendable, CaseIterable {
    /// The last 7 days.
    case week = 7
    /// The last 30 days.
    case month = 30

    /// Hours of history needed at one hour of the day before a band is given: 4 of the 7
    /// possible for a week, 12 of the 30 possible for a month.
    public var minimumHours: Int { self == .week ? 4 : 12 }
}

/// What a baseline is computed for.
public enum BaselineSubject: Sendable, Hashable {
    /// One owner's measure.
    case owner(OwnerID, OwnerMeasure)
    /// One worktree's measure (nil path: processes not in any worktree).
    case worktree(String?, OwnerMeasure)
    /// A system vitals series.
    case series(SeriesDescriptor)

    var kind: SeriesKind {
        switch self {
        case .owner(_, let m), .worktree(_, let m): m.kind
        case .series(let d): d.kind
        }
    }

    var unit: HistoryUnit {
        switch self {
        case .owner(_, let m), .worktree(_, let m): m.unit
        case .series(let d): d.unit
        }
    }
}

/// The usual range at one hour of the day: median and quartiles of that hour's level over the
/// window, in display units.
public struct BaselineBand: Sendable, Equatable {
    /// Local hour of day, 0...23.
    public var hourOfDay: Int
    /// Number of past hours the band is computed from.
    public var hours: Int
    /// How many of them include estimated samples or intervals where the owner may have been
    /// folded into "other".
    public var estimatedHours: Int
    /// Median hourly level.
    public var median: Double
    /// Lower quartile (Tukey's lower hinge).
    public var lower: Double
    /// Upper quartile (Tukey's upper hinge).
    public var upper: Double
}

/// Whether a band exists at a given time.
public enum BaselineStatus: Sendable, Equatable {
    /// A band exists.
    case ready(BaselineBand)
    /// Fewer past hours than the window's minimum at this hour of day.
    case notEnoughHistory(have: Int, need: Int)
}

/// Where a value sits against its band.
public struct BaselineComparison: Sendable, Equatable {
    /// Below, inside or above the band.
    public enum Position: Sendable, Equatable { case below, within, above }
    /// The value compared, in display units.
    public var value: Double
    /// The band it was compared with.
    public var band: BaselineBand
    /// Value divided by the median ("2.1× its usual"); nil when the median is zero.
    public var ratio: Double?
    /// Below, inside or above.
    public var position: Position
    /// Distance outside the band in units of its width (upper − lower); 0 inside the band,
    /// nil when the band has no width and the value is outside it.
    public var spreads: Double?
}

/// A subject's usual range by local hour of day.
///
/// Built from whole UTC clock hours before `asOf` within the window, each hour's level an exact
/// ratio of integer sums. The median and quartiles are order statistics (Tukey's hinges), so the
/// same history always gives the same band. In time zones offset by a half or quarter hour, an
/// hour counts for the local hour in which it starts.
public struct Baseline: Sendable, Equatable {
    /// What it was computed for.
    public var subject: BaselineSubject
    /// The window.
    public var window: BaselineWindow
    /// Hours before this instant were used.
    public var asOf: Date
    /// The zone that defines hours of day.
    public var timeZone: TimeZone
    /// Past hours available at each hour of day (24 entries).
    public var hoursAvailable: [Int]
    /// Bands, by hour of day, where enough history exists.
    public var bands: [Int: BaselineBand]

    /// Local hour of day of an instant.
    public func hourOfDay(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.component(.hour, from: date)
    }

    /// The band for an instant's hour of day, or how much history is missing.
    public func status(at date: Date) -> BaselineStatus {
        let hour = hourOfDay(date)
        if let band = bands[hour] { return .ready(band) }
        return .notEnoughHistory(have: hoursAvailable[hour], need: window.minimumHours)
    }

    /// How a value at an instant compares with the usual range; nil without enough history.
    public func compare(_ value: Double, at date: Date) -> BaselineComparison? {
        guard case .ready(let band) = status(at: date) else { return nil }
        return Baselines.compare(value, band: band)
    }
}

/// One step of a band drawn behind a line.
public struct BaselineBandPoint: Sendable, Equatable {
    /// Start of the step.
    public var start: Date
    /// Width of the step in seconds.
    public var width: TimeInterval
    /// The band for the step's hour of day, or how much history is missing.
    public var status: BaselineStatus
}

/// A stretch where a subject stayed above a threshold.
public struct SustainedRun: Sendable, Equatable {
    /// Start of the first bucket above the threshold.
    public var start: Date
    /// End of the last bucket above it.
    public var end: Date
    /// Highest bucket level in the run, in display units.
    public var peak: Double
    /// True when no earlier run as long, above the same threshold, exists in stored history.
    public var isFirst: Bool
    /// The oldest stored bucket that was checked.
    public var historyCheckedFrom: Date
    /// The widest bucket checked, in seconds. Older history is coarser, so a short run in old
    /// data is judged on bucket averages and may not be seen; "first" is relative to that.
    public var coarsestWidthChecked: TimeInterval

    /// Length of the run in seconds.
    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

// MARK: Receipts (DESIGN 15.5)

/// What a receipt is for.
public enum ReceiptSubject: Sendable, Hashable {
    /// A set of owners, such as an agent session and the tools it started.
    case owners(Set<OwnerID>)
    /// A worktree (nil path: processes not in any worktree).
    case worktree(String?)
}

/// One counted figure on a receipt, from stored integer sums.
public struct ReceiptFigure: Sendable, Equatable {
    /// The measure.
    public var measure: OwnerMeasure
    /// Exact sum over every stored interval where the subject was kept by name.
    public var sum: Int64
    /// The most that could be missing: the "other" rows of intervals where part of the subject
    /// was not kept by name. Zero means `sum` is the whole amount.
    public var possiblyInOther: Int64
    /// False when nothing was recorded for this measure in the span (for example per-owner
    /// network, which this macOS does not report).
    public var available: Bool
}

/// What a piece of work cost over a span.
public struct Receipt: Sendable, Equatable {
    /// What it is for.
    public var subject: ReceiptSubject
    /// The span asked for.
    public var range: DateInterval
    /// What was summed: stored intervals that start in the span.
    public var summed: DateInterval?
    /// Monotonic time covered by samples in the span, in seconds.
    public var coveredSeconds: Double
    /// CPU time in core-nanoseconds.
    public var cpuTime: ReceiptFigure
    /// Energy in nanojoules.
    public var energy: ReceiptFigure
    /// Bytes read from disk.
    public var diskRead: ReceiptFigure
    /// Bytes written to disk.
    public var diskWrite: ReceiptFigure
    /// Bytes received.
    public var networkIn: ReceiptFigure
    /// Bytes sent.
    public var networkOut: ReceiptFigure
    /// Highest memory footprint in bytes; nil when none was recorded.
    public var peakMemoryBytes: Double?
    /// When memory peaked.
    public var peakMemoryAt: Date?
    /// True for a single owner or worktree, whose per-sample peak is stored. For a set of owners
    /// it is the highest sum of their interval averages, a lower bound of the true peak.
    public var peakMemoryExact: Bool

    /// Span length in seconds.
    public var duration: TimeInterval { range.duration }
    /// CPU time in core-seconds.
    public var coreSeconds: Double { Double(cpuTime.sum) / 1e9 }
    /// Energy in watt-hours.
    public var wattHours: Double { Double(energy.sum) / 3.6e12 }
}

/// A receipt and the same figures for the previous comparable span.
public struct ReceiptComparison: Sendable, Equatable {
    /// The span asked for.
    public var current: Receipt
    /// The span compared with.
    public var previous: Receipt
}

// MARK: Replay (DESIGN 15.2, "Rewind")

/// Everything recorded at one step, for replaying history at speed.
public struct ReplayFrame: Sendable, Equatable {
    /// Start of the step.
    public var start: Date
    /// Width of the step in seconds (wider where history is coarser).
    public var width: TimeInterval
    /// Each requested series' bucket at this step; a series with no sample here is absent.
    public var values: [SeriesKey: SeriesPoint]
    /// Owners at this step for each requested measure, from the finest stored interval that holds it.
    public var rankings: [OwnerMeasure: OwnerRanking]
}

/// Streams a range page by page in time order: one snapshot read per page instead of one query
/// per frame. Frames are never repeated across pages.
public struct ReplayCursor: Sendable {
    private let source: any HistoryQuerying
    private let range: DateInterval
    private let series: [SeriesDescriptor]
    private let measures: [OwnerMeasure]
    private let top: Int
    private let step: TimeInterval
    private let page: TimeInterval
    private var position: Date

    /// Creates a cursor over `range`. `pageSeconds` is how much history each `next()` reads.
    public init(source: any HistoryQuerying, range: DateInterval, series: [SeriesDescriptor],
                measures: [OwnerMeasure] = [.cpuTime], top: Int = 5, step: TimeInterval = 1, pageSeconds: TimeInterval = 300) {
        self.source = source; self.range = range; self.series = series; self.measures = measures
        self.top = top; self.step = step; self.page = max(1, pageSeconds); self.position = range.start
    }

    /// The next page of frames, or nil when the range is done. A page can be empty where
    /// nothing was recorded.
    public mutating func next() async throws -> [ReplayFrame]? {
        guard position < range.end else { return nil }
        let end = min(range.end, position.addingTimeInterval(page))
        let frames = try await source.replayFrames(series: series, measures: measures,
                                                   in: DateInterval(start: position, end: end), step: step, top: top)
        position = end
        return frames
    }
}

// MARK: Arithmetic

enum Baselines {
    /// Median of sorted values: the middle one, or the mean of the two middle ones.
    static func median(_ sorted: ArraySlice<Double>) -> Double {
        let n = sorted.count
        let mid = sorted.startIndex + n / 2
        return n % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    /// Median and Tukey's hinges (medians of the lower and upper halves, excluding the median
    /// itself when the count is odd). Needs at least one value.
    static func summary(_ values: [Double]) -> (median: Double, lower: Double, upper: Double) {
        let sorted = values.sorted()
        let n = sorted.count
        let all = sorted[...]
        guard n > 1 else { return (sorted[0], sorted[0], sorted[0]) }
        let half = n / 2
        let lowerHalf = sorted[0..<half]
        let upperHalf = sorted[(n - half)..<n]
        return (median(all), median(lowerHalf), median(upperHalf))
    }

    static func compare(_ value: Double, band: BaselineBand) -> BaselineComparison {
        let width = band.upper - band.lower
        let position: BaselineComparison.Position = value < band.lower ? .below : (value > band.upper ? .above : .within)
        let outside = position == .above ? value - band.upper : (position == .below ? band.lower - value : 0)
        let spreads: Double? = position == .within ? 0 : (width > 0 ? outside / width : nil)
        return BaselineComparison(value: value, band: band, ratio: band.median != 0 ? value / band.median : nil,
                                  position: position, spreads: spreads)
    }

    static func build(_ values: [HourValue], subject: BaselineSubject, window: BaselineWindow, asOf: Date,
                      timeZone: TimeZone) -> Baseline {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var levels = Array(repeating: [Double](), count: 24)
        var estimated = Array(repeating: 0, count: 24)
        for value in values {
            guard let level = Hourly.level(value, kind: subject.kind, unit: subject.unit) else { continue }
            let hour = calendar.component(.hour, from: TimeMath.date(value.hour))
            levels[hour].append(level)
            if value.estimatedCount > 0 { estimated[hour] += 1 }
        }
        var bands: [Int: BaselineBand] = [:]
        for hour in 0..<24 where levels[hour].count >= window.minimumHours {
            let s = summary(levels[hour])
            bands[hour] = BaselineBand(hourOfDay: hour, hours: levels[hour].count, estimatedHours: estimated[hour],
                                       median: s.median, lower: s.lower, upper: s.upper)
        }
        return Baseline(subject: subject, window: window, asOf: asOf, timeZone: timeZone,
                        hoursAvailable: levels.map(\.count), bands: bands)
    }

    /// Bucket levels of a subject in time order, nil where it was not kept by name.
    static func levels(series rows: [SeriesRow], descriptor: SeriesDescriptor) -> [(t: Int64, width: Int64, level: Double?)] {
        var merged: [Int64: (Int64, SeriesBucket)] = [:]
        for row in rows {
            if let existing = merged[row.t] {
                merged[row.t] = (max(existing.0, row.width), existing.1.merged(row.bucket))
            } else {
                merged[row.t] = (row.width, row.bucket)
            }
        }
        return merged.sorted { $0.key < $1.key }.map { t, entry in
            (t, entry.0, QueryEngine.average(kind: descriptor.kind, unit: descriptor.unit, sum: entry.1.sum,
                                             durationNanoseconds: entry.1.durationNanoseconds, count: entry.1.count))
        }
    }

    static func levels(usage rows: [UsageRow], slot: Int64, measure: OwnerMeasure) -> [(t: Int64, width: Int64, level: Double?)] {
        var intervals: [Int64: (width: Int64, total: UsageBucket?, mine: Int64?)] = [:]
        for row in rows {
            var entry = intervals[row.t] ?? (row.width, nil, nil)
            entry.width = max(entry.width, row.width)
            if row.slot == OwnerSlot.total { entry.total.merge(row.bucket) }
            if row.slot == slot { entry.mine = (entry.mine ?? 0).saturatingAdd(row.bucket.sum) }
            intervals[row.t] = entry
        }
        return intervals.sorted { $0.key < $1.key }.map { t, entry in
            guard let total = entry.total, let mine = entry.mine else { return (t, entry.width, nil) }
            return (t, entry.width, QueryEngine.level(mine, total: total, measure: measure))
        }
    }

    /// Runs of contiguous buckets above `threshold` lasting at least `minimum` milliseconds.
    static func runs(_ levels: [(t: Int64, width: Int64, level: Double?)], above threshold: Double,
                     minimum: Int64) -> [(start: Int64, end: Int64, peak: Double)] {
        var out: [(Int64, Int64, Double)] = []
        var current: (start: Int64, end: Int64, peak: Double)?
        func close() {
            if let c = current, c.end - c.start >= minimum { out.append((c.start, c.end, c.peak)) }
            current = nil
        }
        for bucket in levels {
            guard let level = bucket.level, level > threshold else { close(); continue }
            if let c = current, c.end == bucket.t {
                current = (c.start, bucket.t + bucket.width, max(c.peak, level))
            } else {
                close()
                current = (bucket.t, bucket.t + bucket.width, level)
            }
        }
        close()
        return out
    }
}
