import SightglassEngine
import SwiftUI

// MARK: Core map

/// Cores as rounded cells grouped by cluster, performance first (DESIGN.md 16.3). Each cell
/// fills from the bottom to its load, the fill growing more opaque with load; a thin line under
/// each cluster stands for its frequency, dashed where the chip does not report it.
struct CoreMap: View {
    var cores: [CoreUsage]
    var performanceFrequency: Reading<Double>
    var efficiencyFrequency: Reading<Double>
    var height: CGFloat = 38

    static let cellGap: CGFloat = 3
    static let clusterGap: CGFloat = 12

    /// One row of equal flexible cells and a wider gap between the clusters. No geometry
    /// readers and no per-cell extras: this redraws every second. Each cluster's frequency is
    /// a thin line under it only when the chip reports one (the engine does not read it yet).
    var body: some View {
        let p = cores.filter { $0.kind == .performance }, e = cores.filter { $0.kind == .efficiency }
        let h = height * Look.current.graphScale
        HStack(spacing: Self.cellGap) {
            ForEach(p) { core in cell(core, color: Tokens.Palette.cpu, height: h).frame(maxWidth: .infinity) }
            if !p.isEmpty, !e.isEmpty { Color.clear.frame(width: Self.clusterGap - 2 * Self.cellGap) }
            ForEach(e) { core in cell(core, color: Tokens.Palette.memory, height: h).frame(maxWidth: .infinity) }
        }
        .frame(height: h)
        .overlay(alignment: .bottom) {
            if performanceFrequency.isAvailable || efficiencyFrequency.isAvailable {
                HStack(spacing: Self.clusterGap) {
                    if !p.isEmpty { FrequencyLine(frequency: performanceFrequency, color: Tokens.Palette.cpu).frame(height: 2) }
                    if !e.isEmpty { FrequencyLine(frequency: efficiencyFrequency, color: Tokens.Palette.memory).frame(height: 2) }
                }
                .offset(y: 6)
            }
        }
        .padding(.bottom, performanceFrequency.isAvailable || efficiencyFrequency.isAvailable ? 7 : 0)
    }

    /// A track and a fill whose height and opacity follow the load: two flat layers.
    private func cell(_ core: CoreUsage, color: Color, height: CGFloat) -> some View {
        let load = core.usage.value.map { min(max($0, 0), 1) }
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Tokens.Palette.card2)
            if let load {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(color.opacity(0.45 + 0.55 * load))
                    .frame(height: max(3, height * load))
            }
        }
        .frame(height: height)
        .help("\(core.kind == .performance ? "Performance" : "Efficiency") core \(core.label(among: cores)): \(Shown.percent(core.usage).inline)")
        .accessibilityElement()
        .accessibilityLabel("\(core.kind == .performance ? "Performance" : "Efficiency") core \(core.label(among: cores))")
        .accessibilityValue(Shown.percent(core.usage).spoken())
    }
}

/// A cluster's frequency as a thin line: solid in the cluster hue when reported, dashed when not.
private struct FrequencyLine: View {
    var frequency: Reading<Double>
    var color: Color

    var body: some View {
        if frequency.isAvailable {
            Capsule().fill(color.opacity(0.8))
        } else {
            HorizontalLine().stroke(Tokens.Palette.text3.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [2, 3]))
        }
    }
}

private struct HorizontalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + 1, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.midY))
        return p
    }
}

// MARK: Glass tank

