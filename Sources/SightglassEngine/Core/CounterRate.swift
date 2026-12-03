/// Turns two readings of a cumulative counter into a rate.
public enum CounterRate {
    /// Units per second, or nil when no honest rate exists: the elapsed time is
    /// not positive, or the counter went backwards (reset, wrap, reused id).
    public static func perSecond(previous: UInt64, current: UInt64, elapsedSeconds: Double) -> Double? {
        guard elapsedSeconds.isFinite, elapsedSeconds > 0, current >= previous else { return nil }
        return Double(current - previous) / elapsedSeconds
    }

    /// The same as a `Reading`, with a reason a person can read.
    public static func reading(previous: UInt64?, current: UInt64, elapsedSeconds: Double) -> Reading<Double> {
        guard let previous else { return .unavailable(String(localized: "Waiting for a second sample", bundle: .sightglass)) }
        // No elapsed time is not a reset: say what happened.
        guard elapsedSeconds.isFinite, elapsedSeconds > 0 else {
            return .unavailable(String(localized: "No time passed between samples", bundle: .sightglass))
        }
        guard let rate = perSecond(previous: previous, current: current, elapsedSeconds: elapsedSeconds) else {
            return .unavailable(String(localized: "The counter was reset during this interval", bundle: .sightglass))
        }
        return .measured(rate)
    }
}
