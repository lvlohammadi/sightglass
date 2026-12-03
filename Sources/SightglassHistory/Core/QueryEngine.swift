import Foundation
import SightglassEngine

/// A stored vitals bucket as read back from either store.
struct SeriesRow: Sendable, Equatable {
    var t: Int64
    var width: Int64
    var bucket: SeriesBucket
}

/// A stored owner bucket as read back from either store.
struct UsageRow: Sendable, Equatable {
    var t: Int64
    var width: Int64
    var slot: Int64
    var bucket: UsageBucket
}

/// Turns stored rows into query answers. Both stores hand it rows; neither does arithmetic
/// of its own, so their answers cannot drift apart.
enum QueryEngine {
    struct Group {
        var start: Int64
        var end: Int64
        var members: [Int]
    }

    /// Groups rows into output steps. Each row goes to the step that holds its start; a row
    /// wider than the step makes its own, wider point. Overlapping groups are joined, so a
    /// point never pretends to more detail than the coarsest row in it.
    static func group(_ items: [(t: Int64, width: Int64)], step: Int64) -> [Group] {
        var byStart: [Int64: Group] = [:]
        for (index, item) in items.enumerated() {
            let width = max(step, item.width)
            let start = TimeMath.alignDown(item.t, width)
            let end = max(start + width, item.t + item.width)
            if var group = byStart[start] {
                group.end = max(group.end, end)
                group.members.append(index)
                byStart[start] = group
            } else {
                byStart[start] = Group(start: start, end: end, members: [index])
            }
        }
        var out: [Group] = []
        for group in byStart.values.sorted(by: { $0.start < $1.start }) {
            if var last = out.last, group.start < last.end {
                last.end = max(last.end, group.end)
                last.members += group.members
                out[out.count - 1] = last
            } else {
                out.append(group)
            }
        }
        return out
    }

    /// The effective step: at least the finest width, and a whole number of it.
    static func step(_ seconds: TimeInterval, base: Int64) -> Int64 {
        let requested = seconds.isFinite ? Int64(clamping: Int64(max(0, min(seconds, 1e12)) * 1_000)) : base
        return TimeMath.roundUp(max(requested, base), toMultipleOf: base)
    }

    static func average(kind: SeriesKind, unit: HistoryUnit, sum: Int64, durationNanoseconds: Int64, count: Int64) -> Double? {
        switch kind {
        case .counter:
            durationNanoseconds > 0 ? Double(sum) / Double(durationNanoseconds) * (1e9 / unit.displayDivisor) : nil
        case .gauge:
            count > 0 ? Double(sum) / Double(count) / unit.displayDivisor : nil
        }
    }

    // MARK: Series

    static func points(_ rows: [SeriesRow], descriptor: SeriesDescriptor, step: Int64) -> [SeriesPoint] {
        let divisor = descriptor.unit.displayDivisor
        return group(rows.map { ($0.t, $0.width) }, step: step).compactMap { group in
            var merged: SeriesBucket?
            for index in group.members { merged.merge(rows[index].bucket) }
            guard let b = merged,
                  let average = average(kind: descriptor.kind, unit: descriptor.unit, sum: b.sum,
                                        durationNanoseconds: b.durationNanoseconds, count: b.count) else { return nil }
            return SeriesPoint(start: TimeMath.date(group.start), width: TimeInterval(group.end - group.start) / 1_000,
                               average: average, minimum: b.minimum / divisor, maximum: b.maximum / divisor,
                               maximumAt: TimeMath.date(b.maximumAtMilliseconds), sampleCount: Int(b.count),
                               coveredSeconds: Double(b.durationNanoseconds) / 1e9, estimated: b.estimatedCount > 0)
        }
    }

    static func totals(_ rows: [SeriesRow], descriptor: SeriesDescriptor, range: DateInterval) -> SeriesTotals {
        var merged: SeriesBucket?
        var first = Int64.max, last = Int64.min
        for row in rows {
            merged.merge(row.bucket)
            first = min(first, row.t)
            last = max(last, row.t + row.width)
        }
        guard let b = merged else {
            return SeriesTotals(descriptor: descriptor, range: range, summed: nil, sum: 0, coveredSeconds: 0,
                                sampleCount: 0, average: nil, minimum: nil, peak: nil, peakAt: nil, estimated: false)
        }
        let divisor = descriptor.unit.displayDivisor
        return SeriesTotals(
            descriptor: descriptor, range: range,
            summed: DateInterval(start: TimeMath.date(first), end: TimeMath.date(last)),
            sum: b.sum, coveredSeconds: Double(b.durationNanoseconds) / 1e9, sampleCount: Int(b.count),
            average: average(kind: descriptor.kind, unit: descriptor.unit, sum: b.sum,
                             durationNanoseconds: b.durationNanoseconds, count: b.count),
            minimum: b.minimum / divisor, peak: b.maximum / divisor,
            peakAt: TimeMath.date(b.maximumAtMilliseconds), estimated: b.estimatedCount > 0)
    }

