import Foundation
import SightglassEngine

/// One value of one series in a vitals sample.
public struct SeriesValue: Sendable, Equatable {
    /// Which series, with its kind and unit.
    public var descriptor: SeriesDescriptor
    /// For a counter, the amount used during the sample window; for a gauge, the level.
    /// Always in the descriptor's integer unit.
    public var value: Int64
    /// True when the source marked the reading as an estimate.
    public var estimated: Bool

    /// Creates a value.
    public init(_ descriptor: SeriesDescriptor, _ value: Int64, estimated: Bool = false) {
        self.descriptor = descriptor; self.value = value; self.estimated = estimated
    }
}

/// Every vitals value taken at one tick.
///
/// `time` is wall-clock time at the end of the window and places the sample on the axis.
/// `durationNanoseconds` is the window's length on a monotonic clock, so a wall-clock change
/// never stretches or shrinks a counter's rate. A series with no trustworthy value is left
/// out, never sent as zero.
public struct VitalsSample: Sendable, Equatable {
    /// Wall-clock end of the sample window.
    public var time: Date
    /// Length of the window on a monotonic clock. Must be positive.
    public var durationNanoseconds: Int64
    /// The values that were available.
    public var values: [SeriesValue]

    /// Creates a sample.
    public init(time: Date, durationNanoseconds: Int64, values: [SeriesValue]) {
        self.time = time; self.durationNanoseconds = durationNanoseconds; self.values = values
    }
}

/// One owner's value for one measure.
public struct OwnerValue: Sendable, Equatable {
    /// Amount used during the window (counters) or level (memory), in the measure's unit.
    public var value: Int64
    /// True when the source marked the reading as an estimate.
    public var estimated: Bool

    /// Creates a value.
    public init(_ value: Int64, estimated: Bool = false) {
        self.value = value; self.estimated = estimated
    }
}

/// One owner in a usage sample, with the measures that could be read for it.
public struct OwnerReading: Sendable, Equatable {
    /// The owner. Its `id` (kind and key) is the identity kept across launches; the name may change.
    public var owner: Owner
    /// Measures that were available. A missing measure is unknown, not zero.
    public var values: [OwnerMeasure: OwnerValue]

    /// Creates a reading.
    public init(owner: Owner, values: [OwnerMeasure: OwnerValue]) {
        self.owner = owner; self.values = values
    }
}

/// One worktree slice in a usage sample: the same processes as the owners, grouped by the
/// git worktree they run in. `path == nil` is the remainder, "not in a worktree".
public struct WorktreeReading: Sendable, Equatable {
    /// The worktree's path; nil for processes not in any worktree. This is its identity.
    public var path: String?
    /// The repository name, for display.
    public var repository: String?
    /// The branch checked out, for display.
    public var branch: String?
    /// Measures that were available (the engine gives CPU time, energy and memory).
    public var values: [OwnerMeasure: OwnerValue]

    /// Creates a reading.
    public init(path: String?, repository: String? = nil, branch: String? = nil, values: [OwnerMeasure: OwnerValue]) {
        self.path = path; self.repository = repository; self.branch = branch; self.values = values
    }

    /// "repo / branch", or "Not in a worktree".
    public var title: String {
        guard let repository else { return path == nil ? "Not in a worktree" : (path ?? "") }
        guard let branch, !branch.isEmpty else { return repository }
        return "\(repository) / \(branch)"
    }
}

/// One process in a usage sample, from the engine's list of the busiest processes.
public struct ProcessReading: Sendable, Equatable {
    /// Process id. With the name it identifies the process in history.
    public var pid: Int32
    /// The process name.
    public var name: String
    /// The owner the process is charged to.
    public var owner: OwnerID?
    /// CPU time and memory (the measures kept for single processes).
    public var values: [OwnerMeasure: OwnerValue]

    /// Creates a reading.
    public init(pid: Int32, name: String, owner: OwnerID?, values: [OwnerMeasure: OwnerValue]) {
        self.pid = pid; self.name = name; self.owner = owner; self.values = values
    }
}

/// Every owner's use over one process-sweep window.
///
/// Pass every owner, not only the busiest: the store keeps the top owners per interval and
/// sums the rest into "other", so that the owners plus "other" always equal the total.
public struct UsageSample: Sendable, Equatable {
    /// Wall-clock end of the window.
    public var time: Date
    /// Length of the window on a monotonic clock. Must be positive.
    public var durationNanoseconds: Int64
    /// All owners seen in the window.
    public var owners: [OwnerReading]
    /// The same window sliced by worktree, kept as its own series (PRD 7.3).
    public var worktrees: [WorktreeReading]
    /// The busiest single processes (the store keeps the top N per interval by CPU and by memory).
    public var processes: [ProcessReading]

    /// Creates a sample.
    public init(time: Date, durationNanoseconds: Int64, owners: [OwnerReading], worktrees: [WorktreeReading] = [],
                processes: [ProcessReading] = []) {
        self.time = time; self.durationNanoseconds = durationNanoseconds; self.owners = owners; self.worktrees = worktrees
        self.processes = processes
    }
}

/// Why nothing was recorded for a stretch of time.
public enum GapReason: Int, Sendable, Codable, CaseIterable {
    /// The Mac was asleep.
    case sleep = 0
    /// The user paused recording.
    case paused = 1
    /// Sightglass was not running.
    case notRunning = 2
    /// Sampling stalled for longer than expected without a sleep.
    case stalled = 3
    /// The wall clock jumped forward; no time passed for these instants.
    case clockChange = 4
}

