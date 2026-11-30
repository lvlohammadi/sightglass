import SightglassEngine
import SwiftUI

/// A band between two cumulative series, for one layer of a stacked graph. Gaps break it.
struct BandShape: Shape {
    var lower: [Double?]
    var upper: [Double?]
    var ceiling: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let count = upper.count
        guard count > 1, ceiling > 0 else { return path }
        let step = rect.width / CGFloat(count - 1)
        func y(_ v: Double) -> CGFloat { rect.maxY - CGFloat(min(max(v / ceiling, 0), 1)) * rect.height }
        var run: [Int] = []
        func flush() {
            guard run.count > 1 else { run = []; return }
            path.move(to: CGPoint(x: CGFloat(run[0]) * step, y: y(upper[run[0]] ?? 0)))
            for i in run.dropFirst() { path.addLine(to: CGPoint(x: CGFloat(i) * step, y: y(upper[i] ?? 0))) }
            for i in run.reversed() { path.addLine(to: CGPoint(x: CGFloat(i) * step, y: y(lower[i] ?? 0))) }
            path.closeSubpath()
            run = []
        }
        for i in 0..<count {
            if upper[i] != nil { run.append(i) } else { flush() }
        }
        flush()
        return path
    }
}

/// Stacks a history window: the top owners as layers in stepped opacities of one hue,
/// "other" below them, the total as a line, with a playhead driven by the pointer.
struct HistoryGraph: View {
    var window: HistoryWindow
    var color: Color
    var ceiling: Double
    @Binding var playhead: Int?
    @Binding var pinned: Bool

    static let opacities: [Double] = [0.62, 0.45, 0.32, 0.22]

    var body: some View {
        GeometryReader { proxy in
            let stacks = cumulative()
            ZStack(alignment: .topLeading) {
                GridLines().stroke(Tokens.Palette.line, lineWidth: 1)
                // "other" sits at the bottom of the stack, the busiest owner on top.
                BandShape(lower: window.other.map { $0.map { _ in 0 } }, upper: stacks.other, ceiling: ceiling)
                    .fill(color.opacity(0.12))
                ForEach(Array(window.layers.enumerated()), id: \.offset) { i, _ in
                    BandShape(lower: i == 0 ? stacks.other : stacks.layers[i - 1], upper: stacks.layers[i], ceiling: ceiling)
                        .fill(color.opacity(Self.opacities[min(i, Self.opacities.count - 1)]))
                }
                SeriesLine(values: window.total, slots: window.buckets, ceiling: ceiling)
                    .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                if let playhead {
                    let x = proxy.size.width * CGFloat(playhead) / CGFloat(max(window.buckets - 1, 1))
                    Rectangle().fill(Tokens.Palette.accent).frame(width: 1.5).offset(x: x - 0.75)
                    Text(window.time(ofBucket: playhead), format: .dateTime.hour().minute())
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Tokens.Palette.accent, in: Capsule())
                        .foregroundStyle(Tokens.Palette.onAccent)
                        .offset(x: min(max(x - 18, 0), proxy.size.width - 40), y: 2)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard !pinned else { return }
                switch phase {
                case .active(let location):
                    playhead = Self.bucket(x: location.x, width: proxy.size.width, buckets: window.buckets)
                case .ended:
                    playhead = nil
                }
            }
            .onTapGesture { location in
                playhead = Self.bucket(x: location.x, width: proxy.size.width, buckets: window.buckets)
                pinned = true
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAdjustableAction { direction in
            let current = playhead ?? window.buckets - 1
            playhead = direction == .increment ? min(current + 1, window.buckets - 1) : max(current - 1, 0)
            pinned = true
        }
    }

    static func bucket(x: CGFloat, width: CGFloat, buckets: Int) -> Int {
        guard width > 0, buckets > 1 else { return 0 }
        return min(max(Int((x / width * CGFloat(buckets - 1)).rounded()), 0), buckets - 1)
    }

    private func cumulative() -> (other: [Double?], layers: [[Double?]]) {
        var running = window.other
        var layers: [[Double?]] = []
        for layer in window.layers {
            running = zip(running, layer.values).map { base, v in base.map { $0 + (v ?? 0) } }
            layers.append(running)
        }
        return (window.other, layers)
    }

    private var accessibilitySummary: String {
        let names = window.layers.map { "\($0.owner.name) averaged \(Int(($0.average * 100).rounded())) percent of a core" }
        return "Stacked history by owner. " + names.joined(separator: ", ")
    }
}

/// One thin strip per owner on the graph's time axis: each cell's opacity follows that
/// owner's use in that bucket, so who was busy when shows at a glance (DESIGN.md 7.1.1).
struct ActivityStrips: View {
    var window: HistoryWindow
    var color: Color
    var playhead: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(window.layers) { layer in
                HStack(spacing: 6) {
                    OwnerIcon(owner: layer.owner, size: 12)
                    // A compact legend: the name beside its strip.
                    Text(layer.owner.name).font(.system(size: 10, weight: .medium)).foregroundStyle(Tokens.Palette.text2)
                        .lineLimit(1).truncationMode(.tail).frame(width: 64, alignment: .leading)
                    GeometryReader { proxy in
                        let peak = max(layer.peak, 1e-9)
                        let width = proxy.size.width / CGFloat(max(layer.values.count, 1))
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2).fill(Tokens.Palette.card)
                            ForEach(0..<4, id: \.self) { level in
                                CellsAtLevel(values: layer.values, peak: peak, level: level, cellWidth: width)
                                    .fill(color.opacity(0.25 + 0.25 * Double(level)))
                            }
                            if let playhead {
                                Rectangle().fill(Tokens.Palette.accent)
                                    .frame(width: 1.5)
                                    .offset(x: proxy.size.width * CGFloat(playhead) / CGFloat(max(window.buckets - 1, 1)) - 0.75)
                            }
                        }
                    }
                    .frame(height: 8)
                }
                .help(layer.owner.name)
                .accessibilityElement()
                .accessibilityLabel("\(layer.owner.name), peak \(Int((layer.peak * 100).rounded())) percent of a core")
            }
        }
    }
}

/// The cells whose share of the peak falls in one of four steps.
private struct CellsAtLevel: Shape {
    var values: [Double?]
    var peak: Double
    var level: Int
    var cellWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (i, v) in values.enumerated() {
            guard let v, v > peak * 0.02 else { continue }
            let step = min(3, Int((v / peak) * 4))
            guard step == level else { continue }
            path.addRoundedRect(in: CGRect(x: CGFloat(i) * cellWidth, y: rect.minY, width: max(cellWidth - 0.5, 0.5), height: rect.height),
                                cornerSize: CGSize(width: 1.5, height: 1.5))
        }
        return path
    }
}
