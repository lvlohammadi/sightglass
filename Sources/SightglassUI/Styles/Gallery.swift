import AppKit
import SightglassEngine
import SwiftUI

/// The style gallery (DESIGN.md 16.4): every menu bar style of every metric, in each colour
/// option and value state, drawn by the real renderer from live data. Written by
/// `SightglassApp --render <folder> --gallery`.
@MainActor
enum Gallery {
    /// One row of the menu bar sheet: a title and the items drawn left to right.
    struct Row {
        var title: String
        var items: [(image: NSImage, width: CGFloat)]
    }

    /// A copy of a snapshot with every figure a menu bar cell shows marked as an estimate.
    static func estimated(_ s: Snapshot) -> Snapshot {
        var e = s
        func est(_ r: Reading<Double>) -> Reading<Double> { r.value.map { .estimated($0) } ?? r }
        e.cpu.total = est(s.cpu.total)
        e.gpu.utilization = est(s.gpu.utilization)
        e.memory.usedFraction = est(s.memory.usedFraction)
        e.network.downBytesPerSecond = est(s.network.downBytesPerSecond)
        e.network.upBytesPerSecond = est(s.network.upBytesPerSecond)
        e.thermal.cpuTemperatureCelsius = est(s.thermal.cpuTemperatureCelsius)
        e.battery.systemPowerWatts = est(s.battery.systemPowerWatts)
        e.battery.chargeFraction = est(s.battery.chargeFraction)
        return e
    }

    /// The last minute of each metric from the app's own history copy.
    static func history(from vitals: VitalsHistory) -> MenuBarHistory {
        let h = MenuBarHistory()
        h.set(.cpu, vitals.cpuTotal)
        h.set(.gpu, vitals.gpu)
        h.set(.memory, vitals.memoryUsedFraction)
        h.set(.download, vitals.networkDown)
        h.set(.upload, vitals.networkUp)
        h.set(.temperature, vitals.cpuTemperature)
        h.set(.power, vitals.systemPowerWatts)
        return h
    }

    static func item(_ spec: CellSpec, module: Module = .overview, snapshot: Snapshot?, health: Health, history: MenuBarHistory,
                     appearance: NSAppearance, open: Bool = false) -> (image: NSImage, width: CGFloat) {
        let layout = StatusItemSpec.make(module, cells: [spec])
        let content = StatusContentBuilder.item(module, snapshot, cells: [spec], health: health, isOpen: open, history: history)
        return (StatusItemRenderer.image(content, spec: layout, appearance: appearance, scale: 2), layout.width)
    }

    /// Every style of every metric: default, tinted, compact without label and unit, number
    /// off, estimated, unavailable, and open.
    static func menuBarRows(snapshot: Snapshot?, health: Health, history: MenuBarHistory, appearance: NSAppearance) -> [Row] {
        var rows: [Row] = []
        let estimate = snapshot.map(estimated)
        for metric in ItemMetric.allCases {
            for style in metric.styles {
                let base = CellSpec(metric, style)
                var tint = base; tint.options.colour = .tint
                var compact = base; compact.options.compact = true; compact.options.showLabel = false; compact.options.showUnit = false
                var bare = base; bare.options.showValue = false
                var specs = [base, tint, compact]
                if style.numberIsOptional, metric != .pressure { specs.append(bare) }
                var items = specs.map { item($0, snapshot: snapshot, health: health, history: history, appearance: appearance) }
                items.append(item(base, snapshot: estimate, health: health, history: history, appearance: appearance))
                items.append(item(base, snapshot: nil, health: health, history: MenuBarHistory(), appearance: appearance))
                items.append(item(tint, snapshot: snapshot, health: health, history: history, appearance: appearance, open: true))
                rows.append(Row(title: "\(metric.title) · \(style.title)", items: items))
            }
        }
        return rows
    }

    /// Attention states: memory pressure and thermal state forced, each in every colour option.
    static func attentionRows(snapshot: Snapshot?, history: MenuBarHistory, appearance: NSAppearance) -> [Row] {
        guard var hot = snapshot else { return [] }
        hot.memory.pressure = .measured(.critical)
        hot.thermal.pressure = .measured(.serious)
        var rows: [Row] = []
        for colour in ItemColour.allCases {
            var items: [(image: NSImage, width: CGFloat)] = []
            for (metric, style) in [(ItemMetric.memory, ItemStyle.value), (.memory, .ring), (.memory, .segments), (.memory, .dot),
                                    (.temperature, .graph), (.pressure, .level)] {
                var spec = CellSpec(metric, style)
                spec.options.colour = colour
                items.append(item(spec, snapshot: hot, health: metric == .pressure ? .critical : .calm, history: history, appearance: appearance))
            }
            rows.append(Row(title: "Attention · \(colour.title)", items: items))
        }
        return rows
    }

