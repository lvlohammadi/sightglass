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

    /// Measured with the menu bar only, over five minutes (docs/overhead.md, "Performance modes").
    static func cost(_ mode: PerformanceMode) -> String {
        switch mode {
        case .efficient: String(localized: "Measured: \(measured[.efficient]!) of one core with only the menu bar")
        case .balanced: String(localized: "Measured: \(measured[.balanced]!) of one core with only the menu bar")
        case .detailed: String(localized: "Measured: \(measured[.detailed]!) of one core with only the menu bar")
        }
    }

    /// From the five-minute runs in docs/overhead.md ("Performance modes", 2026-11-29).
    static let measured: [PerformanceMode: String] = [.efficient: "0.28%", .balanced: "0.62%", .detailed: "0.79%"]
}