/// A horizontal sight glass for one volume (DESIGN.md 16.3): the liquid is used space, a
/// lighter band is purgeable space, and a bright meniscus marks the level. `tilt` (from the
/// sample count) leans the meniscus one step per sample; it is 0 under Reduce Motion.
struct GlassTank: View {
    var used: Double
    var purgeable: Double
    var color: Color
    var tilt: Double = 0
    var height: CGFloat = 22
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let h = height * Look.current.graphScale
        GeometryReader { proxy in
            let inner = CGRect(x: 2, y: 2, width: proxy.size.width - 4, height: h - 4)
            let u = min(max(used, 0), 1), pg = min(max(purgeable, 0), 1 - u)
            let edge = inner.minX + inner.width * u
            ZStack(alignment: .topLeading) {
                // The glass.
                Capsule().fill(Tokens.Palette.card)
                // Graduations, as on a real sight glass.
                Path { p in
                    for t in [0.25, 0.5, 0.75] {
                        let x = inner.minX + inner.width * t
                        p.move(to: CGPoint(x: x, y: inner.maxY - 4)); p.addLine(to: CGPoint(x: x, y: inner.maxY))
                    }
                }
                .stroke(Tokens.Palette.line2, lineWidth: 1)
                Group {
                    // Purgeable: a lighter band beyond the liquid.
                    Rectangle().fill(color.opacity(0.28))
                        .frame(width: inner.width * pg, height: inner.height)
                        .offset(x: edge, y: inner.minY)
                    // The liquid, shaded darker at the bottom like a column of fluid.
                    Rectangle()
                        .fill(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                        .frame(width: max(inner.width * u, 0), height: inner.height)
                        .offset(x: inner.minX, y: inner.minY)
                    if u > 0.01 {
                        Meniscus(x: edge, tilt: tilt, top: inner.minY, bottom: inner.maxY)
                            .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        Meniscus(x: edge, tilt: tilt, top: inner.minY, bottom: inner.maxY)
                            .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).opacity(0.35)
                    }
                }
                .clipShape(Capsule().inset(by: 2))
                // A highlight along the top of the glass.
                Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0)], startPoint: .top, endPoint: .center))
                    .padding(.horizontal, 6).padding(.top, 2.5)
                    .frame(height: h / 2)
                Capsule().strokeBorder(Tokens.Palette.line2, lineWidth: 1)
            }
        }
        .frame(height: h)
        // The liquid, the band and the meniscus are placed by x from the left edge, so the tank
        // is laid out left to right and mirrored whole: right to left it fills from the right.
        .environment(\.layoutDirection, .leftToRight)
        .scaleEffect(x: layoutDirection == .rightToLeft ? -1 : 1, y: 1)
        .accessibilityHidden(true)
    }
}

/// The liquid's edge: a slight bow, leaning with `tilt` (−1...1).
private struct Meniscus: Shape {
    var x: CGFloat
    var tilt: Double
    var top: CGFloat
    var bottom: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let lean = CGFloat(tilt) * 1.6
        p.move(to: CGPoint(x: x + lean, y: top))
        p.addQuadCurve(to: CGPoint(x: x - lean, y: bottom), control: CGPoint(x: x + 2.2, y: (top + bottom) / 2))
        return p
    }
}

// MARK: Heat strip

/// A temperature on a cool-to-hot gradient from 20 °C to 100 °C, with a marker at the
/// reading (DESIGN.md 16.3). The track beyond the marker is dimmed; 60 °C and above fills the marker.
struct HeatStrip: View {
    var celsius: Double?
    @Environment(\.layoutDirection) private var layoutDirection

    static let low = 20.0, high = 100.0

    static func fraction(_ c: Double) -> Double { min(max((c - low) / (high - low), 0), 1) }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let f = celsius.map(Self.fraction)
            let gradient = LinearGradient(colors: [Tokens.Palette.memory, Tokens.Palette.disk, Tokens.Palette.power, Tokens.Palette.crit],
                                          startPoint: .leading, endPoint: .trailing)
            ZStack(alignment: .leading) {
                Capsule().fill(gradient).opacity(0.22)
                if let f {
                    Capsule().fill(gradient)
                        .mask(alignment: .leading) { Rectangle().frame(width: max(w * f, 6)) }
                    let hot = (celsius ?? 0) >= 60
                    Circle()
                        .fill(hot ? Tokens.Palette.text1 : Tokens.Palette.surface)
                        .overlay(Circle().strokeBorder(Tokens.Palette.text1, lineWidth: 1.5))
                        .frame(width: 10, height: 10)
                        .offset(x: min(max(w * f - 5, 0), w - 10))
                }
            }
            .frame(height: 10)
            .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
        // The marker is placed by x from the left edge, so the strip is laid out left to right
        // and mirrored whole: right to left it runs cool to hot from the right.
        .environment(\.layoutDirection, .leftToRight)
        .scaleEffect(x: layoutDirection == .rightToLeft ? -1 : 1, y: 1)
        .accessibilityHidden(true)
    }
}

