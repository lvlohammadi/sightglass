import Foundation
import SightglassEngine

/// One step of who used a resource, with the step's range.
public struct OwnerTimelinePoint: Sendable, Equatable {
    /// Start of the step.
    public var start: Date
    /// Width in seconds (wider where history is coarser).
    public var width: TimeInterval
    /// Each top owner's average over the step, in display units; follows `OwnerTimeline.owners`.
    public var values: [Double]
    /// Everyone else: the measured total minus the top owners, exactly.
    public var other: Double
    /// Average of the measured total over the step.
    public var total: Double
    /// The lowest stored bucket average inside the step (the bottom of the band); nil when the
    /// store keeps no finer buckets for it.
    public var lowest: Double?
    /// The highest single sample of the total inside the step (the top of the band).
    public var highest: Double?
    /// When the highest sample was taken.
    public var highestAt: Date?
    /// Monotonic time covered by samples, in seconds; less than `width` means part was not recorded.
    public var coveredSeconds: Double
    /// True when a sample was an estimate or some owner could not be read.
    public var estimated: Bool
}

/// Who used CPU, memory, energy or the network per step at any range (an hour, 6 h, 24 h, 7 d,
/// 90 d): the top owners of the whole range plus "other", the minimum-to-maximum band of the
/// total per step, and the gaps (draw nothing there, and never join across one).
public struct OwnerTimeline: Sendable, Equatable {
    /// The measure.
    public var measure: OwnerMeasure
    /// The range asked for.
    public var range: DateInterval
    /// The layers, busiest over the range first.
    public var owners: [Owner]
    /// Steps in time order; a step with nothing recorded is absent.
    public var points: [OwnerTimelinePoint]
    /// Stretches with no recording.
    public var gaps: [Gap]
    /// Why there is nothing, when the measure is not recorded per owner (per-app network on this macOS).
    public var unavailableReason: String?
}

extension HistoryQuerying {
    /// Who used `measure` per step over `range` (any length), top `top` owners plus "other",
    /// with each step's band and the gaps. This default draws on `stackedOwners` and has no band;
    /// the stores in this module answer with the band.
    public func ownerTimeline(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                              top: Int) async throws -> OwnerTimeline {
        let stacked = try await stackedOwners(measure, in: range, step: step, top: top)
        return OwnerTimeline(measure: measure, range: range, owners: stacked.owners, points: stacked.points.map {
            OwnerTimelinePoint(start: $0.start, width: $0.width, values: $0.values, other: $0.other, total: $0.total,
                               lowest: nil, highest: nil, highestAt: nil, coveredSeconds: $0.coveredSeconds, estimated: $0.estimated)
        }, gaps: stacked.gaps, unavailableReason: OwnerTimeline.reason(measure, empty: stacked.points.isEmpty))
    }
}

extension OwnerTimeline {
    static func reason(_ measure: OwnerMeasure, empty: Bool) -> String? {
        guard empty else { return nil }
        switch measure {
        case .networkIn, .networkOut: return "Per-app network use is not recorded on this macOS without elevated access"
        default: return nil
        }
    }
}

extension QueryFront {
    static func ownerTimeline(_ source: some RowSource, _ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                              top: Int) throws -> OwnerTimeline {
        let (a, b) = bounds(range)
        let rows = try source.usageRows(.owners(measure), from: a, to: b, overlapping: true)
        let result = QueryEngine.banded(rows, measure: measure,
                                        step: QueryEngine.step(step, base: source.ownerTiers.baseWidthMilliseconds), top: top)
        var owners: [Owner] = []
        var keep: [Int] = []
        for (index, slot) in result.slots.enumerated() {
            if let owner = try source.owner(slot) { owners.append(owner); keep.append(index) }
        }
        let points = result.points.map { point -> OwnerTimelinePoint in
            guard keep.count != result.slots.count else { return point }
            var p = point
            p.values = keep.map { point.values[$0] }
            p.other = point.total - p.values.reduce(0, +)
            return p
        }
        return OwnerTimeline(measure: measure, range: range, owners: owners, points: points, gaps: try source.gaps(from: a, to: b),
                             unavailableReason: OwnerTimeline.reason(measure, empty: points.isEmpty))
    }
}