    // MARK: Owners

    /// An owner's level against the interval's total: per second of covered time for
    /// counters, per sample for gauges (an owner absent from a sample counts as zero there).
    static func level(_ sum: Int64, total: UsageBucket, measure: OwnerMeasure) -> Double {
        average(kind: measure.kind, unit: measure.unit, sum: sum, durationNanoseconds: total.durationNanoseconds,
                count: total.count) ?? 0
    }

    static func topSlots(_ rows: [UsageRow], top: Int) -> [Int64] {
        var sums: [Int64: Int64] = [:]
        for row in rows where row.slot > 0 { sums[row.slot, default: 0] = sums[row.slot, default: 0].saturatingAdd(row.bucket.sum) }
        return sums.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(max(0, top)).map(\.key)
    }

    static func stacked(_ rows: [UsageRow], measure: OwnerMeasure, step: Int64, top: Int)
        -> (slots: [Int64], points: [StackedPoint])
    {
        let slots = topSlots(rows, top: top)
        let position = Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($1, $0) })
        let points: [StackedPoint] = group(rows.map { ($0.t, $0.width) }, step: step).compactMap { group in
            var total: UsageBucket?
            var sums = [Int64](repeating: 0, count: slots.count)
            for index in group.members {
                let row = rows[index]
                if row.slot == OwnerSlot.total {
                    total.merge(row.bucket)
                } else if let p = position[row.slot] {
                    sums[p] = sums[p].saturatingAdd(row.bucket.sum)
                }
            }
            guard let total else { return nil }
            let named = sums.reduce(Int64(0)) { $0.saturatingAdd($1) }
            return StackedPoint(start: TimeMath.date(group.start), width: TimeInterval(group.end - group.start) / 1_000,
                                values: sums.map { level($0, total: total, measure: measure) },
                                other: level(total.sum - named, total: total, measure: measure),
                                total: level(total.sum, total: total, measure: measure),
                                coveredSeconds: Double(total.durationNanoseconds) / 1e9,
                                estimated: total.estimatedCount > 0)
        }
        return (slots, points)
    }

    struct Ranked {
        var start: Int64
        var width: Int64
        var owners: [(slot: Int64, sum: Int64)]
        var total: UsageBucket
    }

    /// The finest stored interval holding `t`, with its owners busiest first.
    static func ranking(_ rows: [UsageRow], at t: Int64) -> Ranked? {
        let holding = rows.filter { $0.t <= t && t < $0.t + $0.width }
        guard let width = holding.map(\.width).min() else { return nil }
        let chosen = holding.filter { $0.width == width }
        guard let start = chosen.first?.t,
              let total = chosen.first(where: { $0.slot == OwnerSlot.total })?.bucket else { return nil }
        let owners = chosen.filter { $0.t == start && $0.slot > 0 }
            .map { (slot: $0.slot, sum: $0.bucket.sum) }
            .sorted { $0.sum != $1.sum ? $0.sum > $1.sum : $0.slot < $1.slot }
        return Ranked(start: start, width: width, owners: owners, total: total)
    }

    struct Stretch {
        var first: Int64
        var last: Int64
        var total: UsageBucket
        var owners: [(slot: Int64, bucket: UsageBucket)]
    }

    /// Per-owner sums over every row, owners busiest first.
    static func stretch(_ rows: [UsageRow]) -> Stretch? {
        var total: UsageBucket?
        var perSlot: UsageSlots = [:]
        var first = Int64.max, last = Int64.min
        for row in rows {
            first = min(first, row.t)
            last = max(last, row.t + row.width)
            if row.slot == OwnerSlot.total { total.merge(row.bucket) } else if row.slot > 0 { perSlot[row.slot].merge(row.bucket) }
        }
        guard let total else { return nil }
        return Stretch(first: first, last: last, total: total, owners: Rollup.ranked(perSlot))
    }

    static func ownerTotals(_ rows: [UsageRow], measure: OwnerMeasure, range: DateInterval, limit: Int,
                            owner: (Int64) -> Owner?) -> OwnerTotals {
        guard let s = stretch(rows) else {
            return OwnerTotals(measure: measure, range: range, summed: nil, total: 0, average: 0, peak: 0, peakAt: nil,
                               coveredSeconds: 0, owners: [], other: nil)
        }
        let divisor = measure.unit.displayDivisor
        let share: (Int64) -> Double = { s.total.sum != 0 ? Double($0) / Double(s.total.sum) : 0 }
        var listed: [OwnerStretch] = []
        var named: Int64 = 0
        var listedSlots = Set<Int64>()
        for entry in s.owners.prefix(max(0, limit)) {
            guard let who = owner(entry.slot) else { continue }
            named = named.saturatingAdd(entry.bucket.sum)
            listedSlots.insert(entry.slot)
            listed.append(OwnerStretch(owner: who, sum: entry.bucket.sum, share: share(entry.bucket.sum),
                                       average: level(entry.bucket.sum, total: s.total, measure: measure),
                                       peak: entry.bucket.maximum / divisor,
                                       peakAt: TimeMath.date(entry.bucket.maximumAtMilliseconds)))
        }
        // "Other" peak: the stored other rows and the owners not listed; a lower bound.
        var otherPeak: UsageBucket?
        for row in rows where row.slot == OwnerSlot.other { otherPeak.merge(row.bucket) }
        // By slot, not by position: an owner without a name row is skipped above and belongs here.
        for entry in s.owners where !listedSlots.contains(entry.slot) { otherPeak.merge(entry.bucket) }
        let otherSum = s.total.sum - named
        let other: OwnerStretch? = otherSum == 0 && otherPeak == nil ? nil : OwnerStretch(
            owner: nil, sum: otherSum, share: share(otherSum), average: level(otherSum, total: s.total, measure: measure),
            peak: (otherPeak?.maximum ?? 0) / divisor,
            peakAt: TimeMath.date(otherPeak?.maximumAtMilliseconds ?? s.first))
        return OwnerTotals(measure: measure, range: range,
                           summed: DateInterval(start: TimeMath.date(s.first), end: TimeMath.date(s.last)),
                           total: s.total.sum, average: level(s.total.sum, total: s.total, measure: measure),
                           peak: s.total.maximum / divisor, peakAt: TimeMath.date(s.total.maximumAtMilliseconds),
                           coveredSeconds: Double(s.total.durationNanoseconds) / 1e9, owners: listed, other: other)
    }
}