/// A stretch of wall-clock time with no samples. Graphs leave it empty and never join across it.
public struct Gap: Sendable, Equatable, Hashable {
    /// First instant without samples.
    public var start: Date
    /// First instant with samples again.
    public var end: Date
    /// Why nothing was recorded.
    public var reason: GapReason

    /// Creates a gap.
    public init(start: Date, end: Date, reason: GapReason) {
        self.start = start; self.end = end; self.reason = reason
    }
}

/// A kind of moment worth a look on the time axis.
public enum MarkerKind: Int, Sendable, Codable, CaseIterable {
    /// A sudden rise in a series.
    case spike = 0
    /// An app started.
    case launch = 1
    /// The thermal pressure state changed.
    case thermalChange = 2
    /// A finding from the insights engine.
    case finding = 3
    /// The wall clock was changed; `value` is the jump in seconds (negative when set back).
    case clockChange = 4
    /// A user's alert rule fired; `value` is the level it fired at, `detail` names the rule.
    case alert = 5
    /// The internet stopped answering; `value` is the drop's length in seconds once it ended.
    case drop = 6
}

/// A moment on the time axis.
public struct Marker: Sendable, Equatable, Hashable {
    /// When it happened.
    public var time: Date
    /// What kind of moment it is.
    public var kind: MarkerKind
    /// The series it concerns, if any.
    public var series: SeriesKey?
    /// The owner it concerns, if any.
    public var owner: Owner?
    /// A number that goes with it, such as the peak value or the clock jump in seconds.
    public var value: Double?
    /// A short description for hover and VoiceOver.
    public var detail: String

    /// Creates a marker.
    public init(time: Date, kind: MarkerKind, series: SeriesKey? = nil, owner: Owner? = nil,
                value: Double? = nil, detail: String = "") {
        self.time = time; self.kind = kind; self.series = series; self.owner = owner
        self.value = value; self.detail = detail
    }
}

extension UsageSample {
    /// The longest window that is split; see `split(atBucketsOf:)`.
    public static let longestSplitMilliseconds: Int64 = 60_000

    /// This sample cut at bucket boundaries, so each part's window lies inside one bucket.
    ///
    /// A sample records what happened in `(time − duration, time]`, and the store counts all of it in
    /// the bucket that holds `time`. The engine sweeps processes every 2 to 10 s while the finest owner
    /// buckets are 5 s wide, so a range that starts between sweeps was charged for usage from before
    /// its start: a process busy on one core read 54 core-seconds in a 40-second range. Counters are
    /// shared by the overlap of the window with each bucket, rounded down, with the last part taking
    /// the remainder so sums are exact; gauges (memory) are a level at `time` and stay whole in the
    /// last part. A window longer than a minute only arises across a stall or sleep, which the
    /// recorder marks as a gap, so it is left whole rather than spread into the gap.
    public func split(atBucketsOf widthMilliseconds: Int64) -> [UsageSample] {
        let end = TimeMath.milliseconds(time)
        let window = max(1, (durationNanoseconds + 999_999) / 1_000_000)
        let first = TimeMath.alignDown(end - window + 1, widthMilliseconds), last = TimeMath.alignDown(end, widthMilliseconds)
        guard widthMilliseconds > 0, first < last, window <= Self.longestSplitMilliseconds else { return [self] }
        var overlaps: [(bucket: Int64, overlap: Int64)] = []
        var bucket = first
        while bucket <= last {
            let overlap = min(bucket + widthMilliseconds, end) - max(bucket, end - window)
            if overlap > 0 { overlaps.append((bucket, overlap)) }
            bucket += widthMilliseconds
        }
        func share(_ value: Int64, _ overlap: Int64) -> Int64 {
            Int64((Double(value) * Double(overlap) / Double(window)).rounded(.down))
        }
        func part(_ values: [OwnerMeasure: OwnerValue], _ index: Int) -> [OwnerMeasure: OwnerValue] {
            let isLast = index == overlaps.count - 1
            var out: [OwnerMeasure: OwnerValue] = [:]
            for (measure, v) in values {
                if measure.kind == .gauge {
                    if isLast { out[measure] = v }
                } else if isLast {
                    let given = overlaps.dropLast().reduce(Int64(0)) { $0 + share(v.value, $1.overlap) }
                    out[measure] = OwnerValue(v.value - given, estimated: v.estimated)
                } else {
                    out[measure] = OwnerValue(share(v.value, overlaps[index].overlap), estimated: v.estimated)
                }
            }
            return out
        }
        var given: Int64 = 0
        return overlaps.indices.map { index in
            let isLast = index == overlaps.count - 1
            let duration = isLast ? durationNanoseconds - given
                : Int64(Double(durationNanoseconds) * Double(overlaps[index].overlap) / Double(window))
            given += isLast ? 0 : duration
            var piece = self
            // A window that ends exactly on a boundary holds nothing of the bucket that starts
            // there, so its last part stays in the bucket before, like every other part.
            piece.time = isLast && overlaps[index].bucket == last ? time
                : TimeMath.date(min(end, overlaps[index].bucket + widthMilliseconds - 1))
            piece.durationNanoseconds = max(1, duration)
            piece.owners = owners.map { var r = $0; r.values = part($0.values, index); return r }
            piece.worktrees = worktrees.map { var r = $0; r.values = part($0.values, index); return r }
            piece.processes = processes.map { var r = $0; r.values = part($0.values, index); return r }
            return piece
        }
    }
}
