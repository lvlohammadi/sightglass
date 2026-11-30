import Foundation
import Darwin

/// A point on a monotonic clock, in nanoseconds. Only differences are meaningful.
public struct MonotonicTime: Sendable, Comparable, Hashable, Codable {
    public var nanoseconds: UInt64

    public init(nanoseconds: UInt64) { self.nanoseconds = nanoseconds }

    public func seconds(since earlier: MonotonicTime) -> Double {
        if nanoseconds >= earlier.nanoseconds {
            return Double(nanoseconds - earlier.nanoseconds) / 1e9
        }
        return -Double(earlier.nanoseconds - nanoseconds) / 1e9
    }

    public func advanced(bySeconds seconds: Double) -> MonotonicTime {
        MonotonicTime(nanoseconds: nanoseconds + UInt64(max(0, seconds) * 1e9))
    }

    public static func < (lhs: MonotonicTime, rhs: MonotonicTime) -> Bool {
        lhs.nanoseconds < rhs.nanoseconds
    }
}

/// The clock every rate is computed against. Injected so tests control time.
public protocol EngineClock: Sendable {
    func now() -> MonotonicTime
    /// Wall-clock time. It keeps running while the Mac sleeps, so its gap against `now()` shows a sleep.
    func wallNow() -> Date
}

extension EngineClock {
    public func wallNow() -> Date { Date() }
}

/// Monotonic time that does not advance while the Mac sleeps, so a sleep is
/// not averaged into a rate. Cumulative system counters stop during sleep too.
public struct SystemClock: EngineClock {
    public init() {}

    public func now() -> MonotonicTime {
        MonotonicTime(nanoseconds: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
    }
}
