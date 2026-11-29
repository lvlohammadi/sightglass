import AppKit
import SightglassEngine

/// Fixed widths for every menu bar item, computed from the worst case each cell can show,
/// so a label or unit is never dropped and an item never changes width while the app runs
/// (DESIGN.md sections 6 and 16.2). Widths change only when the user changes what an item
/// shows: its cells, their styles and options, or the figure font.
@MainActor
public enum StatusItemMetrics {
    /// Space between a cell's label, graphic and number.
    static let innerGap: CGFloat = 4

    /// The widest text a metric can draw, before the cell's options are applied.
    static func worstCases(_ metric: ItemMetric) -> [StatusContent.Cell] {
        switch metric {
        case .pressure: []
        case .cpu, .gpu, .memory: [.init(label: "", value: "100%"), .init(label: "", value: "—")]
        case .battery: [.init(label: "", value: "100%"), .init(label: "", value: "≈100%")]
        case .download, .network: rateCases("↓")
        case .upload: rateCases("↑")
        case .temperature: [.init(label: "", value: "≈100°")]
        case .power: [.init(label: "", value: "≈999", unit: "W")]
        case .disk: [.init(label: "", value: "999 G"), .init(label: "", value: "9.9 T")]
        }
    }

    private static func rateCases(_ arrow: String) -> [StatusContent.Cell] {
        ["KB/s", "MB/s", "GB/s"].flatMap { unit in
            [StatusContent.Cell(label: "", value: "\(arrow) 999", unit: unit),
             StatusContent.Cell(label: "", value: "\(arrow) ≈999", unit: unit),
             StatusContent.Cell(label: "", value: "\(arrow) 99.9", unit: unit)]
        }
    }

    /// The worst cases as the cell will draw them: its label, its options.
    static func worstCells(_ spec: CellSpec, label: String) -> [StatusContent.Cell] {
        worstCases(spec.metric).map { base in
            var c = base
            c.label = spec.metric == .pressure ? "" : label
            StatusContentBuilder.applyOptions(&c, spec)
            return c
        }
    }

    /// The label a cell draws: a module's own item uses the module's short label.
    static func label(_ spec: CellSpec, module: Module) -> String {
        module == .overview ? spec.metric.label : module.menuLabel
    }

    /// Width of the graphic a style draws, without text.
    static func graphicWidth(_ spec: CellSpec, coreCount: Int) -> CGFloat {
        let compact = spec.options.compact
        switch spec.style {
        case .value, .split: return 0
        case .graph: return compact ? 40 : 46
        case .bars:
            guard spec.metric == .cpu else { return compact ? 18 : 24 }
            let bars = coreBars(coreCount: coreCount, compact: compact)
            let n = CGFloat(max(coreCount, 1))
            return n * bars.width + (n - 1) * bars.gap + bars.clusterGap
        case .ring: return compact ? 14 : 16
        case .segments: return spec.metric == .battery ? (compact ? 22 : 25) : (compact ? 24 : 30)
        case .level: return compact ? 15 : 16
        case .dot: return compact ? 8 : 9
        }
    }

    /// Bar width, gap and the extra gap between clusters for a core count.
    static func coreBars(coreCount: Int, compact: Bool) -> (width: CGFloat, gap: CGFloat, clusterGap: CGFloat) {
        if coreCount > 16 { return (1.5, 0.5, 2) }
        return compact ? (2, 1, 2) : (2.5, 1, 2.5)
    }

