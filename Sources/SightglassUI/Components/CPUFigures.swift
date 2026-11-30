import SightglassEngine
import SwiftUI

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

/// The unit of a CPU owner list, next to its title: "of 1 core" (rows can add up past 100%, as in
/// Activity Monitor) or "of the Mac" (rows add up to the headline). A click switches the unit;
/// the same choice is Settings › Behaviour › CPU per app.
struct CPUUnitHint: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Button {
            settings.cpuScale = settings.cpuScale == .oneCore ? .wholeMachine : .oneCore
        } label: {
            UnitCapsule(text: settings.cpuScale == .oneCore ? String(localized: "% of 1 core") : String(localized: "% of the Mac"))
        }
        .buttonStyle(.plain)
        .help(settings.cpuScale == .oneCore
              ? String(localized: "Each row is a share of one core, as Activity Monitor shows it, so rows can add up past 100%. The headline is a share of the whole Mac. Click for shares of the Mac.")
              : String(localized: "Each row is a share of the whole Mac, like the headline. Click for shares of one core."))
        .accessibilityLabel(settings.cpuScale == .oneCore ? String(localized: "Unit: percent of one core") : String(localized: "Unit: percent of the Mac"))
    }
}

/// The unit an owner list's figures are in, as a small outlined capsule in its section header.
struct UnitCapsule: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium)).foregroundStyle(Tokens.Palette.text3)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Tokens.Palette.line, lineWidth: 1))
            .lineLimit(1).fixedSize()
    }
}

/// The memory owner lists' unit: each row is the app's physical footprint.
struct MemoryUnitHint: View {
    var body: some View {
        UnitCapsule(text: String(localized: "footprint"))
            .help(String(localized: "Each row is the app's physical footprint, as Activity Monitor's Memory column: its own memory plus its compressed pages. Memory two apps share is counted in both, so the rows can add up past memory in use."))
            .accessibilityLabel(String(localized: "Unit: physical footprint"))
    }
}

/// A section header's trailing controls with a unit hint in front, dropping the hint when the
/// header has no room for it, so the title never wraps (wider figure faces, narrow panels).
struct HintedTrailing<Hint: View, Rest: View>: View {
    @ViewBuilder var hint: Hint
    @ViewBuilder var rest: Rest

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { hint; rest }
            HStack(spacing: 6) { rest }
        }
        // Offered the header's free width before the title's spacer takes a share of it.
        .layoutPriority(1)
    }
}
