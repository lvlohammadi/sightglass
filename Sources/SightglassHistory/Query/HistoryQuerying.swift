import Foundation
import SightglassEngine

/// One point of a series. Values are in display units: cores busy for CPU time, watts for
/// energy, bytes per second for counted bytes, bytes for memory, degrees for temperatures,
/// a fraction for parts per million.
public struct SeriesPoint: Sendable, Equatable {
    /// Start of the bucket.
    public var start: Date
    /// Width of the bucket in seconds. Points older than a tier's retention are wider:
    /// history thins with age and a point never claims more detail than was kept.
    public var width: TimeInterval
    /// Exact average: the sum divided by the covered time (counters) or by the sample count (gauges).
    public var average: Double
    /// Lowest single sample in the bucket.
    public var minimum: Double
    /// Highest single sample in the bucket.
    public var maximum: Double
    /// When the highest sample was taken.
    public var maximumAt: Date
    /// Number of samples summed into the point.
    public var sampleCount: Int
    /// Monotonic time the samples cover, in seconds. Less than `width` means part of the
    /// bucket was not recorded.
    public var coveredSeconds: Double
    /// True when at least one sample was an estimate.
    public var estimated: Bool

    /// End of the bucket.
    public var end: Date { start.addingTimeInterval(width) }
}

/// A series over a range. Draw a line between consecutive points unless a gap lies between
/// them; a missing bucket with no gap is sampling jitter, not missing data.
public struct SeriesResult: Sendable, Equatable {
    /// The series.
    public var descriptor: SeriesDescriptor
    /// The range asked for.
    public var range: DateInterval
    /// Points in time order.
    public var points: [SeriesPoint]
    /// Stretches with no recording that overlap the range.
    public var gaps: [Gap]
}

/// One step of a stacked owner graph. `values` follows `StackedOwners.owners`.
public struct StackedPoint: Sendable, Equatable {
    /// Start of the step.
    public var start: Date
    /// Width of the step in seconds.
    public var width: TimeInterval
    /// Each top owner's average over the step, in display units.
    public var values: [Double]
    /// Everyone else: the measured total minus the top owners, exactly.
    public var other: Double
    /// The measured total of all owners.
    public var total: Double
    /// Monotonic time covered by samples in this step, in seconds.
    public var coveredSeconds: Double
    /// True when a sample was an estimate or some owner's value could not be read.
    public var estimated: Bool
}

/// Owners stacked over a range: the top owners of the whole range as layers plus "other".
public struct StackedOwners: Sendable, Equatable {
    /// What is measured.
    public var measure: OwnerMeasure
    /// The range asked for.
    public var range: DateInterval
    /// The layers, busiest over the whole range first.
    public var owners: [Owner]
    /// Steps in time order.
    public var points: [StackedPoint]
    /// Stretches with no recording that overlap the range.
    public var gaps: [Gap]
}

/// One owner's value at one moment.
public struct RankedOwner: Sendable, Equatable {
    /// The owner.
    public var owner: Owner
    /// Average over the bucket that holds the moment, in display units.
    public var value: Double
    /// Share of the measured total, 0...1.
    public var share: Double
}

/// Who was using a resource at one moment.
public struct OwnerRanking: Sendable, Equatable {
    /// What is measured.
    public var measure: OwnerMeasure
    /// The moment asked for.
    public var time: Date
    /// The stored bucket that holds the moment.
    public var bucket: DateInterval
    /// Owners kept by name, busiest first.
    public var owners: [RankedOwner]
    /// Everyone else, in display units.
    public var other: Double
    /// The measured total, in display units.
    public var total: Double
    /// True when a sample was an estimate or some owner could not be read.
    public var estimated: Bool
}

/// Totals of a series over a selected stretch.
public struct SeriesTotals: Sendable, Equatable {
    /// The series.
    public var descriptor: SeriesDescriptor
    /// The range asked for.
    public var range: DateInterval
    /// What was actually summed: from the start of the first stored bucket that starts in
    /// the range to the end of the last one. Nil when nothing was recorded.
    public var summed: DateInterval?
    /// Exact integer sum in the series' unit (core-nanoseconds, nanojoules, bytes).
    public var sum: Int64
    /// Monotonic time the samples cover, in seconds.
    public var coveredSeconds: Double
    /// Number of samples.
    public var sampleCount: Int
    /// Average in display units; nil when nothing was recorded.
    public var average: Double?
    /// Lowest single sample, in display units.
    public var minimum: Double?
    /// Highest single sample, in display units.
    public var peak: Double?
    /// When the highest sample was taken.
    public var peakAt: Date?
    /// True when a sample was an estimate.
    public var estimated: Bool

