import SightglassEngine

/// What each performance mode does and what it costs, in the words the app shows.
enum PerformanceModeInfo {
    static func title(_ mode: PerformanceMode) -> String {
        switch mode {
        case .efficient: "Efficient"
        case .balanced: "Balanced"
        case .detailed: "Detailed"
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

    /// Measured with the menu bar only, over five minutes (docs/overhead.md, "Performance modes").
    static func cost(_ mode: PerformanceMode) -> String {
        switch mode {
        case .efficient: "Measured: \(measured[.efficient]!) of one core with only the menu bar"
        case .balanced: "Measured: \(measured[.balanced]!) of one core with only the menu bar"
        case .detailed: "Measured: \(measured[.detailed]!) of one core with only the menu bar"
        }
    }

    /// From the five-minute runs in docs/overhead.md ("Performance modes", 2026-11-29).
    static let measured: [PerformanceMode: String] = [.efficient: "0.28%", .balanced: "0.62%", .detailed: "0.79%"]
}
