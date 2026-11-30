import SightglassEngine
import SwiftUI

/// An arc of a circle from `start` to `end` as fractions of a turn, measured clockwise from
/// the top. A shape, so it costs no GPU memory (see `SeriesLine`).
struct ArcShape: Shape {
    var start: Double
    var end: Double
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2 - inset
        var path = Path()
        guard end > start else { return path }
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: radius,
                    startAngle: .degrees(start * 360 - 90), endAngle: .degrees(end * 360 - 90), clockwise: false)
        return path
    }
}

/// Where a fraction of a turn sits on a circle, clockwise from the top.
func pointOnCircle(_ turn: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
    let angle = (turn * 360 - 90) * .pi / 180
    return CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
}

/// A 270° gauge for a hero figure (DESIGN.md 16.3): the arc opens at the bottom, its stroke
/// brightens along the arc, a small tick marks the last hour's peak, and the content sits inside.
struct ArcGauge<Content: View>: View {
    /// 0...1, or nil when unavailable (an empty track, never a zero arc).
    var value: Double?
    var peak: Double? = nil
    var color: Color
    var lineWidth: CGFloat = 8
    var estimated = false
    @ViewBuilder var content: Content

    /// The arc runs from 7:30 to 4:30 on a clock face.
    static var startTurn: Double { 0.625 }
    static var sweep: Double { 0.75 }

    var body: some View {
        ZStack {
            ArcShape(start: Self.startTurn, end: Self.startTurn + Self.sweep, inset: lineWidth / 2)
                .stroke(Tokens.Palette.card2, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            if let value {
                let f = min(max(value, 0), 1)
                ArcShape(start: Self.startTurn, end: Self.startTurn + Self.sweep * max(f, 0.004), inset: lineWidth / 2)
                    .stroke(AngularGradient(colors: [color.opacity(0.35), color], center: .center,
                                            startAngle: .degrees(Self.startTurn * 360 - 90),
                                            endAngle: .degrees((Self.startTurn + Self.sweep) * 360 - 90)),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .opacity(estimated ? 0.6 : 1)
                // A soft glow under the head of the arc.
                ArcDot(turn: Self.startTurn + Self.sweep * f, inset: lineWidth / 2, radius: lineWidth * 0.95)
                    .fill(color.opacity(0.28))
                if let peak {
                    ArcTick(turn: Self.startTurn + Self.sweep * min(max(peak, 0), 1), inner: lineWidth + 1, outer: 0.8)
                        .stroke(Tokens.Palette.text2, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                }
            }
            content
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A dot centred on the arc's line at a turn.
struct ArcDot: Shape {
    var turn: Double
    var inset: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2 - inset
        let p = pointOnCircle(turn, center: CGPoint(x: rect.midX, y: rect.midY), radius: r)
        return Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
    }
}

/// A short radial tick across the arc at a turn: `inner` and `outer` are insets from the edge.
struct ArcTick: Shape {
    var turn: Double
    var inner: CGFloat
    var outer: CGFloat

    func path(in rect: CGRect) -> Path {
        let half = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.move(to: pointOnCircle(turn, center: c, radius: half - inner))
        p.addLine(to: pointOnCircle(turn, center: c, radius: half - outer))
        return p
    }
}

/// A full ring filled clockwise from the top, with the arc's gradient and round caps.
struct RingGauge<Content: View>: View {
    var value: Double?
    var color: Color
    var lineWidth: CGFloat = 5
    var estimated = false
    /// A brighter band that steps around the ring (charging); nil hides it.
    var band: Double? = nil
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(Tokens.Palette.card2, lineWidth: lineWidth)
            if let value {
                let f = min(max(value, 0), 1)
                // Small rings (overview cards) are a flat stroke: a gradient there is invisible
                // at 24 pt and costs a layer on every one-second update.
                if lineWidth < 5 {
                    ArcShape(start: 0, end: max(f, 0.004), inset: lineWidth / 2)
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .opacity(estimated ? 0.6 : 1)
                } else {
                    ArcShape(start: 0, end: max(f, 0.004), inset: lineWidth / 2)
                        .stroke(AngularGradient(colors: [color.opacity(0.45), color], center: .center,
                                                startAngle: .degrees(-90), endAngle: .degrees(270)),
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .opacity(estimated ? 0.6 : 1)
                }
                if let band, f > 0.06 {
                    let start = band * f
                    ArcShape(start: max(start - 0.05, 0), end: min(start + 0.03, f), inset: lineWidth / 2)
                        .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: lineWidth * 0.5, lineCap: .round))
                        .blendMode(.plusLighter)
                }
            }
            content
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

extension RingGauge where Content == EmptyView {
    init(value: Double?, color: Color, lineWidth: CGFloat = 5, estimated: Bool = false) {
        self.init(value: value, color: color, lineWidth: lineWidth, estimated: estimated) { EmptyView() }
    }
}

/// One part of a composition ring.
struct RingPart: Identifiable {
    var id: String { name }
    var name: String
    var fraction: Double
    var color: Color
}

/// A ring cut into parts that add up to the whole, with 1.5° gaps between them; the rest of
/// the ring (free) is the track. Used for memory (DESIGN.md 16.3).
struct SegmentedRing<Content: View>: View {
    var parts: [RingPart]
    var lineWidth: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(Tokens.Palette.card2, lineWidth: lineWidth)
            let gap = 0.004
            ForEach(Array(Self.spans(parts).enumerated()), id: \.offset) { i, span in
                if span.end - span.start > gap * 2 {
                    ArcShape(start: span.start + gap, end: span.end - gap, inset: lineWidth / 2)
                        .stroke(parts[i].color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                }
            }
            content
        }
        .aspectRatio(1, contentMode: .fit)
    }

    /// Start and end of each part as fractions of a turn; the parts never exceed one turn.
    static func spans(_ parts: [RingPart]) -> [(start: Double, end: Double)] {
        var at = 0.0
        return parts.map { part in
            let f = min(max(part.fraction, 0), 1 - at)
            defer { at += f }
            return (at, at + f)
        }
    }
}
