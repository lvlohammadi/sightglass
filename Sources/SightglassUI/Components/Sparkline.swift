import AppKit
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

/// The line of a series held flat until the next sample: the Step graph style.
struct SeriesStepLine: Shape {
    var values: [Double?]
    var slots: Int
    var ceiling: Double?
    var closed = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = rect.width / CGFloat(max(slots - 1, 1))
        for run in SeriesLayout.runs(values, slots: slots, ceiling: ceiling, in: rect) {
            var points: [CGPoint] = []
            for (i, p) in run.enumerated() {
                if i > 0 { points.append(CGPoint(x: p.x, y: run[i - 1].y)) }
                points.append(p)
            }
            // The newest sample holds for half a step, so it is visible as a level.
            if let last = points.last { points.append(CGPoint(x: min(last.x + step / 2, rect.maxX), y: last.y)) }
            guard points.count > 1 else { continue }
            path.addLines(points)
            if closed {
                path.addLine(to: CGPoint(x: points[points.count - 1].x, y: rect.maxY))
                path.addLine(to: CGPoint(x: points[0].x, y: rect.maxY))
                path.closeSubpath()
            }
        }
        return path
    }
}

/// One bar per bucket of samples, at most `maxBars`: the Bars graph style. A bucket with no
/// available sample draws nothing, so a gap stays a gap.
struct SeriesBars: Shape {
    var values: [Double?]
    var slots: Int
    var ceiling: Double?
    /// At most 40 bars: each is a subpath the renderer fills on every one-second update.
    var maxBars = 40

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let shown = Array(values.suffix(max(slots, 1)))
        guard !shown.isEmpty, rect.width > 0 else { return path }
        let perBar = max(1, Int((Double(slots) / Double(maxBars)).rounded(.up)))
        let bars = Int((Double(slots) / Double(perBar)).rounded(.up))
        let top = ceiling ?? max((shown.compactMap { $0 }.max() ?? 1) * 1.15, 1e-9)
        let width = rect.width / CGFloat(bars)
        let gap = min(1.5, width * 0.3)
        let offset = slots - shown.count
        for bar in 0..<bars {
            let start = bar * perBar - offset, end = start + perBar
            guard end > 0, start < shown.count else { continue }
            let bucket = shown[max(start, 0)..<min(end, shown.count)].compactMap { $0 }.filter(\.isFinite)
            guard let v = bucket.max() else { continue }
            let f = CGFloat(min(max(v / top, 0), 1))
            let h = max(1, f * (rect.height - 2))
            path.addRect(CGRect(x: rect.minX + CGFloat(bar) * width + gap / 2, y: rect.maxY - h, width: max(width - gap, 0.8), height: h))
        }
        return path
    }
}

/// A live graph in the app's graph style (DESIGN.md 16.1): area with a gradient, line, bars
/// or step; round joins, and a small dot with a halo on the newest sample (section 13).
struct Sparkline: View {
    var values: [Double?]
    var color: Color
    /// Value at the top of the graph. Nil scales to the data.
    var ceiling: Double? = 1
    var slots: Int = 60
    var lineWidth: CGFloat = 1.6
    var fillOpacity: Double = 0.3
    var showsNewest = true
    /// A graph's own style (a panel block's); nil follows Settings › Appearance.
    var style: Look.GraphStyle? = nil