extension QueryEngine {
    /// Stacked owners per step with the step's range of the total: the lowest stored bucket
    /// average inside the step and the highest single sample.
    static func banded(_ rows: [UsageRow], measure: OwnerMeasure, step: Int64, top: Int)
        -> (slots: [Int64], points: [OwnerTimelinePoint])
    {
        let slots = topSlots(rows, top: top)
        let position = Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($1, $0) })
        let divisor = measure.unit.displayDivisor
        let points: [OwnerTimelinePoint] = group(rows.map { ($0.t, $0.width) }, step: step).compactMap { group in
            var total: UsageBucket?
            var lowest = Double.infinity
            var sums = [Int64](repeating: 0, count: slots.count)
            for index in group.members {
                let row = rows[index]
                if row.slot == OwnerSlot.total {
                    total.merge(row.bucket)
                    lowest = min(lowest, level(row.bucket.sum, total: row.bucket, measure: measure))
                } else if let p = position[row.slot] {
                    sums[p] = sums[p].saturatingAdd(row.bucket.sum)
                }
            }
            guard let total else { return nil }
            let named = sums.reduce(Int64(0)) { $0.saturatingAdd($1) }
            return OwnerTimelinePoint(start: TimeMath.date(group.start), width: TimeInterval(group.end - group.start) / 1_000,
                                      values: sums.map { level($0, total: total, measure: measure) },
                                      other: level(total.sum - named, total: total, measure: measure),
                                      total: level(total.sum, total: total, measure: measure),
                                      lowest: lowest.isFinite ? lowest : nil, highest: total.maximum / divisor,
                                      highestAt: TimeMath.date(total.maximumAtMilliseconds),
                                      coveredSeconds: Double(total.durationNanoseconds) / 1e9, estimated: total.estimatedCount > 0)
        }
        return (slots, points)
    }
}
