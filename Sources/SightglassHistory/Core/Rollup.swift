import Foundation
import SightglassEngine

/// Rows of one interval for one measure, by owner slot (see `OwnerSlot`).
typealias UsageSlots = [Int64: UsageBucket]

/// A usage sample whose owners have been given their stored slot numbers.
struct ResolvedUsageSample: Sendable, Equatable {
    var timeMilliseconds: Int64
    var durationNanoseconds: Int64
    /// One entry per owner slot; duplicates are already summed.
    var owners: [(slot: Int64, values: [OwnerMeasure: OwnerValue])]
    /// One entry per worktree slot.
    var worktrees: [(slot: Int64, values: [OwnerMeasure: OwnerValue])] = []
    /// One entry per single-process slot.
    var processes: [(slot: Int64, values: [OwnerMeasure: OwnerValue])] = []

    func slices(_ key: UsageKey) -> [(slot: Int64, values: [OwnerMeasure: OwnerValue])] {
        switch key.slice {
        case .owners: owners
        case .worktrees: worktrees
        case .processes: processes
        }
    }

    static func == (lhs: ResolvedUsageSample, rhs: ResolvedUsageSample) -> Bool {
        func same(_ a: [(slot: Int64, values: [OwnerMeasure: OwnerValue])], _ b: [(slot: Int64, values: [OwnerMeasure: OwnerValue])]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { $0.slot == $1.slot && $0.values == $1.values }
        }
        return lhs.timeMilliseconds == rhs.timeMilliseconds && lhs.durationNanoseconds == rhs.durationNanoseconds
            && same(lhs.owners, rhs.owners) && same(lhs.worktrees, rhs.worktrees) && same(lhs.processes, rhs.processes)
    }
}

/// The arithmetic of history, free of storage, shared by the SQLite store and the
/// in-memory store so both give identical answers.
enum Rollup {
    // MARK: Validation

    /// Drops values that cannot be right: negative counter deltas. Returns nil when the
    /// window itself is invalid.
    static func validated(_ sample: VitalsSample) -> VitalsSample? {
        guard sample.durationNanoseconds > 0 else { return nil }
        var copy = sample
        copy.values = sample.values.filter { $0.descriptor.kind == .gauge || $0.value >= 0 }
        return copy
    }

    /// Sums duplicate owners and drops negative counter deltas. Nil for an invalid window.
    static func resolve(_ sample: UsageSample, slot: (Owner) -> Int64,
                        worktreeSlot: (WorktreeReading) -> Int64 = { _ in 0 },
                        processSlot: (ProcessReading) -> Int64 = { _ in 0 }) -> ResolvedUsageSample? {
        guard sample.durationNanoseconds > 0 else { return nil }
        func combine(_ readings: [(Int64, [OwnerMeasure: OwnerValue])]) -> [(slot: Int64, values: [OwnerMeasure: OwnerValue])] {
            var order: [Int64] = []
            var values: [Int64: [OwnerMeasure: OwnerValue]] = [:]
            for (id, readingValues) in readings {
                if values[id] == nil { order.append(id); values[id] = [:] }
                for (measure, value) in readingValues where measure.kind == .gauge || value.value >= 0 {
                    if let existing = values[id]?[measure] {
                        values[id]?[measure] = OwnerValue(existing.value.saturatingAdd(value.value),
                                                          estimated: existing.estimated || value.estimated)
                    } else {
                        values[id]?[measure] = value
                    }
                }
            }
            return order.map { (slot: $0, values: values[$0] ?? [:]) }
        }
        return ResolvedUsageSample(timeMilliseconds: TimeMath.milliseconds(sample.time),
                                   durationNanoseconds: sample.durationNanoseconds,
                                   owners: combine(sample.owners.map { (slot($0.owner), $0.values) }),
                                   worktrees: combine(sample.worktrees.map { (worktreeSlot($0), $0.values) }),
                                   processes: combine(sample.processes.map { (processSlot($0), $0.values) }))
    }

    // MARK: Vitals

    /// The finest-tier bucket each value of a sample falls into, keyed by series.
    static func buckets(for sample: VitalsSample, width: Int64) -> [(SeriesDescriptor, Int64, SeriesBucket)] {
        let t = TimeMath.milliseconds(sample.time)
        let start = TimeMath.alignDown(t, width)
        return sample.values.map { value in
            (value.descriptor, start,
             SeriesBucket.sample(kind: value.descriptor.kind, value: value.value,
                                 durationNanoseconds: sample.durationNanoseconds,
                                 timeMilliseconds: t, estimated: value.estimated))
        }
    }

