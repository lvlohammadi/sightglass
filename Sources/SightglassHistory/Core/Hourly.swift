import Foundation

/// What a stored hour value belongs to.
enum HourlySubject: Hashable, Sendable {
    /// A vitals series.
    case series(SeriesKey)
    /// One owner's or worktree's slot in a usage series.
    case usage(UsageKey, Int64)
}

/// One clock hour (UTC) of one subject, as exact integer sums.
///
/// For a vitals series these are the hour's bucket sums. For an owner, `sum` is the owner's
/// sum while `durationNanoseconds` and `count` are the interval totals' coverage, so the
/// level is computed exactly as everywhere else (an owner absent from a sample counts as zero).
struct HourValue: Sendable, Equatable {
    var hour: Int64
    var sum: Int64
    var durationNanoseconds: Int64
    var count: Int64
    /// Samples marked as estimates, plus (for owners) intervals where the owner may have been
    /// folded into "other".
    var estimatedCount: Int64
}

enum Hourly {
    static let width: Int64 = 3_600_000
    /// Hour values are kept for 31 days: a month window plus one day.
    static let keep: Int64 = 31 * 86_400_000

    /// Hour values of a series from its rows. Every tier width divides an hour.
    static func series(_ rows: [SeriesRow]) -> [Int64: HourValue] {
        var out: [Int64: HourValue] = [:]
        for row in rows {
            let hour = TimeMath.alignDown(row.t, width)
            var v = out[hour] ?? HourValue(hour: hour, sum: 0, durationNanoseconds: 0, count: 0, estimatedCount: 0)
            v.sum = v.sum.saturatingAdd(row.bucket.sum)
            v.durationNanoseconds = v.durationNanoseconds.saturatingAdd(row.bucket.durationNanoseconds)
            v.count = v.count.saturatingAdd(row.bucket.count)
            v.estimatedCount = v.estimatedCount.saturatingAdd(row.bucket.estimatedCount)
            out[hour] = v
        }
        return out
    }

    /// Hour values of every named slot in a usage series, from its rows. A slot gets an hour
    /// only if it was stored by name at least once in that hour.
    static func usage(_ rows: [UsageRow]) -> [Int64: [Int64: HourValue]] {
        struct Interval { var total: UsageBucket?; var other = false; var named: [Int64: Int64] = [:] }
        var hours: [Int64: [Int64: Interval]] = [:]   // hour -> interval start -> interval
        for row in rows {
            let hour = TimeMath.alignDown(row.t, width)
            var interval = hours[hour]?[row.t] ?? Interval()
            switch row.slot {
            case OwnerSlot.total: interval.total.merge(row.bucket)
            case OwnerSlot.other: interval.other = true
            default: interval.named[row.slot, default: 0] = interval.named[row.slot, default: 0].saturatingAdd(row.bucket.sum)
            }
            hours[hour, default: [:]][row.t] = interval
        }
        var out: [Int64: [Int64: HourValue]] = [:]
        for (hour, intervals) in hours {
            var coverage: UsageBucket?
            var slots = Set<Int64>()
            for interval in intervals.values {
                if let total = interval.total { coverage.merge(total) }
                slots.formUnion(interval.named.keys)
            }
            guard let coverage else { continue }
            for slot in slots {
                var sum: Int64 = 0, folded: Int64 = 0
                for interval in intervals.values {
                    if let value = interval.named[slot] { sum = sum.saturatingAdd(value) } else if interval.other { folded += 1 }
                }
                out[slot, default: [:]][hour] = HourValue(hour: hour, sum: sum, durationNanoseconds: coverage.durationNanoseconds,
                                                          count: coverage.count,
                                                          estimatedCount: coverage.estimatedCount.saturatingAdd(folded))
            }
        }
        return out
    }

    /// The level of an hour in display units.
    static func level(_ value: HourValue, kind: SeriesKind, unit: HistoryUnit) -> Double? {
        QueryEngine.average(kind: kind, unit: unit, sum: value.sum, durationNanoseconds: value.durationNanoseconds, count: value.count)
    }
}
