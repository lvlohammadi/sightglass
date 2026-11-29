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

    var body: some View {
        let p = cores.filter { $0.kind == .performance }, e = cores.filter { $0.kind == .efficiency }
        let h = height * Look.current.graphScale
        GeometryReader { proxy in
            // Every cell has the same width, whichever cluster it is in.
            let count = CGFloat(max(cores.count, 1))
            let gaps = CGFloat(max(cores.count - 2, 0)) * Self.cellGap + (p.isEmpty || e.isEmpty ? Self.cellGap : Self.clusterGap)
            let cell = max((proxy.size.width - gaps) / count, 4)
            HStack(alignment: .top, spacing: Self.clusterGap) {
                if !p.isEmpty { cluster("P", p, color: Tokens.Palette.cpu, frequency: performanceFrequency, cell: cell, height: h) }
                if !e.isEmpty { cluster("E", e, color: Tokens.Palette.memory, frequency: efficiencyFrequency, cell: cell, height: h) }
            }
        }
        .frame(height: h + 7)
    }

    private func cluster(_ name: String, _ members: [CoreUsage], color: Color, frequency: Reading<Double>, cell width: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: Self.cellGap) {
                ForEach(members) { core in cell(core, color: color).frame(width: width, height: height) }
            }
            FrequencyLine(frequency: frequency, color: color)
                .frame(height: 2)
                .help(frequency.value.map { String(format: "%@ cluster %.2f GHz", name == "P" ? "Performance" : "Efficiency", $0 / 1e9) }
                      ?? "Cluster frequency: \(frequency.reason ?? "not reported")")
        }
        .fixedSize()
    }

    /// One cell: a track and a fill whose height and opacity follow the load. Two flat layers,
    /// no gradient or border: eleven cells redraw every second (docs/overhead.md).
    private func cell(_ core: CoreUsage, color: Color) -> some View {
        let load = core.usage.value.map { min(max($0, 0), 1) }
        return RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Tokens.Palette.card2)
            .overlay(alignment: .bottom) {
                if let load {
                    GeometryReader { proxy in
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(color.opacity(0.45 + 0.55 * load))
                            .frame(height: max(3, proxy.size.height * load))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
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
            GeometryReader { proxy in
                Path { p in p.move(to: CGPoint(x: 1, y: 1)); p.addLine(to: CGPoint(x: proxy.size.width - 1, y: 1)) }
                    .stroke(Tokens.Palette.text3.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [2, 3]))
            }
        }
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
                .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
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
        // Fill short holes between sweeps so a 5 s cadence still reads as a line.
        var held: Double? = nil, run = 0
        for i in slots.indices {
            if let v = slots[i] { held = v; run = 0 } else if held != nil, run < 2 { slots[i] = held; run += 1 }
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

/// A share bar with a gradient that brightens toward its end (DESIGN.md 16.3).
struct ShareBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Tokens.Palette.card2)
                let f = max(0, min(1, fraction.isFinite ? fraction : 0))
                if f > 0 {
                    Capsule().fill(LinearGradient(colors: [color.opacity(0.45), color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(height, f * proxy.size.width))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
