import SwiftUI

/// A live line graph drawn with Canvas: a 1.6 pt line over a faint fill.
///
/// `nil` values are samples that were unavailable. They leave a gap; they are
/// never drawn as zero. The graph has a fixed number of slots and fills from
/// the right, so it does not stretch while history builds up.
struct Sparkline: View {
    var values: [Double?]
    var color: Color
    /// Value at the top of the graph. Nil scales to the data.
    var ceiling: Double? = 1
    var slots: Int = 60
    var lineWidth: CGFloat = 1.6
    var fillOpacity: Double = 0.16

    var body: some View {
        Canvas { context, size in
            let shown = Array(values.suffix(slots))
            guard size.width > 0, size.height > 0, shown.count > 1 else { return }
            let top = ceiling ?? max(shown.compactMap { $0 }.max() ?? 1, 1e-9) * 1.15
            let step = size.width / CGFloat(max(slots - 1, 1))
            let offset = CGFloat(slots - shown.count) * step
            let inset: CGFloat = 2

            func point(_ index: Int, _ value: Double) -> CGPoint {
                let y = size.height - inset - CGFloat(min(max(value / top, 0), 1)) * (size.height - inset * 2)
                return CGPoint(x: offset + CGFloat(index) * step, y: y)
            }

            // Split into runs of consecutive available samples.
            var runs: [[CGPoint]] = []
            var current: [CGPoint] = []
            for (i, value) in shown.enumerated() {
                if let value, value.isFinite {
                    current.append(point(i, value))
                } else if !current.isEmpty {
                    runs.append(current); current = []
                }
            }
            if !current.isEmpty { runs.append(current) }

            for run in runs {
                guard let first = run.first, let last = run.last else { continue }
                if run.count == 1 {
                    context.fill(Path(ellipseIn: CGRect(x: first.x - 1, y: first.y - 1, width: 2, height: 2)), with: .color(color))
                    continue
                }
                var line = Path()
                line.addLines(run)
                var area = line
                area.addLine(to: CGPoint(x: last.x, y: size.height))
                area.addLine(to: CGPoint(x: first.x, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .color(color.opacity(fillOpacity)))
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Two series stacked: the lower one (system) is drawn more solid on top of the total.
struct StackedAreaGraph: View {
    var total: [Double?]
    var lower: [Double?]
    var color: Color
    var slots: Int = 120
    var gridLines: Int = 3

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            for i in 1...max(gridLines, 1) {
                let y = size.height * CGFloat(i) / CGFloat(gridLines + 1)
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(grid, with: .color(Tokens.Palette.line), lineWidth: 1)
            }
            let step = size.width / CGFloat(max(slots - 1, 1))
            func runs(_ series: [Double?]) -> [[CGPoint]] {
                let shown = Array(series.suffix(slots))
                let offset = CGFloat(slots - shown.count) * step
                var all: [[CGPoint]] = [], current: [CGPoint] = []
                for (i, value) in shown.enumerated() {
                    if let value, value.isFinite {
                        let y = size.height - 2 - CGFloat(min(max(value, 0), 1)) * (size.height - 4)
                        current.append(CGPoint(x: offset + CGFloat(i) * step, y: y))
                    } else if !current.isEmpty { all.append(current); current = [] }
                }
                if !current.isEmpty { all.append(current) }
                return all
            }
            func area(_ run: [CGPoint]) -> Path {
                var p = Path()
                p.addLines(run)
                p.addLine(to: CGPoint(x: run[run.count - 1].x, y: size.height))
                p.addLine(to: CGPoint(x: run[0].x, y: size.height))
                p.closeSubpath()
                return p
            }
            for run in runs(total) where run.count > 1 {
                context.fill(area(run), with: .color(color.opacity(0.18)))
            }
            for run in runs(lower) where run.count > 1 {
                context.fill(area(run), with: .color(color.opacity(0.42)))
            }
            for run in runs(total) where run.count > 1 {
                var line = Path()
                line.addLines(run)
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
