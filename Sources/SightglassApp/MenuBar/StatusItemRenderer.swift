import AppKit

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
        /// The combined item: glyph plus three columns of 40, 40 and 58 pt (188 pt in all).
        case combined
        /// A module's own item: a 10 pt label and a value, sized for the widest value it can show.
        case module(width: CGFloat)
        /// The combined item's crowded-menu-bar form: the health glyph alone, 32 pt.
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
        case .combined:
            drawGlyph(content.health, in: NSRect(x: 8 + 1, y: box.midY - 7, width: 14, height: 14), palette: palette)
            let columns: [CGFloat] = [Tokens.MenuBar.valueColumn, Tokens.MenuBar.valueColumn, Tokens.MenuBar.rateColumn]
            var x: CGFloat = 8 + Tokens.MenuBar.glyphColumn + Tokens.MenuBar.gap
            for (index, width) in columns.enumerated() where index < content.cells.count {
                drawCell(content.cells[index], in: NSRect(x: x, y: box.minY, width: width, height: height), palette: palette)
                x += width + Tokens.MenuBar.gap
            }
        case .module:
            if let cell = content.cells.first {
                drawCell(cell, in: box.insetBy(dx: 7, dy: 0), palette: palette)
            }
        case .glyph:
            drawGlyph(content.health, in: NSRect(x: (size.width - 14) / 2, y: box.midY - 7, width: 14, height: 14), palette: palette)
        }
    }

    /// 12 pt semibold tabular digits and 10 pt medium labels, as `MenuBar.dc.html` specifies.
    static var valueFont: NSFont { .monospacedDigitSystemFont(ofSize: 12, weight: .semibold) }
    static var labelFont: NSFont { .systemFont(ofSize: 10, weight: .medium) }

    static func width(of text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// The width of a module item: padding, label, gap, and the widest value it can show.
    static func moduleWidth(label: String, widestValue: String) -> CGFloat {
        (7 + width(of: label, font: labelFont) + 4 + width(of: widestValue, font: valueFont) + 7).rounded(.up)
    }

    private static func color(_ tone: StatusContent.Cell.Tone, _ palette: Palette) -> NSColor {
        switch tone {
        case .normal: palette.primary
        case .warn: palette.colour ? Tokens.NSPalette.warn : palette.primary
        case .crit: palette.colour ? Tokens.NSPalette.crit : palette.primary
        case .unavailable: palette.tertiary
        }
    }

    /// Label, value and unit as one run, right-aligned in its column.
    private static func drawCell(_ cell: StatusContent.Cell, in rect: NSRect, palette: Palette) {
        let alignRight = true
        let attention = palette.colour && (cell.tone == .warn || cell.tone == .crit)
        let labelColor: NSColor = attention ? color(cell.tone, palette).withAlphaComponent(0.8) : palette.tertiary
        let label = NSAttributedString(string: cell.label, attributes: [.font: labelFont, .foregroundColor: labelColor])
        let value = NSAttributedString(string: cell.value, attributes: [.font: valueFont, .foregroundColor: color(cell.tone, palette)])
        let unit = NSAttributedString(string: cell.unit, attributes: [.font: labelFont, .foregroundColor: palette.tertiary])

        let labelGap: CGFloat = cell.label.isEmpty ? 0 : 3
        let unitGap: CGFloat = 2
        var total = label.size().width + labelGap + value.size().width
        var showUnit = !cell.unit.isEmpty
        if showUnit, total + unitGap + unit.size().width > rect.width { showUnit = false }
        if showUnit { total += unitGap + unit.size().width }
        var showLabel = !cell.label.isEmpty
        if total > rect.width, showLabel { total -= label.size().width + labelGap; showLabel = false }

        var x = alignRight ? rect.maxX - total : rect.minX
        let baseline = rect.midY + valueFont.capHeight / 2
        func draw(_ text: NSAttributedString, font: NSFont) {
            text.draw(at: NSPoint(x: x, y: baseline - font.ascender))
            x += text.size().width
        }
        if showLabel { draw(label, font: labelFont); x += labelGap }
        draw(value, font: valueFont)
        if showUnit { x += unitGap; draw(unit, font: labelFont) }
    }

    private static func drawGlyph(_ health: Health, in rect: NSRect, palette: Palette) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let ink = palette.primary.cgColor
        context.saveGState()
        // 1.75 pt at 14 pt, as the design specifies.
        context.setLineWidth(Tokens.MenuBar.glyphStroke * rect.width / 14)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let s = rect.width / 24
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
            context.addPath(GlyphGeometry.wave(in: rect, flipped: true))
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
