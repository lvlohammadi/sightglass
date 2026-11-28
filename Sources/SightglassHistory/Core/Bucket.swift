import Foundation

/// Time arithmetic on whole milliseconds since 1970 UTC. Bucket edges are aligned to UTC,
/// so a time-zone change never moves a bucket.
enum TimeMath {
    static func milliseconds(_ date: Date) -> Int64 {
        let ms = (date.timeIntervalSince1970 * 1_000).rounded(.down)
        guard ms.isFinite else { return 0 }
        if ms >= 9.2e18 { return .max }
        if ms <= -9.2e18 { return .min }
        return Int64(ms)
    }

    static func date(_ milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1_000)
    }

    /// Largest multiple of `width` that is not after `t`, also for times before 1970.
    static func alignDown(_ t: Int64, _ width: Int64) -> Int64 {
        let remainder = t % width
        return remainder >= 0 ? t - remainder : t - remainder - width
    }

    /// Smallest multiple of `unit` that is at least `value` (both positive).
    static func roundUp(_ value: Int64, toMultipleOf unit: Int64) -> Int64 {
        let q = (value + unit - 1) / unit
        return max(1, q) * unit
    }
}

extension Int64 {
    /// Addition that sticks at the bounds instead of trapping. Real sums stay many orders of
    /// magnitude below the bounds (90 days of 11 busy cores is 8.6e16 core-nanoseconds).
    func saturatingAdd(_ other: Int64) -> Int64 {
        let (result, overflow) = addingReportingOverflow(other)
        guard overflow else { return result }
        return other > 0 ? .max : .min
    }
}

/// Reserved owner slots inside one interval's rows.
enum OwnerSlot {
    /// The measured total of every owner in the interval.
    static let total: Int64 = -1
    /// Everything not kept by name.
    static let other: Int64 = 0
}

/// One vitals bucket. Sums are integers, so any regrouping gives the same totals.
///
/// `merge` is associative and commutative (ties on the maximum go to the earlier time),
/// so summing fine buckets into coarse ones gives the same result in any order and
/// summing twice through intermediate widths gives the same result as summing once.
struct SeriesBucket: Sendable, Equatable {
    /// Sum of the sample values, in the series' unit.
    var sum: Int64
    /// Sum of the sample windows on the monotonic clock.
    var durationNanoseconds: Int64
    /// Number of samples.
    var count: Int64
    /// Number of samples the source marked as estimates.
    var estimatedCount: Int64
    /// Lowest per-sample level: rate per second for a counter, the value for a gauge.
    var minimum: Double
    /// Highest per-sample level.
    var maximum: Double
    /// End time of the sample with the highest level.
    var maximumAtMilliseconds: Int64

    static func sample(kind: SeriesKind, value: Int64, durationNanoseconds: Int64,
                       timeMilliseconds: Int64, estimated: Bool) -> SeriesBucket {
        let level = Self.level(kind: kind, value: value, durationNanoseconds: durationNanoseconds)
        return SeriesBucket(sum: value, durationNanoseconds: durationNanoseconds, count: 1,
                            estimatedCount: estimated ? 1 : 0, minimum: level, maximum: level,
                            maximumAtMilliseconds: timeMilliseconds)
    }

    /// The level of a single sample: per second for a counter, as-is for a gauge.
    static func level(kind: SeriesKind, value: Int64, durationNanoseconds: Int64) -> Double {
        switch kind {
        case .counter: Double(value) * 1e9 / Double(durationNanoseconds)
        case .gauge: Double(value)
        }
    }

    mutating func merge(_ other: SeriesBucket) {
        sum = sum.saturatingAdd(other.sum)
        durationNanoseconds = durationNanoseconds.saturatingAdd(other.durationNanoseconds)
        count = count.saturatingAdd(other.count)
        estimatedCount = estimatedCount.saturatingAdd(other.estimatedCount)
        minimum = Swift.min(minimum, other.minimum)
        if other.maximum > maximum || (other.maximum == maximum && other.maximumAtMilliseconds < maximumAtMilliseconds) {
            maximum = other.maximum
            maximumAtMilliseconds = other.maximumAtMilliseconds
        }
    }

    func merged(_ other: SeriesBucket) -> SeriesBucket {
        var copy = self
        copy.merge(other)
        return copy
    }
}

/// One owner's (or the total's, or "other"'s) bucket for one measure.
struct UsageBucket: Sendable, Equatable {
    var sum: Int64
    var durationNanoseconds: Int64
    var count: Int64
    var estimatedCount: Int64
    /// Highest per-sample level. Exact for owners and the total; for "other" it is exact in
    /// the finest tier and a lower bound after owners have been folded into it.
    var maximum: Double
    var maximumAtMilliseconds: Int64

    static func sample(kind: SeriesKind, value: Int64, durationNanoseconds: Int64,
                       timeMilliseconds: Int64, estimated: Bool) -> UsageBucket {
        UsageBucket(sum: value, durationNanoseconds: durationNanoseconds, count: 1,
                    estimatedCount: estimated ? 1 : 0,
                    maximum: SeriesBucket.level(kind: kind, value: value, durationNanoseconds: durationNanoseconds),
                    maximumAtMilliseconds: timeMilliseconds)
    }

    mutating func merge(_ other: UsageBucket) {
        sum = sum.saturatingAdd(other.sum)
        durationNanoseconds = durationNanoseconds.saturatingAdd(other.durationNanoseconds)
        count = count.saturatingAdd(other.count)
        estimatedCount = estimatedCount.saturatingAdd(other.estimatedCount)
        if other.maximum > maximum || (other.maximum == maximum && other.maximumAtMilliseconds < maximumAtMilliseconds) {
            maximum = other.maximum
            maximumAtMilliseconds = other.maximumAtMilliseconds
        }
    }
}

extension Optional where Wrapped == SeriesBucket {
    mutating func merge(_ bucket: SeriesBucket) {
        if var current = self { current.merge(bucket); self = current } else { self = bucket }
    }
}

extension Optional where Wrapped == UsageBucket {
    mutating func merge(_ bucket: UsageBucket) {
        if var current = self { current.merge(bucket); self = current } else { self = bucket }
    }
}
