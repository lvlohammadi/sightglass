import AppKit
import SightglassEngine

/// What one menu bar item draws. Built on the main actor from the latest snapshot.
struct StatusContent: Equatable {
    struct Cell: Equatable {
        enum Tone: Equatable { case normal, warn, crit, unavailable }
        var label: String
        var value: String
        /// A unit drawn after the value in label style ("MB/s"), dropped first when space runs out.
        var unit: String = ""
        var tone: Tone = .normal
    }

    var health: Health
    var cells: [Cell]
    var isOpen: Bool
    /// The living glyph (DESIGN.md 15.1): liquid level 0...1 and wave liveliness 0...2,
    /// both quantised so the item redraws only when they visibly change.
    var level: Int = 2
    var wave: Int = 0
}

/// What the living glyph shows, derived from one snapshot. Pure, so it is tested.
public enum GlyphLevel {
    /// Steps of the liquid line; the item is redrawn only when the step changes.
    public static let steps = 8

    /// Overall pressure: the highest of CPU use, memory pressure and thermal state, each 0...1.
    public static func pressure(cpu: Double?, memory: MemoryPressure?, thermal: ThermalPressure?) -> Double {
        let memoryScore: Double = switch memory {
        case .normal: 0.25
        case .warning: 0.7
        case .critical: 1
        case nil: 0
        }
        let thermalScore: Double = switch thermal {
        case .nominal: 0
        case .fair: 0.4
        case .serious: 0.75
        case .critical: 1
        case nil: 0
        }
        let cpuScore = min(max(cpu ?? 0, 0), 1)
        return max(cpuScore, memoryScore, thermalScore)
    }

    /// The pressure as a step from 1 to `steps`; never 0, so an idle Mac still shows liquid.
    public static func step(_ pressure: Double) -> Int {
        let clamped = min(max(pressure.isFinite ? pressure : 0, 0), 1)
        return max(1, min(steps, Int((clamped * Double(steps)).rounded(.up))))
    }

    /// Wave liveliness from CPU activity: 0 flat, 1 gentle, 2 lively.
    public static func wave(cpu: Double?) -> Int {
        guard let cpu, cpu.isFinite else { return 0 }
        if cpu < 0.08 { return 0 }
        return cpu < 0.4 ? 1 : 2
    }
}

/// Draws a menu bar item with a fixed width: the glyph, then fixed columns of
/// right-aligned tabular digits. A longer value shortens its unit, never the column,
/// so the item never moves its neighbours.
///
/// The item is rasterised once per change and given to the status bar button as an
/// image. macOS copies every status item into replicas (one per menu bar); drawing a
/// view there cost about 8 ms per update through Core Animation, a bitmap is a copy.
/// The image is a template, so macOS tints it for each menu bar's appearance; only
/// while a value needs attention is it drawn in colour. Measured in docs/overhead.md.
@MainActor
enum StatusItemRenderer {
    enum Layout: Equatable {
        /// The combined item: glyph plus one column per value, each sized for its worst case.
        case combined(columns: [CGFloat])
        /// A module's own item: a 10 pt label and a value, sized for the widest value it can show.
        case module(width: CGFloat)
        /// The combined item's crowded-menu-bar form: the glyph alone.
        case glyph
    }