    /// The number's worst-case width (value and unit), and the label's.
    static func textParts(_ spec: CellSpec, label: String) -> (label: CGFloat, number: CGFloat) {
        let cells = worstCells(spec, label: label)
        let labelWidth = cells.first.map { $0.label.isEmpty ? 0 : StatusItemRenderer.width(of: $0.label, font: StatusItemRenderer.labelFont) } ?? 0
        if spec.style == .split {
            let lines = cells.map { StatusItemRenderer.splitWidth($0.value, unit: $0.unit) }
            let up = worstCells(CellSpec(.upload, .value, options: spec.options), label: "").map { StatusItemRenderer.splitWidth($0.value, unit: $0.unit) }
            return (labelWidth, (lines + up).max() ?? 0)
        }
        let number = cells.map { c -> CGFloat in
            var w = c.value.isEmpty ? 0 : StatusItemRenderer.width(of: c.value, font: StatusItemRenderer.valueFont)
            if !c.unit.isEmpty { w += StatusItemRenderer.unitGap + StatusItemRenderer.width(of: c.unit, font: StatusItemRenderer.labelFont) }
            return w
        }.max() ?? 0
        return (labelWidth, number)
    }

    /// The fixed width of one cell.
    static func cellWidth(_ spec: CellSpec, label: String, coreCount: Int) -> CGFloat {
        if spec.style == .value {
            return (worstCells(spec, label: label).map(StatusItemRenderer.cellWidth).max() ?? 0).rounded(.up)
        }
        let text = textParts(spec, label: label)
        let graphic = graphicWidth(spec, coreCount: coreCount)
        var total = graphic
        if text.label > 0 { total += text.label + (graphic > 0 ? innerGap : StatusItemRenderer.labelGap) }
        if text.number > 0 { total += text.number + (graphic > 0 ? innerGap : 0) }
        return total.rounded(.up)
    }

    /// The width a built cell actually draws: label, graphic and number. Never more than
    /// `cellWidth` for the same spec; the tests hold every style to that.
    static func drawnWidth(_ cell: StatusContent.Cell, spec: CellSpec, coreCount: Int) -> CGFloat {
        if spec.style == .value { return StatusItemRenderer.cellWidth(cell) }
        let graphic = graphicWidth(spec, coreCount: coreCount)
        var total = graphic
        if !cell.label.isEmpty { total += StatusItemRenderer.width(of: cell.label, font: StatusItemRenderer.labelFont) + (graphic > 0 ? innerGap : StatusItemRenderer.labelGap) }
        let number: CGFloat
        if spec.style == .split {
            number = max(StatusItemRenderer.splitWidth(cell.value, unit: cell.unit), StatusItemRenderer.splitWidth(cell.second, unit: cell.secondUnit))
        } else {
            var w = cell.value.isEmpty ? 0 : StatusItemRenderer.width(of: cell.value, font: StatusItemRenderer.valueFont)
            if !cell.unit.isEmpty { w += StatusItemRenderer.unitGap + StatusItemRenderer.width(of: cell.unit, font: StatusItemRenderer.labelFont) }
            number = w
        }
        if number > 0 { total += number + (graphic > 0 ? innerGap : 0) }
        return total
    }

    /// The machine's logical cores, known before the first sample.
    static var coreCount: Int { ProcessInfo.processInfo.processorCount }
}

/// How one menu bar item is laid out, from the user's settings. One place, used by the
/// status bar, the settings preview and the screenshot tool, so all draw the same item.
@MainActor
struct StatusItemSpec: Equatable {
    var module: Module
    var cells: [CellSpec]
    var labels: [String]
    var widths: [CGFloat]
    var padding: CGFloat
    var width: CGFloat
    var coreCount: Int

    static func make(_ module: Module, cells: [CellSpec], coreCount: Int = StatusItemMetrics.coreCount) -> StatusItemSpec {
        let padding = module == .overview ? Tokens.MenuBar.padding : Tokens.MenuBar.modulePadding
        let labels = cells.map { StatusItemMetrics.label($0, module: module) }
        let widths = zip(cells, labels).map { StatusItemMetrics.cellWidth($0, label: $1, coreCount: coreCount) }
        let width = padding * 2 + widths.reduce(0, +) + Tokens.MenuBar.gap * CGFloat(max(widths.count - 1, 0))
        return StatusItemSpec(module: module, cells: cells, labels: labels, widths: widths, padding: padding, width: width.rounded(.up),
                              coreCount: coreCount)
    }
}
