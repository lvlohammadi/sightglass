import Foundation
import SightglassEngine

/// Where stored rows come from. The SQLite reader and the in-memory store each provide one;
/// `QueryFront` answers every query from it, so both give the same answers.
protocol RowSource {
    var vitalsTiers: TierLadder { get }
    var ownerTiers: TierLadder { get }
    /// Rows of every tier that overlap `[from, to)` (`overlapping`) or start in it.
    func seriesRows(_ descriptor: SeriesDescriptor, from: Int64, to: Int64, overlapping: Bool) throws -> [SeriesRow]
    func usageRows(_ measure: OwnerMeasure, from: Int64, to: Int64, overlapping: Bool) throws -> [UsageRow]
    /// Rows of every tier whose bucket holds `t`.
    func usageRows(_ measure: OwnerMeasure, containing t: Int64) throws -> [UsageRow]
    func owner(_ slot: Int64) throws -> Owner?
    func gaps(from: Int64, to: Int64) throws -> [Gap]
    func markers(from: Int64, to: Int64, kinds: Set<MarkerKind>) throws -> [Marker]
}

enum QueryFront {
    static func bounds(_ range: DateInterval) -> (Int64, Int64) {
        (TimeMath.milliseconds(range.start), TimeMath.milliseconds(range.end))
    }

    static func series(_ source: some RowSource, _ descriptor: SeriesDescriptor, in range: DateInterval,
                       step: TimeInterval) throws -> SeriesResult {
        let (a, b) = bounds(range)
        let rows = try source.seriesRows(descriptor, from: a, to: b, overlapping: true)
        let points = QueryEngine.points(rows, descriptor: descriptor,
                                        step: QueryEngine.step(step, base: source.vitalsTiers.baseWidthMilliseconds))
        return SeriesResult(descriptor: descriptor, range: range, points: points, gaps: try source.gaps(from: a, to: b))
    }

    static func stacked(_ source: some RowSource, _ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                        top: Int) throws -> StackedOwners {
        let (a, b) = bounds(range)
        let rows = try source.usageRows(measure, from: a, to: b, overlapping: true)
        let result = QueryEngine.stacked(rows, measure: measure,
                                         step: QueryEngine.step(step, base: source.ownerTiers.baseWidthMilliseconds), top: top)
        var owners: [Owner] = []
        var keep: [Int] = []
        for (index, slot) in result.slots.enumerated() {
            if let owner = try source.owner(slot) { owners.append(owner); keep.append(index) }
        }
        var points = result.points
        if keep.count != result.slots.count {
            // An owner without a name row cannot be shown; its share moves to "other".
            points = points.map { point in
                var p = point
                p.values = keep.map { point.values[$0] }
                p.other = point.total - p.values.reduce(0, +)
                return p
            }
        }
        return StackedOwners(measure: measure, range: range, owners: owners, points: points, gaps: try source.gaps(from: a, to: b))
    }

    static func ranking(_ source: some RowSource, _ measure: OwnerMeasure, at time: Date, limit: Int) throws -> OwnerRanking? {
        let t = TimeMath.milliseconds(time)
        guard let ranked = QueryEngine.ranking(try source.usageRows(measure, containing: t), at: t) else { return nil }
        let total = ranked.total
        var owners: [RankedOwner] = []
        var named: Int64 = 0
        for entry in ranked.owners.prefix(max(0, limit)) {
            guard let owner = try source.owner(entry.slot) else { continue }
            named = named.saturatingAdd(entry.sum)
            owners.append(RankedOwner(owner: owner, value: QueryEngine.level(entry.sum, total: total, measure: measure),
                                      share: total.sum != 0 ? Double(entry.sum) / Double(total.sum) : 0))
        }
        return OwnerRanking(measure: measure, time: time,
                            bucket: DateInterval(start: TimeMath.date(ranked.start), duration: TimeInterval(ranked.width) / 1_000),
                            owners: owners, other: QueryEngine.level(total.sum - named, total: total, measure: measure),
                            total: QueryEngine.level(total.sum, total: total, measure: measure),
                            estimated: total.estimatedCount > 0)
    }

    static func totals(_ source: some RowSource, _ descriptor: SeriesDescriptor, in range: DateInterval) throws -> SeriesTotals {
        let (a, b) = bounds(range)
        return QueryEngine.totals(try source.seriesRows(descriptor, from: a, to: b, overlapping: false),
                                  descriptor: descriptor, range: range)
    }

    static func ownerTotals(_ source: some RowSource, _ measure: OwnerMeasure, in range: DateInterval,
                            limit: Int) throws -> OwnerTotals {
        let (a, b) = bounds(range)
        let rows = try source.usageRows(measure, from: a, to: b, overlapping: false)
        var names: [Int64: Owner] = [:]
        for slot in Set(rows.map(\.slot)) where slot > 0 {
            names[slot] = try source.owner(slot)
        }
        return QueryEngine.ownerTotals(rows, measure: measure, range: range, limit: limit, owner: { names[$0] })
    }
}