    /// Sums buckets into buckets of `width`. Sums, durations and counts are conserved exactly.
    static func series(_ rows: [(t: Int64, bucket: SeriesBucket)], to width: Int64) -> [Int64: SeriesBucket] {
        var out: [Int64: SeriesBucket] = [:]
        for row in rows {
            out[TimeMath.alignDown(row.t, width)].merge(row.bucket)
        }
        return out
    }

    // MARK: Owners

    /// Closes the finest-tier interval for the given samples: per measure, the top owners by
    /// sum, "other" for the rest, and the total. `total == top owners + other` holds exactly.
    static func close(_ samples: [ResolvedUsageSample], key: UsageKey, topN: Int) -> UsageSlots? {
        let measure = key.measure
        let kind = measure.kind
        var perOwner: UsageSlots = [:]
        for s in samples {
            for owner in s.slices(key) {
                guard let v = owner.values[measure] else { continue }
                perOwner[owner.slot].merge(UsageBucket.sample(kind: kind, value: v.value,
                                                              durationNanoseconds: s.durationNanoseconds,
                                                              timeMilliseconds: s.timeMilliseconds,
                                                              estimated: v.estimated))
            }
        }
        guard !perOwner.isEmpty else { return nil }
        let top = Set(ranked(perOwner).prefix(topN).filter { $0.bucket.sum > 0 }.map(\.slot))

        var result: UsageSlots = perOwner.filter { top.contains($0.key) }
        var total: UsageBucket?
        var other: UsageBucket?
        for s in samples {
            var totalValue: Int64 = 0, otherValue: Int64 = 0
            var any = false, anyOther = false, estimated = false, partial = false
            for owner in s.slices(key) {
                guard let v = owner.values[measure] else {
                    // The owner was read, but this measure was not: the total is incomplete.
                    if !owner.values.isEmpty { partial = true }
                    continue
                }
                any = true
                estimated = estimated || v.estimated
                totalValue = totalValue.saturatingAdd(v.value)
                if !top.contains(owner.slot) {
                    otherValue = otherValue.saturatingAdd(v.value)
                    anyOther = true
                }
            }
            guard any else { continue }
            total.merge(UsageBucket.sample(kind: kind, value: totalValue, durationNanoseconds: s.durationNanoseconds,
                                           timeMilliseconds: s.timeMilliseconds, estimated: estimated || partial))
            if anyOther {
                other.merge(UsageBucket.sample(kind: kind, value: otherValue, durationNanoseconds: s.durationNanoseconds,
                                               timeMilliseconds: s.timeMilliseconds, estimated: estimated))
            }
        }
        if let total { result[OwnerSlot.total] = total }
        if let other, other.sum != 0 || other.maximum > 0 { result[OwnerSlot.other] = other }
        return result
    }

    /// Owners (not total, not other) busiest first; ties go to the lower slot.
    static func ranked(_ slots: UsageSlots) -> [(slot: Int64, bucket: UsageBucket)] {
        slots.filter { $0.key > 0 }
            .map { (slot: $0.key, bucket: $0.value) }
            .sorted { $0.bucket.sum != $1.bucket.sum ? $0.bucket.sum > $1.bucket.sum : $0.slot < $1.slot }
    }

    /// Keeps the top `topN` owners and folds the rest into "other". The total is untouched,
    /// so `total == owners + other` still holds exactly.
    static func trim(_ slots: UsageSlots, topN: Int) -> UsageSlots {
        var result: UsageSlots = [:]
        if let total = slots[OwnerSlot.total] { result[OwnerSlot.total] = total }
        var other = slots[OwnerSlot.other]
        for (index, entry) in ranked(slots).enumerated() {
            if index < topN && entry.bucket.sum > 0 {
                result[entry.slot] = entry.bucket
            } else {
                other.merge(entry.bucket)
            }
        }
        if let other, other.sum != 0 || other.maximum > 0 { result[OwnerSlot.other] = other }
        return result
    }

    /// Adds `addition` into `slots`, slot by slot.
    static func merge(_ slots: inout UsageSlots, _ addition: UsageSlots) {
        for (slot, bucket) in addition { slots[slot].merge(bucket) }
    }

    /// Sums intervals into intervals of `width` and trims each to the top `topN` owners.
    static func usage(_ rows: [(t: Int64, slots: UsageSlots)], to width: Int64, topN: Int) -> [Int64: UsageSlots] {
        var grouped: [Int64: UsageSlots] = [:]
        for row in rows {
            merge(&grouped[TimeMath.alignDown(row.t, width), default: [:]], row.slots)
        }
        return grouped.mapValues { trim($0, topN: topN) }
    }
}
