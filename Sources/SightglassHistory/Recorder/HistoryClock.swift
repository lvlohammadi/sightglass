import Darwin
import Foundation

/// The three clocks the recorder needs. Injected so tests can simulate sleep, stalls and
/// wall-clock changes.
public protocol HistoryClock: Sendable {
    /// Wall-clock time, which places samples on the axis. It can jump when the user or the
    /// network changes the clock.
    func wallNow() -> Date
    /// Monotonic nanoseconds that keep counting while the Mac sleeps.
    func continuousNanoseconds() -> UInt64
    /// Monotonic nanoseconds that stop while the Mac sleeps.
    func awakeNanoseconds() -> UInt64
}

/// The system's clocks: `CLOCK_MONOTONIC_RAW` counts through sleep, `CLOCK_UPTIME_RAW` does not.
public struct SystemHistoryClock: HistoryClock {
    /// Creates the system clock.
    public init() {}
    /// Wall-clock time.
    public func wallNow() -> Date { Date() }
    /// Monotonic time including sleep.
    public func continuousNanoseconds() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
    /// Monotonic time excluding sleep.
    public func awakeNanoseconds() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
}
