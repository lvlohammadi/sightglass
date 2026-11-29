import SightglassEngine

/// What each performance mode does and what it costs, in the words the app shows.
enum PerformanceModeInfo {
    static func title(_ mode: PerformanceMode) -> String {
        switch mode {
        case .efficient: String(localized: "Efficient")
        case .balanced: String(localized: "Balanced")
        case .detailed: String(localized: "Detailed")
        }
    }

    static func summary(_ mode: PerformanceMode) -> String {
        switch mode {
        case .efficient:
            "Reads what the menu bar shows; the rest every 10 to 30 s. History has 10-second points until a panel opens."
        case .balanced:
            "Reads everything every 2 s and apps every 10 s. History has 2-second points."
        case .detailed:
            "Reads everything every second and apps every 5 s. History has 1-second points."
        }
    }

    /// Measured with the menu bar only, over five minutes, and where: shown under each mode.
    static func cost(_ mode: PerformanceMode) -> String {
        let m = measured[mode]!
        return String(localized: "Measured at \(m.at): \(m.share) of one core with only the menu bar")
    }

    /// One measurement: the share of one core and the release or commit it was taken at.
    struct Measurement: Equatable, Sendable {
        var share: String
        var at: String
    }

    /// The one place the app takes its own-cost figures from. docs/overhead.md names this
    /// table; after a release is measured, update the figures and `at` here (the release
    /// checklist in docs/overhead.md says so). Detailed was not re-measured for 0.1.0-beta.2.
    static let measured: [PerformanceMode: Measurement] = [
        .efficient: Measurement(share: "0.21%", at: "0.1.0-beta.2"),
        .balanced: Measurement(share: "0.75%", at: "0.1.0-beta.2"),
        .detailed: Measurement(share: "0.79%", at: "c17c7cd"),
    ]
}
