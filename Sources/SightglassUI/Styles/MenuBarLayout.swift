import CoreGraphics
import Foundation

/// How the menu bar items sit together (DESIGN.md 16.5). macOS puts its own wide gap between
/// separate status items; in group mode every chosen module is a cell of one item, so the
/// spacing is ours.
struct MenuBarLayout: Codable, Equatable, Sendable {
    enum WidthMode: String, CaseIterable, Codable, Sendable {
        /// Each cell is as wide as what it shows now. With tabular digits a change of one digit
        /// moves the cells to its right by at most one digit's width.
        case fit
        /// Each cell is as wide as the widest value it can show; nothing ever moves.
        case fixed

        var title: String { self == .fit ? String(localized: "Fit value") : String(localized: "Widest value") }
        var help: String {
            self == .fit
                ? "Tightest. Digits are tabular, so a change of one digit moves the cells to its right by at most one digit."
                : "Never moves. Each cell keeps room for its widest value, so it is wider most of the time."
        }
    }

    enum Labels: String, CaseIterable, Codable, Sendable {
        case off, short, icon
        var title: String {
            switch self {
            case .off: String(localized: "Off")
            case .short: String(localized: "Short")
            case .icon: String(localized: "Icon")
            }
        }
    }

    /// One status item for every module (true), or one item per module.
    var grouped = true
    /// Points between cells.
    var gap: CGFloat = Self.tight
    /// Points on each side of a cell's content.
    var padding: CGFloat = 1
    var width: WidthMode = .fit
    var labels: Labels = .short

    static let standard = MenuBarLayout()
    static let tight: CGFloat = 4, regular: CGFloat = 8, wide: CGFloat = 14
    static let gapRange: ClosedRange<CGFloat> = 0...20
    static let paddingRange: ClosedRange<CGFloat> = 0...8

    /// The named gaps the Settings picker offers; any other value shows as the slider's.
    static let gapPresets: [(title: String, value: CGFloat)] = [("Tight", tight), ("Regular", regular), ("Wide", wide)]

    /// Keeps a stored layout inside the ranges.
    var clamped: MenuBarLayout {
        var out = self
        out.gap = min(max(gap.isFinite ? gap.rounded() : Self.tight, Self.gapRange.lowerBound), Self.gapRange.upperBound)
        out.padding = min(max(padding.isFinite ? padding.rounded() : 1, Self.paddingRange.lowerBound), Self.paddingRange.upperBound)
        return out
    }
}

extension ItemMetric {
    /// The SF Symbol a cell draws in place of its label when labels are icons.
    var icon: String {
        switch self {
        case .pressure: ""
        case .cpu: "cpu"
        case .gpu: "square.stack.3d.up"
        case .memory: "memorychip"
        case .download: "arrow.down"
        case .upload: "arrow.up"
        case .network: "arrow.up.arrow.down"
        case .disk: "internaldrive"
        case .temperature: "thermometer.medium"
        case .power: "bolt"
        case .battery: "battery.75percent"
        case .agents: "terminal"
        case .aiUsage: "sparkles"
        }
    }
}