    var body: some View {
        let style = self.style ?? Look.current.graph
        let fill = color.opacity(max(fillOpacity, 0.22) * 0.55)
        // Area fades from the line down (DESIGN 16.1): one path with one two-stop gradient,
        // unlike the many-subpath gradients docs/overhead.md removed from bars.
        // The gradient spans the shape's frame, so it starts at the series' peak, not the top.
        let shown = values.suffix(max(slots, 1)).compactMap { $0 }.filter(\.isFinite)
        let peak = ceiling.map { c in min(max((shown.max() ?? 0) / max(c, 1e-9), 0), 1) } ?? (1 / 1.15)
        let fade = LinearGradient(colors: [color.opacity(min(max(fillOpacity, 0.22) * 1.6, 0.6)), color.opacity(0.06)],
                                  startPoint: UnitPoint(x: 0.5, y: 1 - peak), endPoint: .bottom)
        ZStack {
            switch style {
            case .area:
                if fillOpacity > 0 {
                    SeriesArea(values: values, slots: slots, ceiling: ceiling).fill(fade)
                }
                SeriesLine(values: values, slots: slots, ceiling: ceiling)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            case .line:
                SeriesLine(values: values, slots: slots, ceiling: ceiling)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth + 0.2, lineCap: .round, lineJoin: .round))
            case .bars:
                // A flat fill: a gradient over many subpaths is the costliest thing a graph can draw.
                SeriesBars(values: values, slots: slots, ceiling: ceiling).fill(color.opacity(0.8))
            case .step:
                if fillOpacity > 0 {
                    SeriesStepLine(values: values, slots: slots, ceiling: ceiling, closed: true).fill(fill.opacity(0.7))
                }
                SeriesStepLine(values: values, slots: slots, ceiling: ceiling)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
            if showsNewest, style != .bars {
                NewestPoint(values: values, slots: slots, ceiling: ceiling, radius: 2.2).fill(color)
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

extension SeriesLayout {
    /// Where sample `index` of the shown window sits, or nil for a gap. Same rule as `runs`.
    public static func point(at index: Int, _ values: [Double?], slots: Int, ceiling: Double?, in rect: CGRect, inset: CGFloat = 2) -> CGPoint? {
        let shown = Array(values.suffix(max(slots, 1)))
        guard shown.indices.contains(index), let value = shown[index], value.isFinite, rect.width > 0 else { return nil }
        let top = ceiling ?? max((shown.compactMap { $0 }.max() ?? 1) * 1.15, 1e-9)
        let step = rect.width / CGFloat(max(slots - 1, 1))
        let offset = CGFloat(max(slots, 1) - shown.count) * step
        let fraction = CGFloat(min(max(value / top, 0), 1))
        return CGPoint(x: rect.minX + offset + CGFloat(index) * step, y: rect.maxY - inset - fraction * (rect.height - inset * 2))
    }

    /// The sample under a pointer at `x`, as an index into the shown window.
    public static func index(atX x: CGFloat, count: Int, slots: Int, width: CGFloat) -> Int? {
        guard count > 0, width > 0 else { return nil }
        let step = width / CGFloat(max(slots - 1, 1))
        let offset = CGFloat(max(slots, 1) - min(count, slots)) * step
        let i = Int(((x - offset) / step).rounded())
        return i < 0 ? nil : min(i, min(count, slots) - 1)
    }
}

/// Hover scrubbing on a graph (DESIGN.md 9 and 16.3): a hairline, a dot on the line and a
/// small label with the value and the time. Redraws only while the pointer moves over it.
struct GraphScrubber: View {
    var values: [Double?]
    var times: [Date]
    var slots: Int
    var ceiling: Double?
    var color: Color
    var flipped = false
    var format: (Double) -> String
    /// The panel's playhead: pinned on click, a stretch selected by dragging. Nil: hover only.
    var playhead: GraphPlayhead? = nil
    @State private var index: Int?
    @State private var dragStart: CGFloat?
    /// The graph's width, stored when it changes, so a one-second update reads no geometry.
    @State private var width: CGFloat = 0
    @State private var height: CGFloat = 0
    /// Scroll and pinch while the pointer is over the graph; removed when it leaves.
    @State private var monitor: GraphEventMonitor?

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onGeometryChange(for: CGSize.self) { $0.size } action: { width = $0.width; height = $0.height }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    index = SeriesLayout.index(atX: location.x, count: min(values.count, slots), slots: slots, width: width)
                    playhead?.hover(time(at: index))
                    if monitor == nil, let playhead { monitor = GraphEventMonitor(playhead: playhead, step: bucketSeconds) }
                case .ended:
                    index = nil
                    playhead?.hover(nil)
                    monitor = nil
                }
            }
            .onDisappear { monitor = nil }
            // Left and right step the pinned moment one bucket at a time.
            .focusable(playhead != nil)
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { step(-1) }
            .onKeyPress(.rightArrow) { step(1) }
            .gesture(playhead == nil ? nil : DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStart == nil { dragStart = value.startLocation.x }
                    index = SeriesLayout.index(atX: value.location.x, count: min(values.count, slots), slots: slots, width: width)
                }
                .onEnded { value in
                    defer { dragStart = nil }
                    let count = min(values.count, slots)
                    let a = SeriesLayout.index(atX: value.startLocation.x, count: count, slots: slots, width: width)
                    let b = SeriesLayout.index(atX: value.location.x, count: count, slots: slots, width: width)
                    if abs(value.location.x - value.startLocation.x) < 4 {
                        playhead?.toggle(at: time(at: b))
                    } else if let ta = time(at: a), let tb = time(at: b) {
                        playhead?.select(ta, tb)
                    }
                })
            .background(alignment: .topLeading) { selectionBand }
            .overlay(alignment: .topLeading) {
                let rect = CGRect(x: 0, y: 0, width: width, height: height)
                if let index, let point = SeriesLayout.point(at: index, values, slots: slots, ceiling: ceiling, in: rect) {
                    let y = flipped ? rect.height - point.y : point.y
                    Rectangle().fill(Tokens.Palette.text3.opacity(0.6)).frame(width: 1, height: rect.height).offset(x: point.x - 0.5)
                    Circle().fill(color).frame(width: 6, height: 6)
                        .background(Circle().fill(color.opacity(0.25)).frame(width: 12, height: 12))
                        .offset(x: point.x - 3, y: y - 3)
                    let shown = Array(values.suffix(slots))
                    Text(label(for: index, value: shown[index]))
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .fontDesign(Look.current.fontDesign)
                        .foregroundStyle(Tokens.Palette.text1)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Tokens.Palette.surface.opacity(0.92), in: Capsule())
                        .overlay(Capsule().strokeBorder(Tokens.Palette.line2, lineWidth: 1))
                        .fixedSize()
                        .offset(x: min(max(point.x - 40, 2), max(rect.width - 96, 2)), y: 3)
                }
            }
    }

    private var shownTimes: [Date] { Array(times.suffix(min(values.count, slots))) }

    /// Seconds per bucket, from the times; zero when there are fewer than two.
    private var bucketSeconds: TimeInterval {
        let t = shownTimes
        return t.count > 1 ? t[1].timeIntervalSince(t[0]) : 0
    }

    private func step(_ direction: Int) -> KeyPress.Result {
        guard let playhead, !shownTimes.isEmpty else { return .ignored }
        let current = playhead.past.flatMap { GraphPlayhead.index(of: $0, in: shownTimes) } ?? (shownTimes.count - 1)
        let next = min(max(current + direction, 0), shownTimes.count - 1)
        playhead.pin(at: shownTimes[next])
        index = next
        return .handled
    }

    private func time(at index: Int?) -> Date? {
        guard let index, shownTimes.indices.contains(index) else { return nil }
        return shownTimes[index]
    }

    /// The x of a shown index, on the graph's slots.
    private func x(of index: Int) -> CGFloat {
        let step = width / CGFloat(max(slots - 1, 1))
        return CGFloat(max(slots, 1) - min(values.count, slots)) * step + CGFloat(index) * step
    }

    /// The dragged or selected stretch, and the pinned moment's hairline.
    @ViewBuilder private var selectionBand: some View {
        let times = shownTimes
        if let dragStart, let index {
            let x1 = x(of: index)
            Rectangle().fill(color.opacity(0.14))
                .frame(width: abs(x1 - dragStart), height: height)
                .offset(x: min(x1, dragStart))
        } else if let selection = playhead?.selection,
                  let a = GraphPlayhead.index(of: selection.start, in: times), let b = GraphPlayhead.index(of: selection.end, in: times) {
            Rectangle().fill(color.opacity(0.14))
                .overlay(alignment: .leading) { Rectangle().fill(color.opacity(0.6)).frame(width: 1) }
                .overlay(alignment: .trailing) { Rectangle().fill(color.opacity(0.6)).frame(width: 1) }
                .frame(width: max(x(of: b) - x(of: a), 1), height: height)
                .offset(x: x(of: a))
        } else if let past = playhead?.past, let i = GraphPlayhead.index(of: past, in: times) {
            Rectangle().fill(Tokens.Palette.text1.opacity(0.7)).frame(width: 1.5, height: height).offset(x: x(of: i) - 0.75)
        }
    }

    private func label(for index: Int, value: Double?) -> String {
        let shownTimes = Array(times.suffix(min(values.count, slots)))
        let time = shownTimes.indices.contains(index) ? shownTimes[index].formatted(.dateTime.hour().minute().second()) : ""
        let text = value.map(format) ?? "—"
        return time.isEmpty ? text : "\(text) · \(time)"
    }
}

/// Sideways scroll pans a recorded range, a pinch changes the range, both only while the
/// pointer is over one graph. Vertical scrolling passes through to the panel.
@MainActor
final class GraphEventMonitor {
    private var token: Any?
    private var magnification: CGFloat = 0

    init(playhead: GraphPlayhead, step: TimeInterval) {
        token = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .scrollWheel where abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && step > 0:
                // Content follows the fingers: a swipe right shows earlier time.
                let points = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX / 4 : event.scrollingDeltaX
                playhead.pan(by: -Double(points) * step)
                return nil
            case .magnify:
                magnification += event.magnification
                if event.phase == .ended || event.phase == .cancelled { magnification = 0 }
                if abs(magnification) > 0.25 {
                    playhead.zoom(magnification > 0 ? -1 : 1)
                    magnification = 0
                }
                return nil
            default:
                return event
            }
        }
    }

    isolated deinit {
        if let token { NSEvent.removeMonitor(token) }
    }
}