    static func image(_ content: StatusContent, layout: Layout, width: CGFloat, appearance: NSAppearance, scale: CGFloat) -> NSImage {
        let needsColour = content.health == .notice || content.health == .critical
            || content.cells.contains { $0.tone == .warn || $0.tone == .crit }
        let size = NSSize(width: width, height: Tokens.MenuBar.height)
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
        let palette: Palette = needsColour ? .colour : .template
        if needsColour {
            appearance.performAsCurrentDrawingAppearance { draw(content, layout: layout, size: size, palette: palette) }
        } else {
            draw(content, layout: layout, size: size, palette: palette)
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = !needsColour
        return image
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

    private static func draw(_ content: StatusContent, layout: Layout, size: NSSize, palette: Palette) {
        let height = Tokens.MenuBar.height
        let box = NSRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)

        if content.isOpen {
            let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: Tokens.MenuBar.corner, yRadius: Tokens.MenuBar.corner)
            palette.fill.setFill()
            path.fill()
            palette.stroke.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        switch layout {
        case .combined(let columns):
            drawGlyph(content, in: NSRect(x: Tokens.MenuBar.padding + 1, y: box.midY - 7, width: 14, height: 14), palette: palette)
            var x: CGFloat = Tokens.MenuBar.padding + Tokens.MenuBar.glyphColumn + Tokens.MenuBar.gap
            for (index, width) in columns.enumerated() where index < content.cells.count {
                drawCell(content.cells[index], in: NSRect(x: x, y: box.minY, width: width, height: height), palette: palette)
                x += width + Tokens.MenuBar.gap
            }
        case .module:
            if let cell = content.cells.first {
                drawCell(cell, in: box.insetBy(dx: Tokens.MenuBar.modulePadding, dy: 0), palette: palette)
            }
        case .glyph:
            drawGlyph(content, in: NSRect(x: (size.width - 14) / 2, y: box.midY - 7, width: 14, height: 14), palette: palette)
        }
    }

    /// 12 pt semibold tabular digits and 10 pt medium labels, as `MenuBar.dc.html` specifies.
    static var valueFont: NSFont { .monospacedDigitSystemFont(ofSize: 12, weight: .semibold) }
    static var labelFont: NSFont { .systemFont(ofSize: 10, weight: .medium) }

    static func width(of text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// Gaps inside a cell: between label and value, and between value and unit.
    static let labelGap: CGFloat = 3
    static let unitGap: CGFloat = 2

    /// The width a cell needs with its label, value and unit all drawn.
    static func cellWidth(_ cell: StatusContent.Cell) -> CGFloat {
        var total = width(of: cell.value, font: valueFont)
        if !cell.label.isEmpty { total += width(of: cell.label, font: labelFont) + labelGap }
        if !cell.unit.isEmpty { total += unitGap + width(of: cell.unit, font: labelFont) }
        return total
    }

    private static func color(_ tone: StatusContent.Cell.Tone, _ palette: Palette) -> NSColor {
        switch tone {
        case .normal: palette.primary
        case .warn: palette.colour ? Tokens.NSPalette.warn : palette.primary
        case .crit: palette.colour ? Tokens.NSPalette.crit : palette.primary
        case .unavailable: palette.tertiary
        }
    }

    /// Label, value and unit as one run, right-aligned in its column. Columns are sized
    /// for their worst case (`StatusItemMetrics`), so nothing is ever dropped to fit.
    private static func drawCell(_ cell: StatusContent.Cell, in rect: NSRect, palette: Palette) {
        let attention = palette.colour && (cell.tone == .warn || cell.tone == .crit)
        let labelColor: NSColor = attention ? color(cell.tone, palette).withAlphaComponent(0.8) : palette.tertiary
        let label = NSAttributedString(string: cell.label, attributes: [.font: labelFont, .foregroundColor: labelColor])
        let value = NSAttributedString(string: cell.value, attributes: [.font: valueFont, .foregroundColor: color(cell.tone, palette)])
        let unit = NSAttributedString(string: cell.unit, attributes: [.font: labelFont, .foregroundColor: palette.tertiary])

        var x = rect.maxX - cellWidth(cell)
        let baseline = rect.midY + valueFont.capHeight / 2
        func draw(_ text: NSAttributedString, font: NSFont) {
            text.draw(at: NSPoint(x: x, y: baseline - font.ascender))
            x += text.size().width
        }
        if !cell.label.isEmpty { draw(label, font: labelFont); x += labelGap }
        draw(value, font: valueFont)
        if !cell.unit.isEmpty { x += unitGap; draw(unit, font: labelFont) }
    }

    /// The Sightglass glyph as a gauge (DESIGN.md 15.1): a ring whose liquid line sits at
    /// the machine's overall pressure, with a wave that grows livelier under load.
    private static func drawGlyph(_ content: StatusContent, in rect: NSRect, palette: Palette) {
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
            context.setFillColor(palette.primary.withAlphaComponent(palette.colour ? 0.35 : 0.4).cgColor)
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
                if health == .notice {
                    context.setFillColor(Tokens.NSPalette.warn.cgColor)
                    context.fillEllipse(in: dot.insetBy(dx: -0.4 * s, dy: -0.4 * s))
                } else {
                    context.setFillColor(Tokens.NSPalette.crit.cgColor)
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
