import AppKit
import SightglassEngine

/// Draws a menu bar item with a fixed width: a row of cells, each a metric in one of the
/// styles of DESIGN.md 16.2 (value, graph, bars, ring, split, segments, level, dot).
///
/// The item is rasterised once per change and given to the status bar button as an
/// image. macOS copies every status item into replicas (one per menu bar); drawing a
/// view there cost about 8 ms per update through Core Animation, a bitmap is a copy.
/// The image is a template unless a cell is tinted or needs attention, so macOS tints it
/// for each menu bar's appearance. Measured in docs/overhead.md.
@MainActor
enum StatusItemRenderer {
    static func image(_ content: StatusContent, spec: StatusItemSpec, appearance: NSAppearance, scale: CGFloat) -> NSImage {
        let needsColour = needsColour(content)
        let size = NSSize(width: spec.width, height: Tokens.MenuBar.height)
        let pixelsWide = Int((size.width * scale).rounded(.up)), pixelsHigh = Int((size.height * scale).rounded(.up))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return NSImage(size: size) }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        let cg = context.cgContext
        // A bitmap context starts in pixels. Work in points, top-down, as the design measures:
        // without this scale the item is drawn at half size in a corner on a Retina display.
        cg.concatenate(cg.ctm.inverted())
        cg.scaleBy(x: CGFloat(pixelsWide) / size.width, y: CGFloat(pixelsHigh) / size.height)
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)
        // Text and images must know the context is flipped, or AppKit draws every glyph upside down.
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        if needsColour {
            appearance.performAsCurrentDrawingAppearance { draw(content, spec: spec, size: size, colour: true) }
        } else {
            draw(content, spec: spec, size: size, colour: false)
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = !needsColour
        return image
    }

    /// Colour only for a tinted cell or for attention in a cell that allows it.
    static func needsColour(_ content: StatusContent) -> Bool {
        content.cells.contains { cell in
            switch cell.options.colour {
            case .monochrome: false
            case .tint: true
            case .attention:
                cell.needsAttention || (cell.style == .level && cell.resource == nil
                                        && (content.health == .notice || content.health == .critical))
            }
        }
    }

    /// Template images carry only alpha; colour images use the menu bar's text colours.
    struct Palette {
        var primary: NSColor
        var secondary: NSColor
        var tertiary: NSColor
        var fill: NSColor
        var stroke: NSColor
        var colour: Bool

        static let template = Palette(primary: NSColor(white: 0, alpha: 1), secondary: NSColor(white: 0, alpha: 0.7),
                                      tertiary: NSColor(white: 0, alpha: 0.5), fill: NSColor(white: 0, alpha: 0.1),
                                      stroke: NSColor(white: 0, alpha: 0.12), colour: false)
        @MainActor static var colour: Palette {
            Palette(primary: .labelColor, secondary: .secondaryLabelColor, tertiary: .tertiaryLabelColor,
                    fill: Tokens.NSPalette.card2, stroke: Tokens.NSPalette.line, colour: true)
        }
    }

    /// The inks one cell draws with.
    struct Ink {
        var text: NSColor
        var label: NSColor
        var graphic: NSColor
        var track: NSColor
        var palette: Palette

        @MainActor static func make(_ cell: StatusContent.Cell, colour: Bool) -> Ink {
            let palette: Palette = colour ? .colour : .template
            var text = palette.primary, graphic = palette.primary, label = palette.tertiary
            let allowsColour = colour && cell.options.colour != .monochrome
            if allowsColour, cell.options.colour == .tint, let resource = cell.resource {
                graphic = Look.current.nsHue(resource)
            }
            if allowsColour, cell.needsAttention {
                let attention = cell.tone == .crit ? Tokens.NSPalette.crit : Tokens.NSPalette.warn
                text = attention; graphic = attention; label = attention.withAlphaComponent(0.8)
            }
            if cell.isUnavailable { text = palette.tertiary }
            if cell.estimated { graphic = graphic.withAlphaComponent(graphic.alphaComponent * 0.6) }
            let track = (colour ? NSColor.labelColor : NSColor.black).withAlphaComponent(0.17)
            return Ink(text: text, label: label, graphic: graphic, track: track, palette: palette)
        }
    }

    private static func draw(_ content: StatusContent, spec: StatusItemSpec, size: NSSize, colour: Bool) {
        let height = Tokens.MenuBar.height
        let box = NSRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
        let palette: Palette = colour ? .colour : .template
        func highlight(_ rect: NSRect) {
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: Tokens.MenuBar.corner, yRadius: Tokens.MenuBar.corner)
            palette.fill.setFill()
            path.fill()
            palette.stroke.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        if content.isOpen { highlight(box) }
        if spec.grouped {
            // Each open module's cells, out to half the gap on either side.
            let reach = max(min(spec.gap / 2, 3), 1)
            for module in content.openModules {
                guard let span = spec.span(of: module) else { continue }
                let minX = max(span.lowerBound - reach - (span.lowerBound <= spec.padding + 0.5 ? spec.padding - reach : 0), 0)
                let maxX = min(span.upperBound + reach, size.width)
                highlight(NSRect(x: minX, y: box.minY, width: maxX - minX, height: height))
            }
        }
        var x = spec.padding
        for (index, width) in spec.widths.enumerated() where index < content.cells.count {
            let rect = NSRect(x: x + spec.cellPadding, y: box.minY, width: max(width - 2 * spec.cellPadding, 0), height: height)
            var cell = content.cells[index]
            let cellSpec = spec.cells.indices.contains(index) ? spec.cells[index] : CellSpec(.pressure)
            StatusItemMetrics.dress(&cell, metric: cellSpec.metric, labels: spec.labelMode)
            drawCell(cell, spec: cellSpec, content: content, in: rect, coreCount: spec.coreCount, colour: colour)
            x += width + spec.gap
        }
    }

    // MARK: Fonts and text

    private static var valueFonts: [NSFontDescriptor.SystemDesign: NSFont] = [:]

    /// 12 pt semibold tabular digits in the chosen figure design, and 10 pt medium labels.
    static var valueFont: NSFont { figureFont(size: 12, weight: .semibold) }
    static var labelFont: NSFont { .systemFont(ofSize: 10, weight: .medium) }
    /// The two small lines of the split style.
    static var splitFont: NSFont { figureFont(size: 9.5, weight: .semibold) }
    static var splitUnitFont: NSFont { .systemFont(ofSize: 8, weight: .medium) }

    static func figureFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let design = Look.current.nsFontDesign
        if size == 12, weight == .semibold, let hit = valueFonts[design] { return hit }
        let base = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let font = base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        if size == 12, weight == .semibold { valueFonts[design] = font }
        return font
    }

    static func width(of text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    static func splitWidth(_ value: String, unit: String) -> CGFloat {
        width(of: value, font: splitFont) + (unit.isEmpty ? 0 : 1.5 + width(of: unit, font: splitUnitFont))
    }

    /// Gaps inside a cell: between label and value, and between value and unit.
    static let labelGap: CGFloat = 3
    static let unitGap: CGFloat = 2

    /// A label drawn as a symbol: 10 pt, in this square.
    static let iconWidth: CGFloat = 12

    /// The width a value cell needs with its label, value and unit all drawn.
    static func cellWidth(_ cell: StatusContent.Cell) -> CGFloat {
        var total = cell.value.isEmpty ? 0 : width(of: cell.value, font: valueFont)
        let label = StatusItemMetrics.labelWidth(cell)
        if label > 0 { total += label + (cell.value.isEmpty ? 0 : labelGap) }
        if !cell.unit.isEmpty { total += unitGap + width(of: cell.unit, font: labelFont) }
        return total
    }

    private static func baseline(_ rect: NSRect) -> CGFloat { rect.midY + valueFont.capHeight / 2 }

    private static func drawRun(_ string: String, font: NSFont, color: NSColor, x: inout CGFloat, baseline: CGFloat) {
        let text = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        text.draw(at: NSPoint(x: x, y: baseline - font.ascender))
        x += text.size().width
    }

    /// Value and unit right-aligned at `maxX`.
    private static func drawNumber(_ cell: StatusContent.Cell, maxX: CGFloat, baseline: CGFloat, ink: Ink) {
        guard !cell.value.isEmpty else { return }
        var w = width(of: cell.value, font: valueFont)
        if !cell.unit.isEmpty { w += unitGap + width(of: cell.unit, font: labelFont) }
        var x = maxX - w
        drawRun(cell.value, font: valueFont, color: ink.text, x: &x, baseline: baseline)
        if !cell.unit.isEmpty { x += unitGap; drawRun(cell.unit, font: labelFont, color: ink.palette.tertiary, x: &x, baseline: baseline) }
    }

    // MARK: Cells

    private static var icons: [String: NSImage] = [:]

    /// Whether this macOS has the SF Symbol, so a cell never reserves a slot it cannot fill.
    static func hasSymbol(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        if icons[name] != nil { return true }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }

    /// The label as text, or its symbol; false when the cell has neither.
    private static func drawLabel(_ cell: StatusContent.Cell, ink: Ink, x: inout CGFloat, rect: NSRect, baseline: CGFloat) -> Bool {
        if !cell.icon.isEmpty {
            let symbol: NSImage? = icons[cell.icon] ?? {
                let made = NSImage(systemSymbolName: cell.icon, accessibilityDescription: nil)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
                icons[cell.icon] = made
                return made
            }()
            if let symbol {
                let size = symbol.size
                let scale = min(iconWidth / max(size.width, 1), 13 / max(size.height, 1), 1)
                let w = size.width * scale, h = size.height * scale
                let target = NSRect(x: x + (iconWidth - w) / 2, y: rect.midY - h / 2, width: w, height: h)
                // Tinted through the label ink: draw the symbol as a mask, then fill it.
                if let cg = NSGraphicsContext.current?.cgContext,
                   let mask = symbol.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    cg.saveGState()
                    // The context is flipped; images draw upright only when flipped back locally.
                    cg.translateBy(x: 0, y: target.maxY + target.minY)
                    cg.scaleBy(x: 1, y: -1)
                    cg.clip(to: target, mask: mask)
                    cg.setFillColor(ink.label.cgColor)
                    cg.fill(target)
                    cg.restoreGState()
                }
            }
            x += iconWidth
            return true
        }
        guard !cell.label.isEmpty else { return false }
        drawRun(cell.label, font: labelFont, color: ink.label, x: &x, baseline: baseline)
        return true
    }

    private static func drawCell(_ cell: StatusContent.Cell, spec: CellSpec, content: StatusContent, in rect: NSRect, coreCount: Int, colour: Bool) {
        let ink = Ink.make(cell, colour: colour)
        let base = baseline(rect)
        if cell.style == .value {
            // Label, value and unit as one run, right-aligned in the cell's fixed width.
            var x = rect.maxX - cellWidth(cell)
            if drawLabel(cell, ink: ink, x: &x, rect: rect, baseline: base) {
                if !cell.value.isEmpty { x += labelGap }
            }
            drawNumber(cell, maxX: rect.maxX, baseline: base, ink: ink)
            return
        }
        var x = rect.minX
        if drawLabel(cell, ink: ink, x: &x, rect: rect, baseline: base) {
            x += StatusItemMetrics.innerGap
        }
        let graphicWidth = StatusItemMetrics.graphicWidth(spec, coreCount: coreCount)
        let graphic = NSRect(x: x, y: rect.minY, width: graphicWidth, height: rect.height)
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.saveGState()
        switch cell.style {
        case .graph: drawGraph(cell, in: graphic, ink: ink, cg: cg)
        case .bars: spec.metric == .cpu ? drawCores(cell, coreCount: coreCount, in: graphic, ink: ink, cg: cg) : drawLevelBar(cell, in: graphic, ink: ink, cg: cg)
        case .ring: drawRing(cell, in: graphic, ink: ink, cg: cg)
        case .segments: spec.metric == .memory ? drawComposition(cell, in: graphic, ink: ink, cg: cg) : drawBattery(cell, in: graphic, ink: ink, cg: cg)
        case .level: drawLevel(cell, content: content, in: graphic, ink: ink, colour: colour)
        case .dot: drawDot(cell, in: graphic, ink: ink, cg: cg)
        case .split, .value: break
        }
        cg.restoreGState()
        if cell.style == .split {
            drawSplit(cell, in: NSRect(x: x, y: rect.minY, width: rect.maxX - x, height: rect.height), ink: ink)
        } else {
            drawNumber(cell, maxX: rect.maxX, baseline: base, ink: ink)
        }
    }

    // MARK: Styles

    /// The last minute as an area, line, bar or step graph (the app's graph style), right-aligned
    /// so it fills from the right as samples arrive. A mirrored graph puts the lower series under a centre line.
    private static func drawGraph(_ cell: StatusContent.Cell, in rect: NSRect, ink: Ink, cg: CGContext) {
        let frame = NSRect(x: rect.minX, y: rect.midY - 8, width: rect.width, height: 16)
        cg.setFillColor(ink.track.withAlphaComponent(ink.track.alphaComponent * 0.55).cgColor)
        cg.addPath(CGPath(roundedRect: frame, cornerWidth: 3, cornerHeight: 3, transform: nil))
        cg.fillPath()
        let inset = frame.insetBy(dx: 1.5, dy: 1.5)
        if cell.lower.isEmpty {
            series(cell.series, in: inset, upward: true, ink: ink, cg: cg)
        } else {
            let top = NSRect(x: inset.minX, y: inset.minY, width: inset.width, height: inset.height / 2)
            let bottom = NSRect(x: inset.minX, y: inset.midY, width: inset.width, height: inset.height / 2)
            series(cell.series, in: top, upward: true, ink: ink, cg: cg)
            series(cell.lower, in: bottom, upward: false, ink: ink, cg: cg)
            cg.setFillColor(ink.track.cgColor)
            cg.fill(CGRect(x: inset.minX, y: inset.midY - 0.25, width: inset.width, height: 0.5))
        }
    }

    private static func series(_ values: [Int?], in rect: NSRect, upward: Bool, ink: Ink, cg: CGContext) {
        guard !values.isEmpty else { return }
        let slots = MenuBarHistory.length
        let step = rect.width / CGFloat(slots - 1)
        let offset = CGFloat(slots - min(values.count, slots)) * step
        let steps = CGFloat(StatusContent.Cell.seriesSteps)
        func y(_ v: Int) -> CGFloat {
            let f = CGFloat(v) / steps
            return upward ? rect.maxY - f * rect.height : rect.minY + f * rect.height
        }
        let base = upward ? rect.maxY : rect.minY
        let style = Look.current.graph
        if style == .bars {
            // One bar per two samples, so bars stay at least a pixel apart at 1x.
            cg.setFillColor(ink.graphic.cgColor)
            var i = 0
            while i < values.count {
                let pair = values[i..<min(i + 2, values.count)].compactMap { $0 }
                if let v = pair.max() {
                    let x = rect.minX + offset + CGFloat(i) * step
                    let top = y(v)
                    cg.fill(CGRect(x: x, y: min(top, base), width: max(step * 2 - 0.6, 0.6), height: max(abs(base - top), 0.6)))
                }
                i += 2
            }
            return
        }
        // Runs of available samples; a gap is never bridged.
        var runs: [[CGPoint]] = [], current: [CGPoint] = []
        for (i, value) in values.enumerated() {
            let x = rect.minX + offset + CGFloat(i) * step
            if let value {
                if style == .step, let last = current.last { current.append(CGPoint(x: x, y: last.y)) }
                current.append(CGPoint(x: x, y: y(value)))
            } else if !current.isEmpty { runs.append(current); current = [] }
        }
        if !current.isEmpty { runs.append(current) }
        for run in runs {
            if style != .line, run.count > 1 {
                let area = CGMutablePath()
                area.addLines(between: run)
                area.addLine(to: CGPoint(x: run[run.count - 1].x, y: base))
                area.addLine(to: CGPoint(x: run[0].x, y: base))
                area.closeSubpath()
                cg.setFillColor(ink.graphic.withAlphaComponent(ink.graphic.alphaComponent * (style == .step ? 0.28 : 0.38)).cgColor)
                cg.addPath(area)
                cg.fillPath()
            }
            cg.setStrokeColor(ink.graphic.cgColor)
            cg.setLineWidth(1.2)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)
            if run.count == 1 {
                cg.fillEllipse(in: CGRect(x: run[0].x - 0.7, y: run[0].y - 0.7, width: 1.4, height: 1.4))
            } else {
                cg.addLines(between: run)
                cg.strokePath()
            }
        }
        // The newest sample, only when it is available.
        if let last = values.last, let v = last {
            let point = CGPoint(x: rect.minX + offset + CGFloat(values.count - 1) * step, y: y(v))
            cg.setFillColor(ink.graphic.cgColor)
            cg.fillEllipse(in: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3))
        }
    }

    /// One bar per core, performance cores first, a wider gap between the clusters.
    private static func drawCores(_ cell: StatusContent.Cell, coreCount: Int, in rect: NSRect, ink: Ink, cg: CGContext) {
        let count = max(coreCount, 1)
        let bars = StatusItemMetrics.coreBars(coreCount: count, compact: cell.options.compact)
        let top = rect.midY - 7, height: CGFloat = 14
        var x = rect.minX
        for i in 0..<count {
            if i == cell.split, i > 0 { x += bars.clusterGap }
            let bar = CGRect(x: x, y: top, width: bars.width, height: height)
            cg.setFillColor(ink.track.cgColor)
            cg.addPath(CGPath(roundedRect: bar, cornerWidth: min(1, bars.width / 2), cornerHeight: min(1, bars.width / 2), transform: nil))
            cg.fillPath()
            if i < cell.parts.count, cell.parts[i] > 0 {
                let h = max(1, height * CGFloat(cell.parts[i]) / CGFloat(StatusContent.Cell.seriesSteps))
                cg.setFillColor(ink.graphic.cgColor)
                cg.addPath(CGPath(roundedRect: CGRect(x: x, y: top + height - h, width: bars.width, height: h),
                                  cornerWidth: min(1, bars.width / 2), cornerHeight: min(1, min(1, h / 2)), transform: nil))
                cg.fillPath()
            }
            x += bars.width + bars.gap
        }
    }

    private static func fraction(_ cell: StatusContent.Cell) -> CGFloat? {
        cell.level.map { CGFloat($0) / CGFloat(StatusContent.Cell.levelSteps) }
    }

    /// A horizontal capsule filled to the level.
    private static func drawLevelBar(_ cell: StatusContent.Cell, in rect: NSRect, ink: Ink, cg: CGContext) {
        let track = CGRect(x: rect.minX, y: rect.midY - 3, width: rect.width, height: 6)
        cg.setFillColor(ink.track.cgColor)
        cg.addPath(CGPath(roundedRect: track, cornerWidth: 3, cornerHeight: 3, transform: nil))
        cg.fillPath()
        guard let f = fraction(cell), f > 0 else { return }
        let fill = CGRect(x: track.minX, y: track.minY, width: max(track.height, track.width * f), height: track.height)
        cg.setFillColor(ink.graphic.cgColor)
        cg.addPath(CGPath(roundedRect: fill, cornerWidth: 3, cornerHeight: 3, transform: nil))
        cg.fillPath()
    }

    /// A small ring filled clockwise from the top, round caps; a bolt inside while charging.
    private static func drawRing(_ cell: StatusContent.Cell, in rect: NSRect, ink: Ink, cg: CGContext) {
        let line: CGFloat = cell.options.compact ? 2 : 2.3
        let radius = (rect.width - line) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        cg.setLineWidth(line)
        cg.setStrokeColor(ink.track.cgColor)
        cg.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        cg.strokePath()
        if let f = fraction(cell), f > 0 {
            cg.setLineCap(.round)
            cg.setStrokeColor(ink.graphic.cgColor)
            // y points down here, so increasing angles run clockwise on screen.
            cg.addArc(center: center, radius: radius, startAngle: -.pi / 2, endAngle: -.pi / 2 + .pi * 2 * min(f, 0.999), clockwise: false)
            cg.strokePath()
        }
        if cell.charging { drawBolt(center: center, height: radius * 1.25, color: ink.graphic, cg: cg) }
    }

    /// Memory's composition as a pill of five parts: app, wired, compressed, cached, free.
    private static func drawComposition(_ cell: StatusContent.Cell, in rect: NSRect, ink: Ink, cg: CGContext) {
        let pill = CGRect(x: rect.minX, y: rect.midY - 4, width: rect.width, height: 8)
        let shape = CGPath(roundedRect: pill, cornerWidth: 4, cornerHeight: 4, transform: nil)
        cg.setFillColor(ink.track.cgColor)
        cg.addPath(shape)
        cg.fillPath()
        let total = CGFloat(cell.parts.reduce(0, +))
        guard total > 0 else { return }
        cg.addPath(shape)
        cg.clip()
        let alphas: [CGFloat] = [1, 0.74, 0.5, 0.3, 0]
        var x = pill.minX
        for (i, part) in cell.parts.enumerated() where part > 0 {
            let w = pill.width * CGFloat(part) / total
            if alphas[min(i, alphas.count - 1)] > 0 {
                cg.setFillColor(ink.graphic.withAlphaComponent(ink.graphic.alphaComponent * alphas[min(i, alphas.count - 1)]).cgColor)
                cg.fill(CGRect(x: x, y: pill.minY, width: max(w - 1, 0.5), height: pill.height))
            }
            x += w
        }
    }

    /// A battery outline filled to its level, with a bolt while charging.
    private static func drawBattery(_ cell: StatusContent.Cell, in rect: NSRect, ink: Ink, cg: CGContext) {
        let body = CGRect(x: rect.minX + 0.5, y: rect.midY - 5.5, width: rect.width - 3, height: 11)
        cg.setStrokeColor(ink.graphic.withAlphaComponent(ink.graphic.alphaComponent * 0.55).cgColor)
        cg.setLineWidth(1)
        cg.addPath(CGPath(roundedRect: body, cornerWidth: 3, cornerHeight: 3, transform: nil))
        cg.strokePath()
        cg.setFillColor(ink.graphic.withAlphaComponent(ink.graphic.alphaComponent * 0.55).cgColor)
        cg.addPath(CGPath(roundedRect: CGRect(x: body.maxX + 0.8, y: rect.midY - 2, width: 1.6, height: 4), cornerWidth: 0.8, cornerHeight: 0.8, transform: nil))
        cg.fillPath()
        let inner = body.insetBy(dx: 2, dy: 2)
        if let f = fraction(cell), f > 0 {
            cg.setFillColor(ink.graphic.cgColor)
            cg.addPath(CGPath(roundedRect: CGRect(x: inner.minX, y: inner.minY, width: max(1.5, inner.width * f), height: inner.height),
                              cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
            cg.fillPath()
        }
        if cell.charging {
            let center = CGPoint(x: body.midX, y: body.midY)
            // Cut the bolt out of the fill, then draw it, so it reads on any level.
            cg.setBlendMode(.clear)
            cg.addPath(boltPath(center: center, height: 10))
            cg.setLineWidth(2)
            cg.setLineJoin(.round)
            cg.strokePath()
            cg.setBlendMode(.normal)
            drawBolt(center: center, height: 10, color: ink.text, cg: cg)
        }
    }

    private static func boltPath(center: CGPoint, height: CGFloat) -> CGPath {
        let h = height, w = height * 0.62
        let p = CGMutablePath()
        p.move(to: CGPoint(x: center.x + w * 0.12, y: center.y - h / 2))
        p.addLine(to: CGPoint(x: center.x - w / 2, y: center.y + h * 0.08))
        p.addLine(to: CGPoint(x: center.x - w * 0.02, y: center.y + h * 0.08))
        p.addLine(to: CGPoint(x: center.x - w * 0.12, y: center.y + h / 2))
        p.addLine(to: CGPoint(x: center.x + w / 2, y: center.y - h * 0.08))
        p.addLine(to: CGPoint(x: center.x + w * 0.02, y: center.y - h * 0.08))
        p.closeSubpath()
        return p
    }

    private static func drawBolt(center: CGPoint, height: CGFloat, color: NSColor, cg: CGContext) {
        cg.setFillColor(color.cgColor)
        cg.addPath(boltPath(center: center, height: height))
        cg.fillPath()
    }

    /// One state mark: a ring whose fill steps with the level; amber when it needs a look,
    /// a red triangle when critical; hollow when unavailable.
    private static func drawDot(_ cell: StatusContent.Cell, in rect: NSRect, ink: Ink, cg: CGContext) {
        let r: CGFloat = cell.options.compact ? 3.2 : 3.6
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let circle = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        switch cell.tone {
        case .crit:
            cg.setFillColor(ink.graphic.cgColor)
            cg.move(to: CGPoint(x: center.x, y: center.y - r - 0.6))
            cg.addLine(to: CGPoint(x: center.x + r + 0.6, y: center.y + r * 0.85))
            cg.addLine(to: CGPoint(x: center.x - r - 0.6, y: center.y + r * 0.85))
            cg.closePath()
            cg.fillPath()
        case .warn:
            cg.setFillColor(ink.graphic.cgColor)
            cg.fillEllipse(in: circle)
        case .unavailable:
            cg.setStrokeColor(ink.track.cgColor)
            cg.setLineWidth(1.1)
            cg.strokeEllipse(in: circle.insetBy(dx: 0.55, dy: 0.55))
        case .normal:
            cg.setStrokeColor(ink.graphic.cgColor)
            cg.setLineWidth(1.1)
            cg.strokeEllipse(in: circle.insetBy(dx: 0.55, dy: 0.55))
            let f = fraction(cell) ?? 0
            let step = f >= 0.75 ? 1.0 : f >= 0.5 ? 0.66 : f >= 0.25 ? 0.36 : 0.0
            if step > 0 {
                cg.setFillColor(ink.graphic.withAlphaComponent(ink.graphic.alphaComponent * step).cgColor)
                cg.fillEllipse(in: circle.insetBy(dx: 1.6, dy: 1.6))
            }
        }
    }

    /// Download over upload as two small lines, right-aligned.
    private static func drawSplit(_ cell: StatusContent.Cell, in rect: NSRect, ink: Ink) {
        let font = splitFont, unitFont = splitUnitFont
        for (line, (value, unit)) in [(cell.value, cell.unit), (cell.second, cell.secondUnit)].enumerated() {
            guard !value.isEmpty else { continue }
            let baseline = rect.minY + (line == 0 ? 9.5 : 18.5)
            var x = rect.maxX - splitWidth(value, unit: unit)
            drawRun(value, font: font, color: ink.text, x: &x, baseline: baseline)
            if !unit.isEmpty { x += 1.5; drawRun(unit, font: unitFont, color: ink.palette.tertiary, x: &x, baseline: baseline) }
        }
    }

    /// The glyph as a gauge: for the combined item its liquid follows overall pressure; for a
    /// module it follows that module's figure.
    private static func drawLevel(_ cell: StatusContent.Cell, content: StatusContent, in rect: NSRect, ink: Ink, colour: Bool) {
        var glyph = content
        if cell.resource != nil {
            glyph.health = .calm
            let f = Double(cell.level ?? 0) / Double(StatusContent.Cell.levelSteps)
            glyph.level = cell.level == nil ? 1 : GlyphLevel.step(f)
            glyph.wave = GlyphLevel.wave(f < 0.08 ? 0 : (f < 0.4 ? 1 : 2))
        }
        let side: CGFloat = cell.options.compact ? 13 : 14
        var palette = ink.palette
        palette.primary = ink.graphic
        if cell.resource == nil, cell.options.colour == .monochrome { palette.colour = false }
        drawGlyph(glyph, in: NSRect(x: rect.minX + (rect.width - side) / 2, y: rect.midY - side / 2, width: side, height: side), palette: palette)
    }

    /// The Sightglass glyph as a gauge (DESIGN.md 15.1): a ring whose liquid line sits at
    /// the machine's overall pressure, with a wave that grows livelier under load.
    static func drawGlyph(_ content: StatusContent, in rect: NSRect, palette: Palette) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let ink = palette.primary.cgColor
        context.saveGState()
        context.setLineWidth(Tokens.MenuBar.glyphStroke * rect.width / 14)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let s = rect.width / 24
        let health = content.health
        switch health {
        case .paused:
            context.setStrokeColor(palette.tertiary.cgColor)
            context.setLineDash(phase: 0, lengths: [3 * s, 3.2 * s])
            context.addPath(GlyphGeometry.ring(in: rect))
            context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
            context.move(to: CGPoint(x: rect.minX + 10 * s, y: rect.minY + 9 * s)); context.addLine(to: CGPoint(x: rect.minX + 10 * s, y: rect.minY + 15 * s))
            context.move(to: CGPoint(x: rect.minX + 14 * s, y: rect.minY + 9 * s)); context.addLine(to: CGPoint(x: rect.minX + 14 * s, y: rect.minY + 15 * s))
            context.strokePath()
        case .calm, .notice, .critical:
            context.setStrokeColor(ink)
            context.addPath(GlyphGeometry.ring(in: rect))
            context.strokePath()
            // Liquid: clip to the inside of the ring and fill below the wave.
            let liquid = GlyphGeometry.liquid(in: rect, level: Double(content.level) / Double(GlyphLevel.steps), wave: content.wave)
            context.saveGState()
            context.addPath(GlyphGeometry.inner(in: rect))
            context.clip()
            context.setFillColor(palette.primary.withAlphaComponent(palette.primary.alphaComponent * (palette.colour ? 0.35 : 0.4)).cgColor)
            context.addPath(liquid.fill)
            context.fillPath()
            context.restoreGState()
            context.addPath(liquid.line)
            context.strokePath()
            if health != .calm {
                // The status mark keeps a 1 pt gap from the ring so it reads at 14 pt.
                let dot = CGRect(x: rect.minX + 16 * s, y: rect.minY + 3 * s, width: 6 * s, height: 6 * s)
                context.setBlendMode(.clear)
                context.fillEllipse(in: dot.insetBy(dx: -1.5 * s, dy: -1.5 * s))
                context.setBlendMode(.normal)
                let mark: CGColor = palette.colour ? (health == .notice ? Tokens.NSPalette.warn.cgColor : Tokens.NSPalette.crit.cgColor) : ink
                context.setFillColor(mark)
                if health == .notice {
                    context.fillEllipse(in: dot.insetBy(dx: -0.4 * s, dy: -0.4 * s))
                } else {
                    context.move(to: CGPoint(x: rect.minX + 19 * s, y: rect.minY + 2 * s))
                    context.addLine(to: CGPoint(x: rect.minX + 22.6 * s, y: rect.minY + 8.4 * s))
                    context.addLine(to: CGPoint(x: rect.minX + 15.4 * s, y: rect.minY + 8.4 * s))
                    context.closePath()
                    context.fillPath()
                }
            }
        }
        context.restoreGState()
    }
}