    /// CPU time in core-seconds, for CPU series.
    public var coreSeconds: Double? {
        descriptor.unit == .coreNanoseconds ? Double(sum) / 1e9 : nil
    }

    /// Energy in watt-hours, for energy series.
    public var wattHours: Double? {
        descriptor.unit == .nanojoules ? Double(sum) / 3.6e12 : nil
    }

    /// Bytes moved, for byte counters.
    public var bytes: Int64? {
        descriptor.unit == .bytes && descriptor.kind == .counter ? sum : nil
    }
}

/// One owner's totals over a selected stretch.
public struct OwnerStretch: Sendable, Equatable {
    /// The owner; nil for "other".
    public var owner: Owner?
    /// Exact integer sum in the measure's unit.
    public var sum: Int64
    /// Share of the measured total, 0...1.
    public var share: Double
    /// Average over the stretch in display units.
    public var average: Double
    /// Highest single sample in display units. For "other" this is a lower bound once the
    /// stretch reaches data older than the finest tier.
    public var peak: Double
    /// When the highest sample was taken.
    public var peakAt: Date
}

/// Who used a resource during a selected stretch.
public struct OwnerTotals: Sendable, Equatable {
    /// What is measured.
    public var measure: OwnerMeasure
    /// The range asked for.
    public var range: DateInterval
    /// What was actually summed; nil when nothing was recorded.
    public var summed: DateInterval?
    /// Exact sum over all owners in the measure's unit.
    public var total: Int64
    /// Average of the total over the stretch, in display units.
    public var average: Double
    /// Highest single sample of the total, in display units, and when.
    public var peak: Double
    /// When the total peaked.
    public var peakAt: Date?
    /// Monotonic time covered by samples, in seconds.
    public var coveredSeconds: Double
    /// Owners kept by name, busiest first.
    public var owners: [OwnerStretch]
    /// Everyone else: `total` minus the listed owners, exactly.
    public var other: OwnerStretch?

    /// CPU time in core-seconds, for the CPU measure.
    public var coreSeconds: Double? { measure.unit == .coreNanoseconds ? Double(total) / 1e9 : nil }
    /// Energy in watt-hours, for the energy measure.
    public var wattHours: Double? { measure.unit == .nanojoules ? Double(total) / 3.6e12 : nil }
}

/// Reads history. The SQLite store's reader and the in-memory store both answer it, so a
/// view can be given either.
public protocol HistoryQuerying: Sendable {
    /// A series over a range at a step (seconds). The step is rounded up to a whole number of
    /// the finest tier's width; older data comes back at its stored width when that is coarser.
    func series(_ descriptor: SeriesDescriptor, in range: DateInterval, step: TimeInterval) async throws -> SeriesResult

    /// The top `top` owners of the whole range as layers, plus "other", per step.
    func stackedOwners(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                       top: Int) async throws -> StackedOwners

    /// Owners at one moment, from the finest stored bucket that holds it. Nil when nothing
    /// was recorded then.
    func ranking(_ measure: OwnerMeasure, at time: Date, limit: Int) async throws -> OwnerRanking?

    /// Exact totals of a series over a stretch.
    func totals(_ descriptor: SeriesDescriptor, in range: DateInterval) async throws -> SeriesTotals

    /// Exact per-owner totals over a stretch, the top `limit` by name and the rest as "other".
    func ownerTotals(_ measure: OwnerMeasure, in range: DateInterval, limit: Int) async throws -> OwnerTotals

    /// Markers in a range, oldest first. An empty `kinds` means every kind.
    func markers(in range: DateInterval, kinds: Set<MarkerKind>) async throws -> [Marker]

    /// Gaps that overlap a range, oldest first.
    func gaps(in range: DateInterval) async throws -> [Gap]

    /// A subject's usual range by local hour of day over the window before `asOf`.
    func baseline(_ subject: BaselineSubject, window: BaselineWindow, asOf: Date, timeZone: TimeZone) async throws -> Baseline

    /// The latest stretch in `range` where the subject stayed above `threshold` (display units)
    /// for at least `minutes`, and whether it is the first such stretch in stored history.
    func sustained(_ subject: BaselineSubject, above threshold: Double, minutes: Double,
                   in range: DateInterval) async throws -> SustainedRun?