// MARK: Owner trend and micro-bars

/// An owner's last minute as a small area on a 60 s axis ending at its newest point, on its
/// own scale (the row's figure gives the size; the trend gives the shape).
struct MiniTrend: View {
    var points: [OwnerTrends.Point]
    var color: Color

    var body: some View {
        let values = Self.slots(points)
        ZStack {
            SeriesArea(values: values, slots: values.count, ceiling: nil)
                .fill(color.opacity(0.18))
            SeriesLine(values: values, slots: values.count, ceiling: nil)
                .stroke(color, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
        .opacity(values.compactMap { $0 }.count >= 2 ? 1 : 0)
        .accessibilityHidden(true)
    }

    /// Thirty 2-second slots ending at the newest point; a slot with no sample is a gap,
    /// held from the previous sample when sweeps are 5 s apart.
    static func slots(_ points: [OwnerTrends.Point]) -> [Double?] {
        guard let last = points.last?.time else { return [] }
        var slots = [Double?](repeating: nil, count: 30)
        for point in points {
            let age = last.timeIntervalSince(point.time)
            let index = 29 - Int((age / 2).rounded())
            if (0..<30).contains(index) { slots[index] = point.value }
        }
        // Hold short holes between sweeps (up to 4 s) so a 5 s cadence still reads as one line;
        // a longer stretch without a sweep stays a gap. Render runs stall the main thread between
        // images, which is not a gap in the data, so they hold every hole.
        let limit = RenderPrefill.isRendering ? Int.max : 2
        var held: Double? = nil, run = 0
        for i in slots.indices {
            if let v = slots[i] { held = v; run = 0 } else if held != nil, run < limit { slots[i] = held; run += 1 }
        }
        if let first = slots.firstIndex(where: { $0 != nil }) { for i in 0..<first { slots[i] = nil } }
        return slots
    }
}

/// Download over upload as two thin bars on a shared scale.
struct DualMicroBars: View {
    var down: Double?
    var up: Double?
    var scale: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            bar(down, Tokens.Palette.network)
            bar(up, Tokens.Palette.text2)
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private func bar(_ value: Double?, _ color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Tokens.Palette.card2)
                if let value, scale > 0 {
                    Capsule().fill(LinearGradient(colors: [color.opacity(0.6), color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(3, proxy.size.width * min(value / scale, 1)))
                }
            }
        }
        .frame(height: 3)
    }
}

/// A share bar with a gradient that brightens toward its end (DESIGN.md 16.3). Shapes, no
/// geometry reader: owner rows and the CPU figures redraw every second.
struct ShareBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 4

    var body: some View {
        let f = max(0, min(1, fraction.isFinite ? fraction : 0))
        ZStack {
            Capsule().fill(Tokens.Palette.card2)
            if f > 0 {
                LeadingBar(fraction: f, minimum: height)
                    .fill(LinearGradient(colors: [color.opacity(0.45), color], startPoint: .leading, endPoint: .trailing))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A capsule from the leading edge to a fraction of the width.
struct LeadingBar: Shape {
    var fraction: Double
    var minimum: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let w = max(minimum, rect.width * CGFloat(fraction))
        return Path(roundedRect: CGRect(x: rect.minX, y: rect.minY, width: min(w, rect.width), height: rect.height),
                    cornerRadius: rect.height / 2, style: .continuous)
    }
}
