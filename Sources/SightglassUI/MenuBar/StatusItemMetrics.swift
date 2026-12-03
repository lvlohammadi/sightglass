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
        case .cpu, .memory: [.init(label: "", value: "100%"), .init(label: "", value: "—")]
        // GPU use is an estimate on a chip Sightglass has not verified, and a busy GPU reads 100%.
        case .gpu: [.init(label: "", value: "100%"), .init(label: "", value: "≈100%"), .init(label: "", value: "—")]
        case .battery: [.init(label: "", value: "100%"), .init(label: "", value: "≈100%")]
        case .download, .network: rateCases("↓")
        case .upload: rateCases("↑")
        case .temperature: [.init(label: "", value: "≈100°")]
        case .power: [.init(label: "", value: "≈999", unit: "W")]
        // Terabytes keep one decimal up to "99.9 TB" and are whole from 100 TB (`StatusContentBuilder.menuDisk`).
        case .disk: [.init(label: "", value: "999", unit: "GB"), .init(label: "", value: "99.9", unit: "TB")]
        case .agents: [.init(label: "", value: "99!"), .init(label: "", value: "—")]
        case .aiUsage: [.init(label: "", value: "100%!"), .init(label: "", value: "99!"), .init(label: "", value: "—")]
        }
    }

    private static func rateCases(_ arrow: String) -> [StatusContent.Cell] {
        ["KB/s", "MB/s", "GB/s"].flatMap { unit in
            [StatusContent.Cell(label: "", value: "\(arrow) 999", unit: unit),
             StatusContent.Cell(label: "", value: "\(arrow) ≈999", unit: unit),
             StatusContent.Cell(label: "", value: "\(arrow) 99.9", unit: unit),
             // An estimated rate with a decimal ("≈12.3") is a decimal point wider than "≈999".
             StatusContent.Cell(label: "", value: "\(arrow) ≈99.9", unit: unit)]
        }
    }

    /// The worst cases as the cell will draw them: its label, its options.
    static func worstCells(_ spec: CellSpec, label: String, labels: MenuBarLayout.Labels = .short) -> [StatusContent.Cell] {
        worstCases(spec.metric).map { base in
            var c = base
            c.label = spec.metric == .pressure ? "" : label
            StatusContentBuilder.applyOptions(&c, spec)
            dress(&c, metric: spec.metric, labels: labels)
            return c
        }
    }

    /// Applies the label setting: no label, the short text, or the metric's symbol.
    static func dress(_ cell: inout StatusContent.Cell, metric: ItemMetric, labels: MenuBarLayout.Labels) {
        switch labels {
        case .short: break
        case .off: cell.label = ""
        case .icon:
            // A symbol this macOS lacks keeps no empty slot: the cell keeps its short label.
            guard !cell.label.isEmpty, StatusItemRenderer.hasSymbol(metric.icon) else { return }
            cell.label = ""
            cell.icon = metric.icon
        }
    }

    /// Width of the label or its symbol, and the gap after it, before a number.
    static func labelWidth(_ cell: StatusContent.Cell) -> CGFloat {
        if !cell.icon.isEmpty { return StatusItemRenderer.iconWidth }
        return cell.label.isEmpty ? 0 : StatusItemRenderer.width(of: cell.label, font: StatusItemRenderer.labelFont)
    }

    /// The label a cell draws: a module's own item uses the module's short label.
    static func label(_ spec: CellSpec, module: Module) -> String {
        module == .overview || spec.metric.keepsOwnLabel ? spec.metric.label : module.menuLabel
    }

    /// The label a cell draws inside a group: the metric's own, except the Developer figure,
    /// which is the Developer item's label there too (DESIGN.md 6, "DEV 3"): one number, one name.
    static func groupLabel(_ spec: CellSpec) -> String {
        spec.metric == .agents ? Module.developer.menuLabel : spec.metric.label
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
    static func textParts(_ spec: CellSpec, label: String, labels: MenuBarLayout.Labels = .short) -> (label: CGFloat, number: CGFloat) {
        let cells = worstCells(spec, label: label, labels: labels)
        let labelWidth = cells.first.map(labelWidth) ?? 0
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
    static func cellWidth(_ spec: CellSpec, label: String, coreCount: Int, labels: MenuBarLayout.Labels = .short) -> CGFloat {
        if spec.style == .value {
            return (worstCells(spec, label: label, labels: labels).map(StatusItemRenderer.cellWidth).max() ?? 0).rounded(.up)
        }
        let text = textParts(spec, label: label, labels: labels)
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
        let label = labelWidth(cell)
        if label > 0 { total += label + (graphic > 0 ? innerGap : StatusItemRenderer.labelGap) }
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
/// A grouped item holds the cells of several modules; `owners` says whose each cell is.
@MainActor
struct StatusItemSpec: Equatable {
    var module: Module
    var cells: [CellSpec]
    var owners: [Module]
    var labels: [String]
    /// Each cell's width including `cellPadding` on both sides: the widest value it can show,
    /// or, after `fitted(to:)` in fit mode, what it shows now.
    var widths: [CGFloat]
    /// Space at the item's two ends.
    var padding: CGFloat
    var gap: CGFloat
    var cellPadding: CGFloat
    var labelMode: MenuBarLayout.Labels
    var fit: Bool
    var grouped: Bool
    var width: CGFloat
    var coreCount: Int

    /// The layout of a separate item before spacing was configurable (DESIGN.md 6).
    static let classic = MenuBarLayout(grouped: false, gap: Tokens.MenuBar.gap, padding: 0, width: .fixed, labels: .short)
    /// Space at each end of a configurable item; the menu bar adds its own outside it.
    static let edge: CGFloat = 4

    static func make(_ module: Module, cells: [CellSpec], coreCount: Int = StatusItemMetrics.coreCount,
                     layout: MenuBarLayout = classic) -> StatusItemSpec {
        let padding = layout == classic ? (module == .overview ? Tokens.MenuBar.padding : Tokens.MenuBar.modulePadding) : edge
        return build([(module, cells)], module: module, padding: padding, grouped: false, layout: layout, coreCount: coreCount)
    }

    /// Every item the settings ask for, left to right, each under the module that owns it
    /// (the group under `.overview`). The status bar and the Settings preview both use this.
    static func items(for settings: AppSettings, coreCount: Int = StatusItemMetrics.coreCount) -> [(key: Module, spec: StatusItemSpec)] {
        let styles = settings.appearance
        let modules = settings.enabledModules
        let layout = styles.layout
        if layout.grouped {
            guard !modules.isEmpty else { return [] }
            let parts = modules.map { (module: $0, cells: styles.cells(for: $0, glyphOnly: settings.glyphOnly)) }
            return [(.overview, group(parts, coreCount: coreCount, layout: layout))]
        }
        return modules.map { ($0, make($0, cells: styles.cells(for: $0, glyphOnly: settings.glyphOnly), coreCount: coreCount, layout: layout)) }
    }

    /// What an item draws now.
    func content(_ s: Snapshot?, health: Health, open: Set<Module>, history: MenuBarHistory?) -> StatusContent {
        grouped ? StatusContentBuilder.group(self, s, health: health, open: open, history: history)
            : StatusContentBuilder.item(module, s, cells: cells, health: health, isOpen: open.contains(module), history: history)
    }

    /// One item holding every module's cells, in order, each still its module's.
    static func group(_ parts: [(module: Module, cells: [CellSpec])], coreCount: Int = StatusItemMetrics.coreCount,
                      layout: MenuBarLayout) -> StatusItemSpec {
        build(parts, module: parts.first?.module ?? .overview, padding: edge, grouped: true, layout: layout, coreCount: coreCount)
    }

    private static func build(_ parts: [(module: Module, cells: [CellSpec])], module: Module, padding: CGFloat, grouped: Bool,
                              layout: MenuBarLayout, coreCount: Int) -> StatusItemSpec {
        let layout = layout.clamped
        var cells: [CellSpec] = [], owners: [Module] = [], labels: [String] = []
        for part in parts {
            for cell in part.cells {
                var cell = cell
                if layout.labels == .off { cell.options.showLabel = false }
                cells.append(cell)
                owners.append(part.module)
                // In a group every module's cell carries the metric's own label (`groupLabel`).
                labels.append(grouped ? StatusItemMetrics.groupLabel(cell) : StatusItemMetrics.label(cell, module: part.module))
            }
        }
        let widths = zip(cells, labels).map {
            StatusItemMetrics.cellWidth($0, label: $1, coreCount: coreCount, labels: layout.labels) + 2 * layout.padding
        }
        var spec = StatusItemSpec(module: module, cells: cells, owners: owners, labels: labels, widths: widths, padding: padding,
                                  gap: layout.gap, cellPadding: layout.padding, labelMode: layout.labels, fit: layout.width == .fit,
                                  grouped: grouped, width: 0, coreCount: coreCount)
        spec.width = spec.total(widths)
        return spec
    }

    private func total(_ widths: [CGFloat]) -> CGFloat {
        (padding * 2 + widths.reduce(0, +) + gap * CGFloat(max(widths.count - 1, 0))).rounded(.up)
    }

    /// In fit mode, each cell as wide as what `content` draws, in whole points; otherwise unchanged.
    func fitted(to content: StatusContent) -> StatusItemSpec {
        guard fit else { return self }
        var out = self
        for index in widths.indices where index < content.cells.count {
            var cell = content.cells[index]
            StatusItemMetrics.dress(&cell, metric: cells[index].metric, labels: labelMode)
            let drawn = StatusItemMetrics.drawnWidth(cell, spec: cells[index], coreCount: coreCount).rounded(.up)
            out.widths[index] = min(drawn + 2 * cellPadding, widths[index])
        }
        out.width = out.total(out.widths)
        return out
    }

    /// Each cell's horizontal span in the item, padding included.
    var spans: [ClosedRange<CGFloat>] {
        var x = padding
        return widths.map { w in
            defer { x += w + gap }
            return x...(x + w)
        }
    }

    /// The module whose cell is under `x`; between cells, the nearer one.
    func owner(atX x: CGFloat) -> Module? {
        guard !owners.isEmpty else { return nil }
        let spans = spans
        var best = 0, distance = CGFloat.infinity
        for (index, span) in spans.enumerated() {
            let d = span.contains(x) ? 0 : min(abs(x - span.lowerBound), abs(x - span.upperBound))
            if d < distance { best = index; distance = d }
        }
        return owners[best]
    }

    /// The span of a module's cells, from the first to the last, or nil when it has none.
    func span(of module: Module) -> ClosedRange<CGFloat>? {
        let mine = zip(owners, spans).filter { $0.0 == module }.map(\.1)
        guard let first = mine.first, let last = mine.last else { return nil }
        return first.lowerBound...last.upperBound
    }
}
