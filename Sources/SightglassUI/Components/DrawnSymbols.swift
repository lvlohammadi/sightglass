import SightglassEngine
import SwiftUI

/// Symbols SF Symbols does not have, drawn on the glyph's 24-unit grid with its stroke
/// (DESIGN.md 5 and 16.3): worktree, container, agent and port. Shapes, so they scale and
/// cost nothing to keep.
enum DrawnSymbol: String, CaseIterable, Sendable {
    case worktree, container, agent, port

    var title: String { rawValue.capitalized }

    /// The outline in a 24 × 24 box scaled to `rect`, y down.
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * s, oy = rect.midY - 12 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: ox + (x - r) * s, y: oy + (y - r) * s, width: 2 * r * s, height: 2 * r * s) }
        var path = Path()
        switch self {
        case .worktree:
            // A trunk with one branch leaving and its own tip: two worktrees of one repository.
            path.addEllipse(in: circle(7, 5.5, 2.3))
            path.addEllipse(in: circle(7, 18.5, 2.3))
            path.addEllipse(in: circle(17, 8.5, 2.3))
            path.move(to: p(7, 7.8)); path.addLine(to: p(7, 16.2))
            path.move(to: p(17, 10.8))
            path.addCurve(to: p(7.6, 16.4), control1: p(17, 14.5), control2: p(10.5, 13.6))
        case .container:
            // An isometric box.
            path.move(to: p(12, 3.2)); path.addLine(to: p(20, 7.6)); path.addLine(to: p(20, 16.4))
            path.addLine(to: p(12, 20.8)); path.addLine(to: p(4, 16.4)); path.addLine(to: p(4, 7.6)); path.closeSubpath()
            path.move(to: p(4, 7.6)); path.addLine(to: p(12, 12)); path.addLine(to: p(20, 7.6))
            path.move(to: p(12, 12)); path.addLine(to: p(12, 20.8))
        case .agent:
            // A four-point spark with a small companion: something working on its own.
            path.move(to: p(11, 3.5))
            path.addQuadCurve(to: p(18.5, 11), control: p(11.8, 10.2))
            path.addQuadCurve(to: p(11, 18.5), control: p(11.8, 11.8))
            path.addQuadCurve(to: p(3.5, 11), control: p(10.2, 11.8))
            path.addQuadCurve(to: p(11, 3.5), control: p(10.2, 10.2))
            path.closeSubpath()
            path.move(to: p(18.5, 15.5))
            path.addQuadCurve(to: p(21, 18), control: p(18.8, 17.7))
            path.addQuadCurve(to: p(18.5, 20.5), control: p(18.8, 18.3))
            path.addQuadCurve(to: p(16, 18), control: p(18.2, 18.3))
            path.addQuadCurve(to: p(18.5, 15.5), control: p(18.2, 17.7))
        case .port:
            // A socket: the glyph's ring with two pins and a ground.
            path.addEllipse(in: circle(12, 12, 8.5))
            path.move(to: p(9.2, 8.6)); path.addLine(to: p(9.2, 12.2))
            path.move(to: p(14.8, 8.6)); path.addLine(to: p(14.8, 12.2))
            path.move(to: p(10.4, 16)); path.addLine(to: p(13.6, 16))
        }
        return path
    }
}

/// A drawn symbol at a size, in the glyph's stroke weight.
struct DrawnSymbolView: View {
    var symbol: DrawnSymbol
    var size: CGFloat = 14
    var color: Color = Tokens.Palette.text2

    var body: some View {
        DrawnSymbolShape(symbol: symbol)
            .stroke(color, style: StrokeStyle(lineWidth: max(1.1, 1.6 * size / 16), lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct DrawnSymbolShape: Shape {
    var symbol: DrawnSymbol
    func path(in rect: CGRect) -> Path { symbol.path(in: rect) }
}

/// An SF Symbol that carries a level (battery, signal): hierarchical rendering and a
/// variable value; it bounces once when `state` changes, unless Reduce Motion is on.
struct LevelSymbol<State: Equatable>: View {
    var name: String
    var value: Double?
    var state: State
    var color: Color = Tokens.Palette.text2
    var size: CGFloat = 12
    /// Whether a change of `state` bounces the symbol. Off where the state never changes:
    /// an effect keeps the symbol on its own layer, which every update then commits.
    var bounces = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let image = Image(systemName: name, variableValue: value.map { min(max($0, 0), 1) })
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(color)
            .accessibilityHidden(true)
        if bounces, !reduceMotion {
            image.symbolEffect(.bounce, options: .nonRepeating, value: state)
        } else {
            image
        }
    }
}
