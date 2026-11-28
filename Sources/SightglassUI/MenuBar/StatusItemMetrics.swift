import AppKit
import SightglassEngine

/// Fixed widths for every menu bar item, computed from the worst case each column can
/// show, so a label or unit is never dropped and an item never changes width while the
/// app runs (DESIGN.md section 6). Widths change only when the user changes what an item shows.
@MainActor
public enum StatusItemMetrics {
    /// The widest cell a combined-item column can draw for a value. Estimates carry "≈".
    static func worstCases(_ value: CombinedValue) -> [StatusContent.Cell] {
        switch value {
        case .cpu: [.init(label: "CPU", value: "100%"), .init(label: "CPU", value: "—")]
        case .gpu: [.init(label: "GPU", value: "100%")]
        case .memory: [.init(label: "MEM", value: "100%")]
        case .download: rateCases("↓")
        case .upload: rateCases("↑")
        case .temperature: [.init(label: "TMP", value: "≈100°")]
        case .power: [.init(label: "PWR", value: "≈999", unit: "W")]
        }
    }

    private static func rateCases(_ arrow: String) -> [StatusContent.Cell] {
        ["KB/s", "MB/s", "GB/s"].flatMap { unit in
            [StatusContent.Cell(label: "", value: "\(arrow) 999", unit: unit),
             StatusContent.Cell(label: "", value: "\(arrow) ≈999", unit: unit),
             StatusContent.Cell(label: "", value: "\(arrow) 99.9", unit: unit)]
        }
    }

    /// The widest cell a module's own item can draw.
    static func worstCases(_ module: Module) -> [StatusContent.Cell] {
        switch module {
        case .cpu: [.init(label: "CPU", value: "100%")]
        case .memory: [.init(label: "MEM", value: "100%")]
        case .network: worstCases(.download).map { var c = $0; c.label = "NET"; return c }
        case .disk: [.init(label: "SSD", value: "999 G"), .init(label: "SSD", value: "9.9 T")]
        case .power: [.init(label: "PWR", value: "≈100°")]
        case .overview: []
        }
    }

    static func columnWidth(_ value: CombinedValue) -> CGFloat {
        (worstCases(value).map(StatusItemRenderer.cellWidth).max() ?? 0).rounded(.up)
    }

    static func columns(_ values: [CombinedValue]) -> [CGFloat] { values.map(columnWidth) }

    /// Padding, glyph column, and each value column with its gap.
    static func combinedWidth(_ values: [CombinedValue]) -> CGFloat {
        let columns = columns(values)
        return Tokens.MenuBar.padding * 2 + Tokens.MenuBar.glyphColumn
            + columns.reduce(0) { $0 + Tokens.MenuBar.gap + $1 }
    }

    static func moduleWidth(_ module: Module) -> CGFloat {
        let content = worstCases(module).map(StatusItemRenderer.cellWidth).max() ?? 0
        return (Tokens.MenuBar.modulePadding * 2 + content).rounded(.up)
    }
}

/// How one menu bar item is laid out, from the user's settings. One place, used by the
/// status bar and by the screenshot tool, so both draw the same item.
@MainActor
struct StatusItemSpec: Equatable {
    var layout: StatusItemRenderer.Layout
    var width: CGFloat

    static func make(_ module: Module, values: [CombinedValue], glyphOnly: Bool) -> StatusItemSpec {
        if module == .overview {
            if glyphOnly { return StatusItemSpec(layout: .glyph, width: Tokens.MenuBar.glyphOnlyWidth) }
            return StatusItemSpec(layout: .combined(columns: StatusItemMetrics.columns(values)),
                                  width: StatusItemMetrics.combinedWidth(values))
        }
        let width = StatusItemMetrics.moduleWidth(module)
        return StatusItemSpec(layout: .module(width: width), width: width)
    }
}
