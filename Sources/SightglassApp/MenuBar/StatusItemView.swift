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
final class StatusItemView: NSView {
    enum Layout: Equatable {
        /// The combined item: glyph plus three columns of 40, 40 and 58 pt (188 pt in all).
        case combined
        /// A module's own item: a 10 pt label and a value, sized for the widest value it can show.
        case module(width: CGFloat)
    }

    var layout: Layout = .combined { didSet { needsDisplay = true } }
    /// Redrawn only when what it shows changes. The design asks for a 180 ms cross-fade;
    /// the menu bar draws status items from cached snapshots, where a layer fade does not
    /// show but still costs redraws, so values change in place (PRD §9: the budget wins).
    var content = StatusContent(health: .calm, cells: [], isOpen: false) {
        didSet { if content != oldValue { needsDisplay = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    /// Clicks go to the status bar button underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var allowsVibrancy: Bool { true }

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

    override func draw(_ dirtyRect: NSRect) {
        let height = Tokens.MenuBar.height
        let box = NSRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)

        if content.isOpen {
            let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: Tokens.MenuBar.corner, yRadius: Tokens.MenuBar.corner)
            Tokens.NSPalette.card2.setFill()
            path.fill()
            Tokens.NSPalette.line.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        switch layout {
        case .combined:
            drawGlyph(in: NSRect(x: 8 + 1, y: box.midY - 7, width: 14, height: 14))
            let columns: [CGFloat] = [Tokens.MenuBar.valueColumn, Tokens.MenuBar.valueColumn, Tokens.MenuBar.rateColumn]
            var x: CGFloat = 8 + Tokens.MenuBar.glyphColumn + Tokens.MenuBar.gap
            for (index, width) in columns.enumerated() where index < content.cells.count {
                drawCell(content.cells[index], in: NSRect(x: x, y: box.minY, width: width, height: height), alignRight: true)
                x += width + Tokens.MenuBar.gap
            }
        case .module:
            if let cell = content.cells.first {
                drawCell(cell, in: box.insetBy(dx: 7, dy: 0), alignRight: true)
            }
        }
    }

    private func color(_ tone: StatusContent.Cell.Tone) -> NSColor {
        switch tone {
        case .normal: .labelColor
        case .warn: Tokens.NSPalette.warn
        case .crit: Tokens.NSPalette.crit
        case .unavailable: .tertiaryLabelColor
        }
    }

    /// Label, value and unit as one run, right-aligned in its column.
    private func drawCell(_ cell: StatusContent.Cell, in rect: NSRect, alignRight: Bool) {
        let labelColor: NSColor = cell.tone == .warn || cell.tone == .crit ? color(cell.tone).withAlphaComponent(0.8) : .tertiaryLabelColor
        let label = NSAttributedString(string: cell.label, attributes: [.font: Self.labelFont, .foregroundColor: labelColor])
        let value = NSAttributedString(string: cell.value, attributes: [.font: Self.valueFont, .foregroundColor: color(cell.tone)])
        let unit = NSAttributedString(string: cell.unit, attributes: [.font: Self.labelFont, .foregroundColor: NSColor.tertiaryLabelColor])

        let labelGap: CGFloat = cell.label.isEmpty ? 0 : 3
        let unitGap: CGFloat = 2
        var total = label.size().width + labelGap + value.size().width
        var showUnit = !cell.unit.isEmpty
        if showUnit, total + unitGap + unit.size().width > rect.width { showUnit = false }
        if showUnit { total += unitGap + unit.size().width }
        var showLabel = !cell.label.isEmpty
        if total > rect.width, showLabel { total -= label.size().width + labelGap; showLabel = false }

        var x = alignRight ? rect.maxX - total : rect.minX
        let baseline = rect.midY + Self.valueFont.capHeight / 2
        func draw(_ text: NSAttributedString, font: NSFont) {
            text.draw(at: NSPoint(x: x, y: baseline - font.ascender))
            x += text.size().width
        }
        if showLabel { draw(label, font: Self.labelFont); x += labelGap }
        draw(value, font: Self.valueFont)
        if showUnit { x += unitGap; draw(unit, font: Self.labelFont) }
    }

    private func drawGlyph(in rect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let ink = NSColor.labelColor.cgColor
        context.saveGState()
        // 1.75 pt at 14 pt, as the design specifies.
        context.setLineWidth(Tokens.MenuBar.glyphStroke * rect.width / 14)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let s = rect.width / 24
        switch content.health {
        case .paused:
            context.setStrokeColor(NSColor.tertiaryLabelColor.cgColor)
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
            if content.health != .calm {
                // The status mark keeps a 1 pt gap from the ring so it reads at 14 pt.
                let dot = CGRect(x: rect.minX + 16 * s, y: rect.minY + 3 * s, width: 6 * s, height: 6 * s)
                context.setBlendMode(.clear)
                context.fillEllipse(in: dot.insetBy(dx: -1.5 * s, dy: -1.5 * s))
                context.setBlendMode(.normal)
                if content.health == .notice {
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