    /// What a set of owners or a worktree cost over a span, from stored integer sums.
    func receipt(_ subject: ReceiptSubject, in range: DateInterval) async throws -> Receipt

    /// Every series bucket and the owner rankings for a range, in time order. Use
    /// `ReplayCursor` to page through long ranges.
    func replayFrames(series: [SeriesDescriptor], measures: [OwnerMeasure], in range: DateInterval,
                      step: TimeInterval, top: Int) async throws -> [ReplayFrame]

    /// True when any vitals bucket was recorded in the range (a cheap check before a query).
    func hasHistory(in range: DateInterval) async throws -> Bool

    /// Worktrees stacked over a range, like `stackedOwners`.
    func stackedWorktrees(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                          top: Int) async throws -> StackedWorktrees

    /// Who used a measure per step at any range, with the band of the total and the gaps.
    func ownerTimeline(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) async throws -> OwnerTimeline

    /// Owners whose name or key contains `text` (case-insensitive).
    func findOwners(matching text: String) async throws -> [Owner]

    /// Which single processes used CPU time or memory over a stretch (DESIGN 16.6).
    func processTotals(_ measure: OwnerMeasure, in range: DateInterval, limit: Int) async throws -> ProcessTotals

    /// The busiest single processes stacked over a range.
    func stackedProcesses(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                          top: Int) async throws -> StackedProcesses
}

extension HistoryQuerying {
    /// The same range one period earlier (an hour, a day), with point times moved forward
    /// by that period so it can be drawn over the current range as a comparison line.
    public func previousPeriod(_ descriptor: SeriesDescriptor, in range: DateInterval, step: TimeInterval,
                               period: TimeInterval) async throws -> SeriesResult {
        let earlier = DateInterval(start: range.start.addingTimeInterval(-period), duration: range.duration)
        var result = try await series(descriptor, in: earlier, step: step)
        result.range = range
        result.points = result.points.map { point in
            var moved = point
            moved.start = point.start.addingTimeInterval(period)
            moved.maximumAt = point.maximumAt.addingTimeInterval(period)
            return moved
        }
        result.gaps = result.gaps.map {
            Gap(start: $0.start.addingTimeInterval(period), end: $0.end.addingTimeInterval(period), reason: $0.reason)
        }
        return result
    }

    /// A band for each step of a range, from the baseline as of the end of the range.
    public func baselineBand(_ subject: BaselineSubject, window: BaselineWindow, in range: DateInterval, step: TimeInterval,
                             timeZone: TimeZone = .current) async throws -> [BaselineBandPoint] {
        let base = try await baseline(subject, window: window, asOf: range.end, timeZone: timeZone)
        let width = max(1, step)
        var points: [BaselineBandPoint] = []
        var t = range.start
        while t < range.end {
            points.append(BaselineBandPoint(start: t, width: width, status: base.status(at: t)))
            t = t.addingTimeInterval(width)
        }
        return points
    }

    /// A receipt with the same figures for the previous comparable span: by default the span of
    /// the same length just before; pass the span of the previous similar run to compare with it.
    public func receiptComparison(_ subject: ReceiptSubject, in range: DateInterval,
                                  comparedWith previous: DateInterval? = nil) async throws -> ReceiptComparison {
        let earlier = previous ?? DateInterval(start: range.start.addingTimeInterval(-range.duration), duration: range.duration)
        return ReceiptComparison(current: try await receipt(subject, in: range), previous: try await receipt(subject, in: earlier))
    }

    /// Totals of the same stretch one period earlier.
    public func previousPeriodTotals(_ descriptor: SeriesDescriptor, in range: DateInterval,
                                     period: TimeInterval) async throws -> SeriesTotals {
        try await totals(descriptor, in: DateInterval(start: range.start.addingTimeInterval(-period),
                                                      duration: range.duration))
    }
}

/// Writes history. The recorder writes through it, so it can feed either store.
public protocol HistoryWriting: Sendable {
    /// Adds one vitals sample.
    func record(_ sample: VitalsSample) async
    /// Adds one usage sample with every owner seen in the window.
    func record(_ sample: UsageSample) async
    /// Records a stretch with no samples.
    func recordGap(_ gap: Gap) async
    /// Adds a marker.
    func addMarker(_ marker: Marker) async
    /// Writes everything held in memory.
    func flush() async
    /// End time of the newest stored sample, if any.
    func newestSampleTime() async -> Date?
}