    /// Whole items as the user configures them: the default combined item, glyph only, each module's default, and
    /// a four-cell combined item of graphic styles.
    static func itemRows(snapshot: Snapshot?, health: Health, history: MenuBarHistory, appearance: NSAppearance) -> [Row] {
        // The Developer item's figure comes from the developer store: a sample with one session waiting.
        let previousAgents = AgentFigureFeed.current
        AgentFigureFeed.current = AgentFigure(running: 3, waiting: 1)
        // The AI item's figure: a sample limit at 42% used.
        let previousAI = AIFigureFeed.current
        AIFigureFeed.current = .limit(0.42)
        defer { AgentFigureFeed.current = previousAgents; AIFigureFeed.current = previousAI }
        func whole(_ module: Module, _ cells: [CellSpec], open: Bool = false) -> (image: NSImage, width: CGFloat) {
            let spec = StatusItemSpec.make(module, cells: cells)
            let content = StatusContentBuilder.item(module, snapshot, cells: cells, health: health, isOpen: open, history: history)
            return (StatusItemRenderer.image(content, spec: spec, appearance: appearance, scale: 2), spec.width)
        }
        let graphic: [CellSpec] = [.glyph, CellSpec(.cpu, .bars), CellSpec(.memory, .segments), CellSpec(.network, .graph)]
        var tinted = graphic
        for i in tinted.indices { tinted[i].options.colour = .tint }
        let rings: [CellSpec] = [CellSpec(.cpu, .ring), CellSpec(.memory, .ring), CellSpec(.disk, .ring), CellSpec(.battery, .segments)]
        return [
            Row(title: "Combined · default", items: [whole(.overview, StyleSettings.defaultCombined)]),
            Row(title: "Combined · glyph only", items: [whole(.overview, [.glyph])]),
            Row(title: "Combined · graphic", items: [whole(.overview, graphic)]),
            Row(title: "Combined · tinted", items: [whole(.overview, tinted)]),
            Row(title: "Combined · rings", items: [whole(.overview, rings)]),
            Row(title: "Module items", items: Module.allCases.filter { $0 != .overview }.map { whole($0, [$0.defaultItem], open: $0 == .cpu) }),
        ]
    }

    /// Draws rows of items on a strip that looks like the menu bar, titles on the left.
    static func sheet(_ rows: [Row], dark: Bool) -> Data? {
        let titleWidth: CGFloat = 150, gap: CGFloat = 12, pad: CGFloat = 14, rowHeight: CGFloat = 30, scale: CGFloat = 3
        let contentWidth = rows.map { $0.items.reduce(0) { $0 + $1.width } + gap * CGFloat(max($0.items.count - 1, 0)) }.max() ?? 0
        let total = NSSize(width: pad * 2 + titleWidth + contentWidth, height: pad * 2 + rowHeight * CGFloat(rows.count))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(total.width * scale), pixelsHigh: Int(total.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = total
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.concatenate(context.cgContext.ctm.inverted())
        context.cgContext.scaleBy(x: scale, y: scale)
        (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
        NSRect(origin: .zero, size: total).fill()
        let ink = dark ? NSColor.white : NSColor.black
        for (index, row) in rows.enumerated() {
            let y = total.height - pad - rowHeight * CGFloat(index + 1)
            if index % 2 == 1 {
                (dark ? NSColor(white: 1, alpha: 0.03) : NSColor(white: 0, alpha: 0.03)).setFill()
                NSRect(x: 0, y: y, width: total.width, height: rowHeight).fill()
            }
            let title = NSAttributedString(string: row.title, attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                                                                           .foregroundColor: ink.withAlphaComponent(0.55)])
            title.draw(at: NSPoint(x: pad, y: y + (rowHeight - 13) / 2))
            var x = pad + titleWidth
            for part in row.items {
                let rect = NSRect(x: x, y: y + (rowHeight - Tokens.MenuBar.height) / 2, width: part.width, height: Tokens.MenuBar.height)
                draw(part.image, in: rect, ink: ink)
                x += part.width + gap
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// A template image tinted as the menu bar would; a colour image as it is.
    static func draw(_ image: NSImage, in rect: NSRect, ink: NSColor) {
        guard image.isTemplate else { image.draw(in: rect); return }
        let tinted = NSImage(size: image.size, flipped: false) { bounds in
            image.draw(in: bounds)
            ink.set()
            bounds.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: rect)
    }

    static func writeMenuBar(model: AppModel, to directory: URL) {
        let history = history(from: model.history)
        for dark in [true, false] {
            guard let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) else { continue }
            let name = dark ? "dark" : "light"
            let styles = menuBarRows(snapshot: model.snapshot, health: model.health, history: history, appearance: appearance)
            try? sheet(styles, dark: dark)?.write(to: directory.appendingPathComponent("menubar-styles-\(name).png"))
            let items = itemRows(snapshot: model.snapshot, health: model.health, history: history, appearance: appearance)
                + attentionRows(snapshot: model.snapshot, history: history, appearance: appearance)
            try? sheet(items, dark: dark)?.write(to: directory.appendingPathComponent("menubar-items-\(name).png"))
        }
        // The same sheet with every figure font, since the font sets the widths.
        let saved = Look.current
        for figures in Look.Figures.allCases where figures != .standard {
            Look.current.figures = figures
            if let appearance = NSAppearance(named: .darkAqua) {
                let rows = itemRows(snapshot: model.snapshot, health: model.health, history: history, appearance: appearance)
                try? sheet(rows, dark: true)?.write(to: directory.appendingPathComponent("menubar-items-figures-\(figures.rawValue).png"))
            }
        }
        for graph in Look.GraphStyle.allCases where graph != .area {
            Look.current = saved
            Look.current.graph = graph
            if let appearance = NSAppearance(named: .darkAqua) {
                let rows = menuBarRows(snapshot: model.snapshot, health: model.health, history: history, appearance: appearance)
                    .filter { $0.title.hasSuffix("Graph") }
                try? sheet(rows, dark: true)?.write(to: directory.appendingPathComponent("menubar-graph-\(graph.rawValue).png"))
            }
        }
        Look.current = saved
    }
}
