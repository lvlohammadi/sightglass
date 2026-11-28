import SwiftUI

/// Where the points of a series fall in a rectangle. Pure, so the gap and scaling rules
/// are tested without drawing.
///
/// A graph has a fixed number of slots and fills from the right, one real sample per
/// slot, so it does not stretch while history builds up. `nil` samples (unavailable)
/// split the series into runs; a gap is never drawn as zero and never bridged.
public enum SeriesLayout {
    public static func runs(_ values: [Double?], slots: Int, ceiling: Double?, in rect: CGRect, inset: CGFloat = 2) -> [[CGPoint]] {
        let shown = Array(values.suffix(max(slots, 1)))
        guard rect.width > 0, rect.height > 0, !shown.isEmpty else { return [] }
        let top = ceiling ?? max((shown.compactMap { $0 }.max() ?? 1) * 1.15, 1e-9)
        let step = rect.width / CGFloat(max(slots - 1, 1))
        let offset = CGFloat(max(slots, 1) - shown.count) * step
        var runs: [[CGPoint]] = []
        var current: [CGPoint] = []
        for (i, value) in shown.enumerated() {
            if let value, value.isFinite {
                let fraction = CGFloat(min(max(value / top, 0), 1))
                current.append(CGPoint(x: rect.minX + offset + CGFloat(i) * step,
                                       y: rect.maxY - inset - fraction * (rect.height - inset * 2)))
            } else if !current.isEmpty {
                runs.append(current)
                current = []
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }
}

/// The line of a series. A shape, not a Canvas: a SwiftUI Canvas costs about 90 MB of GPU
/// memory per process on macOS 27, a path costs none (measured in docs/overhead.md).
struct SeriesLine: Shape {
    var values: [Double?]
    var slots: Int
    var ceiling: Double?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for run in SeriesLayout.runs(values, slots: slots, ceiling: ceiling, in: rect) {
            if run.count == 1 {
                path.addEllipse(in: CGRect(x: run[0].x - 0.8, y: run[0].y - 0.8, width: 1.6, height: 1.6))
            } else {
                path.addLines(run)
            }
        }
        return path
    }
}

/// The area under a series, closed to the bottom edge, one piece per run.
struct SeriesArea: Shape {
    var values: [Double?]
    var slots: Int
    var ceiling: Double?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for run in SeriesLayout.runs(values, slots: slots, ceiling: ceiling, in: rect) where run.count > 1 {
            path.addLines(run)
            path.addLine(to: CGPoint(x: run[run.count - 1].x, y: rect.maxY))
            path.addLine(to: CGPoint(x: run[0].x, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

/// A circle of `radius` at the newest available point, for the live dot and its halo.
struct NewestPoint: Shape {
    var values: [Double?]
    var slots: Int
    var ceiling: Double?
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        // Only when the newest sample is available: a dot on an old value would claim it is current.
        guard values.last.flatMap({ $0 }) != nil,
              let point = SeriesLayout.runs(values, slots: slots, ceiling: ceiling, in: rect).last?.last else { return Path() }
        return Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
    }
}

/// A live graph: a line with round joins over a vertical gradient fill, and a small dot
/// with a halo on the newest sample (DESIGN.md section 13).
struct Sparkline: View {
    var values: [Double?]
    var color: Color
    /// Value at the top of the graph. Nil scales to the data.
    var ceiling: Double? = 1
    var slots: Int = 60
    var lineWidth: CGFloat = 1.6
    var fillOpacity: Double = 0.3
    var showsNewest = true

    var body: some View {
        ZStack {
            if fillOpacity > 0 {
                SeriesArea(values: values, slots: slots, ceiling: ceiling)
                    .fill(LinearGradient(colors: [color.opacity(fillOpacity), color.opacity(0)], startPoint: .top, endPoint: .bottom))
            }
            SeriesLine(values: values, slots: slots, ceiling: ceiling)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            if showsNewest {
                NewestPoint(values: values, slots: slots, ceiling: ceiling, radius: 4.5).fill(color.opacity(0.22))
                NewestPoint(values: values, slots: slots, ceiling: ceiling, radius: 2).fill(color)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Three faint horizontal grid lines.
struct GridLines: Shape {
    var count = 3
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for i in 1...max(count, 1) {
            let y = rect.minY + rect.height * CGFloat(i) / CGFloat(count + 1)
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

/// Two series stacked: the lower one (system) drawn more solid under the total.
struct StackedAreaGraph: View {
    var total: [Double?]
    var lower: [Double?]
    var color: Color
    var slots: Int = 120

    var body: some View {
        ZStack {
            GridLines().stroke(Tokens.Palette.line, lineWidth: 1)
            SeriesArea(values: total, slots: slots, ceiling: 1)
                .fill(LinearGradient(colors: [color.opacity(0.3), color.opacity(0.05)], startPoint: .top, endPoint: .bottom))
            SeriesArea(values: lower, slots: slots, ceiling: 1).fill(color.opacity(0.42))
            SeriesLine(values: total, slots: slots, ceiling: 1)
                .stroke(color, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            NewestPoint(values: total, slots: slots, ceiling: 1, radius: 4.5).fill(color.opacity(0.22))
            NewestPoint(values: total, slots: slots, ceiling: 1, radius: 2).fill(color)
        }
    }
}
