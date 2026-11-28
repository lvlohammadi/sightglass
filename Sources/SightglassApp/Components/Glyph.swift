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

struct GlyphView: View {
    var health: Health = .calm
    var size: CGFloat = 16
    var color: Color = Tokens.Palette.text1

    var body: some View {
        Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            let stroke = StrokeStyle(lineWidth: max(1.2, 1.6 * canvasSize.width / 16), lineCap: .round, lineJoin: .round)
            switch health {
            case .paused:
                var dashed = stroke
                dashed.dash = [3 * canvasSize.width / 24, 3.2 * canvasSize.width / 24]
                context.stroke(Path(GlyphGeometry.ring(in: rect)), with: .color(color), style: dashed)
                let s = canvasSize.width / 24
                var bars = Path()
                bars.move(to: CGPoint(x: 10 * s, y: 9 * s)); bars.addLine(to: CGPoint(x: 10 * s, y: 15 * s))
                bars.move(to: CGPoint(x: 14 * s, y: 9 * s)); bars.addLine(to: CGPoint(x: 14 * s, y: 15 * s))
                context.stroke(bars, with: .color(color), style: stroke)
            case .calm, .notice, .critical:
                context.stroke(Path(GlyphGeometry.ring(in: rect)), with: .color(color), style: stroke)
                context.stroke(Path(GlyphGeometry.wave(in: rect, flipped: true)), with: .color(color), style: stroke)
                if health != .calm {
                    let s = canvasSize.width / 24
                    let dot = CGRect(x: 16 * s, y: 3 * s, width: 6 * s, height: 6 * s)
                    context.blendMode = .clear
                    context.fill(Path(ellipseIn: dot.insetBy(dx: -1.2 * s, dy: -1.2 * s)), with: .color(.black))
                    context.blendMode = .normal
                    if health == .notice {
                        context.fill(Path(ellipseIn: dot), with: .color(Tokens.Palette.warn))
                    } else {
                        var triangle = Path()
                        triangle.move(to: CGPoint(x: 19 * s, y: 2.4 * s))
                        triangle.addLine(to: CGPoint(x: 22.4 * s, y: 8 * s))
                        triangle.addLine(to: CGPoint(x: 15.6 * s, y: 8 * s))
                        triangle.closeSubpath()
                        context.fill(triangle, with: .color(Tokens.Palette.crit))
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
