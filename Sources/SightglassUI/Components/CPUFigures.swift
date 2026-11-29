import SightglassEngine

/// How per-owner CPU is shown. Activity Monitor's convention is the default: 100% is one
/// core fully busy, so a busy app can show 400%. The alternative divides by the cores, so
/// owners read on the same scale as the machine's total.
public enum CPUScale: String, CaseIterable, Codable, Sendable {
    case oneCore
    case wholeMachine

    public var title: String {
        switch self {
        case .oneCore: String(localized: "Share of one core (Activity Monitor)")
        case .wholeMachine: String(localized: "Share of the whole Mac")
        }
    }
}

/// Every CPU figure the app shows, formatted in one place. Values are kept unrounded until
/// display; rounding is half-up at display only.
public enum CPUFigures {
    /// An owner's CPU. `cores` is the machine's logical core count.
    static func owner(_ cpu: Reading<Double>, cores: Int, scale: CPUScale) -> Shown {
        let divisor = scale == .wholeMachine ? Double(max(cores, 1)) : 1
        return Shown.from(cpu, unit: "%") { cores in
            // The same rule as the command-line tool; never zero for a busy owner.
            Format.cpuPercent(cores / divisor)
        }
    }

    /// The machine's total as busy cores: "3.9 of 11 cores".
    static func busyCores(_ total: Reading<Double>, cores: Int) -> String? {
        guard let fraction = total.value, cores > 0 else { return nil }
        return String(format: "%.1f of %d cores", fraction * Double(cores), cores)
    }

    static func scaleHelp(_ scale: CPUScale, cores: Int) -> String {
        switch scale {
        case .oneCore: String(localized: "Per app, 100% is one core fully busy; this Mac has \(cores) cores, so all of them busy is \(cores * 100)%.")
        case .wholeMachine: String(localized: "Per app, 100% is all \(cores) cores fully busy, the same scale as the total.")
        }
    }
}
