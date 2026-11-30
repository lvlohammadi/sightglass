import AppKit
import SwiftUI

/// What the menu bar glyph is saying.
enum Health: Equatable {
    case calm
    case notice
    case critical
    case paused
}

/// The Sightglass mark: a ring with a liquid line, in a 24-unit box as drawn
/// in the design (`circle r 8.5`, wave `M4 13.5c2.7-2.2 5.3-2.2 8 0s5.3 2.2 8 0`).
enum GlyphGeometry {
    static func ring(in rect: CGRect) -> CGPath {
        let s = rect.width / 24
        return CGPath(ellipseIn: CGRect(x: rect.minX + 3.5 * s, y: rect.minY + 3.5 * s, width: 17 * s, height: 17 * s), transform: nil)
    }

    /// The inside of the ring, concentric, for clipping the liquid.
    static func inner(in rect: CGRect) -> CGPath {
        let s = rect.width / 24
        return CGPath(ellipseIn: CGRect(x: rect.minX + 4.6 * s, y: rect.minY + 4.6 * s, width: 14.8 * s, height: 14.8 * s), transform: nil)
    }

    /// The liquid at a level from 0 (empty) to 1 (full), in a y-down space. `wave` is 0
    /// (flat), 1 (gentle) or 2 (lively). Returns the surface line and the body to fill.
    static func liquid(in rect: CGRect, level: Double, wave: Int) -> (line: CGPath, fill: CGPath) {
        let s = rect.width / 24
        // Keep the surface inside the ring so it always reads as a line, never a point.
        let clamped = min(max(level, 0.12), 0.9)
        let y = 20.5 - clamped * 17               // 20.5 is the bottom of the ring, 3.5 the top
        let dy = y - 12
        let half = max(2, (8.5 * 8.5 - dy * dy).squareRoot() - 0.6)
        let amplitude = [0.0, 1.1, 2.2][min(max(wave, 0), 2)]
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        let left = 12 - half, right = 12 + half, mid = 12.0
        let line = CGMutablePath()
        line.move(to: p(left, y))
        line.addCurve(to: p(mid, y), control1: p(left + half * 0.34, y - amplitude), control2: p(mid - half * 0.34, y - amplitude))
        line.addCurve(to: p(right, y), control1: p(mid + half * 0.34, y + amplitude), control2: p(right - half * 0.34, y + amplitude))
        let fill = CGMutablePath()
        fill.addPath(line)
        fill.addLine(to: p(right + 2, 22))
        fill.addLine(to: p(left - 2, 22))
        fill.closeSubpath()
        return (line, fill)
    }

    /// The wave, in a coordinate space whose y axis points down (SwiftUI).
    static func wave(in rect: CGRect, flipped: Bool) -> CGPath {
        let s = rect.width / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: flipped ? rect.minY + y * s : rect.maxY - y * s)
        }
        let path = CGMutablePath()
        path.move(to: p(4, 13.5))
        path.addCurve(to: p(12, 13.5), control1: p(6.7, 11.3), control2: p(9.3, 11.3))
        path.addCurve(to: p(20, 13.5), control1: p(14.7, 15.7), control2: p(17.3, 15.7))
        return path
    }
}

/// A path from the glyph geometry, scaled to the shape's rectangle.
private struct GlyphPart: Shape {
    var make: @Sendable (CGRect) -> CGPath
    func path(in rect: CGRect) -> Path { Path(make(rect)) }
}

/// The glyph in SwiftUI, drawn with shapes (no Canvas, see `SeriesLine`). `level` is the
/// liquid level 0...1 and `wave` its liveliness 0...2, as in the menu bar item.
struct GlyphView: View {
    var health: Health = .calm
    var size: CGFloat = 16
    var color: Color = Tokens.Palette.text1
    var level: Double = 0.41
    var wave: Int = 1
    /// Settles once when it appears (a panel opening): the liquid starts 1.5 pt high and comes
    /// to rest. The glyph never moves continuously (DESIGN.md, "The Sightglass glyph").
    var settles = false

    @State private var settled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let stroke = StrokeStyle(lineWidth: max(1.2, 1.6 * size / 16), lineCap: .round, lineJoin: .round)
        let s = size / 24
        let level = level, wave = wave
        let lift: CGFloat = settles && !settled && !reduceMotion && !isSnapshot ? -1.5 * s : 0
        ZStack {
            if health == .paused {
                GlyphPart { GlyphGeometry.ring(in: $0) }
                    .stroke(color, style: StrokeStyle(lineWidth: stroke.lineWidth, dash: [3 * s, 3.2 * s]))
                Path { p in
                    p.move(to: CGPoint(x: 10 * s, y: 9 * s)); p.addLine(to: CGPoint(x: 10 * s, y: 15 * s))
                    p.move(to: CGPoint(x: 14 * s, y: 9 * s)); p.addLine(to: CGPoint(x: 14 * s, y: 15 * s))
                }
                .stroke(color, style: stroke)
            } else {
                GlyphPart { GlyphGeometry.liquid(in: $0, level: level, wave: wave).fill }
                    .fill(color.opacity(0.22))
                    .offset(y: lift)
                    .clipShape(GlyphPart { GlyphGeometry.inner(in: $0) })
                GlyphPart { GlyphGeometry.liquid(in: $0, level: level, wave: wave).line }.stroke(color, style: stroke)
                    .offset(y: lift)
                GlyphPart { GlyphGeometry.ring(in: $0) }.stroke(color, style: stroke)
                if health == .notice {
                    Circle().fill(Tokens.Palette.warn)
                        .frame(width: 6.8 * s, height: 6.8 * s)
                        .position(x: 19 * s, y: 6 * s)
                } else if health == .critical {
                    Path { p in
                        p.move(to: CGPoint(x: 19 * s, y: 2 * s))
                        p.addLine(to: CGPoint(x: 22.6 * s, y: 8.4 * s))
                        p.addLine(to: CGPoint(x: 15.4 * s, y: 8.4 * s))
                        p.closeSubpath()
                    }
                    .fill(Tokens.Palette.crit)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear {
            guard settles, !settled else { return }
            withAnimation(.spring(duration: 0.7, bounce: 0.4)) { settled = true }
        }
    }
}
