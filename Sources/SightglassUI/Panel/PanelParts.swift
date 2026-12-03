import AppKit
import SightglassEngine
import SwiftUI

/// The time span a panel's graphs show.
enum GraphRange: String, CaseIterable, Hashable {
    case live, hour, sixHours, day, week

    var label: String {
        switch self {
        case .live: String(localized: "Live")
        case .hour: "1 h"
        case .sixHours: "6 h"
        case .day: "24 h"
        case .week: "7 d"
        }
    }

    /// Live and the last hour come from the engine's memory; longer ranges from the recorded
    /// history on disk (`RecordedSeries`).
    var isRecorded: Bool { self == .sixHours || self == .day || self == .week }

    /// Every range is offered; a recorded range with nothing behind it says so in its graph.
    var isAvailable: Bool { true }

    /// Seconds the range covers.
    var span: TimeInterval {
        switch self {
        case .live: 120
        case .hour: 3_600
        case .sixHours: 6 * 3_600
        case .day: 24 * 3_600
        case .week: 7 * 24 * 3_600
        }
    }

    /// Picks the part of a one-second series this range shows, sized for drawing. Recorded
    /// series already come in `slots` buckets.
    func slice(_ values: [Double?]) -> [Double?] {
        switch self {
        case .live: Array(values.suffix(120))
        case .hour: Downsample.buckets(values, count: 180)
        case .sixHours, .day, .week: values.count == slots ? values : Downsample.buckets(values, count: slots)
        }
    }

    var slots: Int { self == .live ? 120 : 180 }

    /// The times of the samples `slice` keeps: each bucket's mean time.
    func sliceTimes(_ times: [Date]) -> [Date] {
        switch self {
        case .live: return Array(times.suffix(120))
        case _ where isRecorded && times.count == slots: return times
        default:
            return Downsample.buckets(times.map { $0.timeIntervalSince1970 }, count: 180).map { Date(timeIntervalSince1970: $0 ?? 0) }
        }
    }

    /// A graph's section title.
    var title: String {
        switch self {
        case .live: String(localized: "Last two minutes")
        case .hour: String(localized: "Last hour")
        case .sixHours: String(localized: "Last 6 hours")
        case .day: String(localized: "Last 24 hours")
        case .week: String(localized: "Last 7 days")
        }
    }

    var spokenSpan: String {
        switch self {
        case .live: "the last two minutes"
        case .hour: "the last hour"
        case .sixHours: "the last six hours"
        case .day: "the last day"
        case .week: "the last week"
        }
    }
}

/// Environment flag: the panel content is shown inside the main window, not in a panel.
private struct InWindowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var isInWindow: Bool {
        get { self[InWindowKey.self] }
        set { self[InWindowKey.self] = newValue }
    }
}

/// Environment flag: drawing for a PNG snapshot, where the window's glass is not available.
private struct SnapshotKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var isSnapshot: Bool {
        get { self[SnapshotKey.self] }
        set { self[SnapshotKey.self] = newValue }
    }
}

/// The frame every module panel shares: header, content, footer.
struct PanelFrame<Content: View, Footer: View>: View {
    var module: Module
    var subtitle: String
    @Bindable var coordinator: PanelCoordinator
    /// Stale or failed: a line with the reason and Retry; a failed panel drops its body.
    var condition: PanelCondition = .live
    var retry: () -> Void = {}
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @Environment(\.isInWindow) private var inWindow

    @ViewBuilder private var body_: some View {
        PanelConditionLine(condition: condition, retry: retry)
        switch condition {
        case .failed: EmptyView()
        case .stale: content.opacity(0.55)
        case .live: content
        }
    }

    var body: some View {
        if inWindow {
            VStack(alignment: .leading, spacing: 14) {
                body_
                footer
            }
            .frame(maxWidth: 640, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: Look.current.sectionGap) {
                header
                body_
                footer
            }
            .padding(Look.current.panelPadding)
            .frame(width: coordinator.panelWidth(module), alignment: .topLeading)
        }
    }

    private var header: some View {
        PanelHeader(module: module, subtitle: subtitle, pinned: coordinator.isPinned(module), coordinator: coordinator)
            .equatable()
    }
}

/// A module panel's header: icon, title, subtitle, pin and window buttons. Static while the panel
/// is open, so it is compared and skipped on each snapshot instead of rebuilt (docs/overhead.md).
struct PanelHeader: View, Equatable {
    nonisolated let module: Module
    nonisolated let subtitle: String
    nonisolated let pinned: Bool
    let coordinator: PanelCoordinator

    nonisolated static func == (a: PanelHeader, b: PanelHeader) -> Bool {
        a.module == b.module && a.subtitle == b.subtitle && a.pinned == b.pinned
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: module.symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(module.color)
                .frame(width: 26, height: 26)
                .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
                // The module hue's only appearance outside graphs: a soft glow behind the tile.
                .background(RadialGradient(colors: [module.color.opacity(0.28), module.color.opacity(0)], center: .center,
                                           startRadius: 2, endRadius: 26).frame(width: 52, height: 52))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(module.title).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                Text(subtitle).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            IconButton(symbol: pinned ? "pin.fill" : "pin",
                       label: pinned ? String(localized: "Unpin: close this floating panel when you click elsewhere")
                           : String(localized: "Keep this panel open as a floating window")) {
                coordinator.setPinned(module, !pinned)
            }
            IconButton(symbol: "macwindow", label: String(localized: "Open \(module.title) in the main window")) {
                coordinator.openInWindow(module)
            }
        }
    }
}

/// The capitalised section title with an optional trailing note or link.
struct SectionTitle<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            // The title stays on one line; trailing extras that do not fit give way instead.
            Text(title).capStyle().lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 4)
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// A label and value on one line (`.pn-kv`).
struct KeyValueRow: View {
    var key: String
    var value: Shown
    var note: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            Text(key).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                InlineValue(shown: value)
                if let note { Text(note).foregroundStyle(Tokens.Palette.text3) }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

/// A card of key-value rows.
struct KeyValueCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 12)
    }
}

/// A live graph in its rounded well (`.pn svg.chart`), with hover scrubbing and a spoken summary.
struct PanelGraph: View {
    var values: [Double?]
    var color: Color
    var range: GraphRange
    var ceiling: Double? = 1
    var height: CGFloat = 64
    var label: String
    var times: [Date] = []
    var format: (Double) -> String = { "\(Format.percent($0))%" }
    /// Pinning and stretch selection (DESIGN.md 7.1.1); nil for hover only.
    var playhead: GraphPlayhead? = nil
    /// "Normal for this Mac" behind the line (DESIGN.md 15.4), placed on this graph's ceiling.
    var band: [BandStep] = []
    var style: Look.GraphStyle? = nil
    /// The recorded range stacked by owner under the line (6 h, 24 h, 7 d), in this graph's units.
    var stack: OwnerStack? = nil
    /// The recorded range's min-to-max band, previous period, markers and gaps, in this graph's units.
    var extras: GraphExtras? = nil

    var body: some View {
        let shown = range.slice(values)
        // The stack shares the line's ceiling; with none set, the line scales to its data.
        let top = ceiling ?? max((shown.compactMap { $0 }.max() ?? 1) * 1.15, 1e-9)
        ZStack {
            // Static layers, compared and skipped while the line moves every second.
            GraphBackdrop(band: band, color: color).equatable()
            if let extras {
                GraphExtrasUnder(extras: extras, ceiling: top, slots: range.slots, color: color).equatable()
            }
            if let stack, stack.window.buckets == shown.count {
                OwnerStackLayers(stack: stack, ceiling: top, color: color).equatable()
            }
            Sparkline(values: shown, color: color, ceiling: ceiling, slots: range.slots,
                      fillOpacity: stack == nil ? 0.3 : 0, style: style)
            if let extras, !extras.markers.isEmpty {
                GraphMarkers(markers: extras.markers, slots: range.slots, color: color).equatable()
            }
            GraphScrubber(values: shown, times: range.sliceTimes(times), slots: range.slots, ceiling: ceiling, color: color,
                          format: format, playhead: playhead)
        }
        .frame(height: height * Look.current.graphScale)
        .background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
    }
}

/// Under a recorded line: the hatched gaps, the min-to-max band and the previous period dotted.
struct GraphExtrasUnder: View, Equatable {
    var extras: GraphExtras
    var ceiling: Double
    var slots: Int
    var color: Color

    var body: some View {
        ZStack {
            if !extras.gaps.isEmpty {
                BucketGapHatch(gaps: extras.gaps, slots: slots)
                    .stroke(Tokens.Palette.text3.opacity(0.35), lineWidth: 1)
                    .help(String(localized: "Nothing was recorded: the Mac was asleep or Sightglass was not running"))
            }
            if extras.lower.count == slots, extras.upper.count == slots {
                MinMaxBand(lower: extras.lower, upper: extras.upper, ceiling: ceiling, slots: slots)
                    .fill(color.opacity(0.12))
                    .help(String(localized: "Lowest to highest sample in each step"))
            }
            if extras.previous.count == slots {
                SeriesLine(values: extras.previous, slots: slots, ceiling: ceiling)
                    .stroke(Tokens.Palette.text3.opacity(0.8), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1.5, 3]))
                    .help(String(localized: "The same span before this one"))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The x of a bucket on a graph of `slots` buckets, as the line places it.
func graphX(_ index: Double, slots: Int, in rect: CGRect) -> CGFloat {
    rect.minX + CGFloat(index) * rect.width / CGFloat(max(slots - 1, 1))
}

/// Between the lowest and highest sample of each bucket, on the line's scale. Gaps break it.
struct MinMaxBand: Shape {
    var lower: [Double?]
    var upper: [Double?]
    var ceiling: Double
    var slots: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let inset: CGFloat = 2
        func y(_ v: Double) -> CGFloat { rect.maxY - inset - CGFloat(min(max(v / max(ceiling, 1e-9), 0), 1)) * (rect.height - inset * 2) }
        var run: [Int] = []
        func flush() {
            defer { run = [] }
            guard run.count > 1 else { return }
            path.move(to: CGPoint(x: graphX(Double(run[0]), slots: slots, in: rect), y: y(upper[run[0]] ?? 0)))
            for i in run.dropFirst() { path.addLine(to: CGPoint(x: graphX(Double(i), slots: slots, in: rect), y: y(upper[i] ?? 0))) }
            for i in run.reversed() { path.addLine(to: CGPoint(x: graphX(Double(i), slots: slots, in: rect), y: y(lower[i] ?? 0))) }
            path.closeSubpath()
        }
        for i in 0..<min(lower.count, upper.count) {
            if lower[i] != nil, upper[i] != nil { run.append(i) } else { flush() }
        }
        flush()
        return path
    }
}

/// Diagonal hatching over the buckets where nothing was recorded.
struct BucketGapHatch: Shape {
    var gaps: [ClosedRange<Int>]
    var slots: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for gap in gaps {
            let x0 = max(graphX(Double(gap.lowerBound) - 0.5, slots: slots, in: rect), rect.minX)
            let x1 = min(graphX(Double(gap.upperBound) + 0.5, slots: slots, in: rect), rect.maxX)
            guard x1 > x0 else { continue }
            var x = x0 - rect.height
            while x < x1 {
                // A 45° stroke, clipped to the gap's columns.
                let a = CGPoint(x: max(x, x0), y: rect.maxY - max(x0 - x, 0))
                let bx = min(x + rect.height, x1)
                let b = CGPoint(x: bx, y: rect.maxY - (bx - x))
                if b.x > a.x { path.move(to: a); path.addLine(to: b) }
                x += 5
            }
        }
        return path
    }
}

/// Small marks along the top edge at recorded moments: spikes, thermal changes, alerts,
/// findings and internet drops, each with its description on hover.
struct GraphMarkers: View, Equatable {
    var markers: [GraphMarker]
    var slots: Int
    var color: Color

    var body: some View {
        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size)
            ForEach(Array(markers.prefix(40).enumerated()), id: \.offset) { _, marker in
                Triangle()
                    .fill(tint(marker.kind))
                    .frame(width: 6, height: 5)
                    // Kept inside the graph's rounded corners.
                    .position(x: min(max(graphX(Double(marker.bucket), slots: slots, in: rect), 9), rect.width - 9), y: 5)
                    .help(marker.detail)
                    .accessibilityLabel(marker.detail)
            }
        }
    }

    private func tint(_ kind: GraphMarker.Kind) -> Color {
        switch kind {
        case .alert, .drop: Tokens.Palette.warn
        case .thermal: Tokens.Palette.power
        case .spike, .finding: color
        }
    }
}

/// A downward-pointing triangle.
struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// A recorded window's owners for a panel graph, with the factor that puts its values in the
/// graph's units (1 / cores for CPU shares).
struct OwnerStack: Equatable {
    var window: HistoryWindow
    var scale: Double = 1
}

/// The owner layers of a stack: "other" at the bottom, the busiest owner on top, in stepped
/// opacities of the graph's hue (as the 1 h graph draws them). Gaps stay empty.
struct OwnerStackLayers: View, Equatable {
    var stack: OwnerStack
    var ceiling: Double
    var color: Color

    var body: some View {
        let scale = stack.scale
        var running = stack.window.other.map { $0.map { $0 * scale } }
        var layers: [[Double?]] = []
        for layer in stack.window.layers {
            running = zip(running, layer.values).map { base, v in base.map { $0 + (v ?? 0) * scale } }
            layers.append(running)
        }
        let other = stack.window.other.map { $0.map { $0 * scale } }
        return ZStack {
            BandShape(lower: other.map { $0.map { _ in 0 } }, upper: other, ceiling: ceiling).fill(color.opacity(0.12))
            ForEach(Array(layers.enumerated()), id: \.offset) { i, upper in
                BandShape(lower: i == 0 ? other : layers[i - 1], upper: upper, ceiling: ceiling)
                    .fill(color.opacity(HistoryGraph.opacities[min(i, HistoryGraph.opacities.count - 1)]))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A panel graph's grid lines and usual-range band.
struct GraphBackdrop: View, Equatable {
    var band: [BandStep]
    var color: Color

    var body: some View {
        ZStack {
            GridLines().stroke(Tokens.Palette.line.opacity(0.6), lineWidth: 1)
            if !band.isEmpty { BaselineBandView(steps: band, color: color).help("Usual for this hour on this Mac") }
        }
    }
}

/// Over a recorded range's graph: loading, or why there is nothing to draw.
struct RecordedNote: View {
    var series: RecordedSeries
    var range: GraphRange

    var body: some View {
        if range.isRecorded {
            switch series.state {
            case .unavailable(let reason):
                Text(reason).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            case .loading where series.times.isEmpty:
                Text("Reading history…").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            default:
                EmptyView()
            }
        }
    }
}

/// Live, 1 h, 6 h, 24 h and 7 d (DESIGN.md 7.1.1).
struct RangeControl: View {
    @Binding var range: GraphRange

    var body: some View {
        // A range with no data behind it is not offered.
        Segmented(options: GraphRange.allCases.filter(\.isAvailable).map { ($0, $0.label, true) }, selection: $range, label: String(localized: "Range"))
    }
}

// MARK: Owners

/// An owner's icon: the app's own icon when it has a bundle, otherwise its two-letter tile.
struct OwnerIcon: View {
    var owner: Owner
    var size: CGFloat = 26

    var body: some View {
        if owner.id.kind == .agentSession, owner.bundlePath == nil {
            AgentIcon(tool: owner.name, size: size)
        } else if let path = owner.bundlePath, let image = IconCache.shared.icon(for: path) {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else if let drawn = OwnerIcon.drawn(for: owner.id.kind) {
            DrawnSymbolView(symbol: drawn, size: size * 0.56)
                .frame(width: size, height: size)
                .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
        } else {
            SymbolTile(symbol: OwnerIcon.symbol(for: owner.id.kind), size: size)
        }
    }

    /// Owners SF Symbols has no symbol for get one drawn on the glyph's grid.
    static func drawn(for kind: OwnerKind) -> DrawnSymbol? {
        switch kind {
        case .containerRuntime: .container
        case .agentSession: .agent
        default: nil
        }
    }

    /// An SF Symbol for owners without an app bundle. Letters are never used.
    static func symbol(for kind: OwnerKind) -> String {
        switch kind {
        case .containerRuntime: "shippingbox"
        case .modelServer: "square.stack.3d.up"
        case .agentSession: "sparkles"
        case .app: "app.dashed"
        case .appExtension: "puzzlepiece.extension"
        case .process: "terminal"
        // A neutral mark: the Apple logo is not a generic symbol for the system.
        case .system: "gearshape.2"
        case .other: "ellipsis"
        }
    }
}

/// A coding agent's icon: the tool's own app icon when its app is installed (never under
/// --demo, which shows no app of this Mac), otherwise a glyph of its own per tool. Never letters.
struct AgentIcon: View {
    var tool: String
    var size: CGFloat = 26

    /// Where each tool's app lives when it has one.
    static let bundles: [String: String] = [
        "Claude Code": "/Applications/Claude.app", "Codex": "/Applications/Codex.app", "Cursor": "/Applications/Cursor.app",
    ]

    var body: some View {
        // The icon cache looks for the bundle once and remembers a miss: nothing is asked of the
        // file system on a redraw.
        if !DemoMode.isOn, let path = Self.bundles[tool], let image = IconCache.shared.icon(for: path) {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else if tool == "Claude Code" {
            DrawnSymbolView(symbol: .agent, size: size * 0.56)
                .frame(width: size, height: size)
                .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
                .accessibilityHidden(true)
        } else {
            SymbolTile(symbol: Self.symbol(tool), size: size)
        }
    }

    static func symbol(_ tool: String) -> String {
        switch tool {
        case "Codex": "chevron.left.forwardslash.chevron.right"
        case "Cursor": "cursorarrow.rays"
        case "Gemini": "diamond"
        default: "terminal"
        }
    }
}

/// A 26 pt tile with an SF Symbol in hierarchical rendering.
struct SymbolTile: View {
    var symbol: String
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(Tokens.Palette.text2)
            .frame(width: size, height: size)
            .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

@MainActor
final class IconCache {
    static let shared = IconCache()
    private var icons: [String: NSImage] = [:]

    private var missing = Set<String>()

    /// The bundle's icon rasterised once at 64 × 64 pixels, so a large multi-size icon is
    /// not kept in memory. Nil when the bundle does not exist (no generic icon).
    func icon(for bundlePath: String) -> NSImage? {
        if let hit = icons[bundlePath] { return hit }
        if missing.contains(bundlePath) { return nil }
        guard FileManager.default.fileExists(atPath: bundlePath) else { missing.insert(bundlePath); return nil }
        let source = NSWorkspace.shared.icon(forFile: bundlePath)
        let size = NSSize(width: 32, height: 32)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        source.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        icons[bundlePath] = image
        return image
    }
}

/// One row of "who is using it": icon, name with a quiet detail, the owner's last minute as a
/// small trend, the figure, and a gradient share bar (DESIGN.md 16.3).
struct OwnerRow: View {
    var owner: OwnerUsage
    var value: Shown
    var detail: String? = nil
    var fraction: Double
    var color: Color
    var trailingNote: (text: String, style: Chip.Style)? = nil
    /// Which of the owner's figures the trend shows; nil hides it (history ranges).
    var trend: OwnerTrends.Resource? = nil

    /// The panel's body runs every second; a row's content changes only with the process
    /// sweep (2 s) or its trend. Comparing the row skips the rest (docs/overhead.md).
    var body: some View {
        OwnerRowContent(owner: owner, value: value, detail: detail, fraction: fraction, color: color,
                        note: trailingNote.map { NoteKey(text: $0.text, warn: $0.style == .warn) }, trend: trend)
            .equatable()
    }
}

/// A row's trailing note, comparable.
struct NoteKey: Equatable {
    var text: String
    var warn: Bool
}

private struct OwnerRowContent: View, Equatable {
    var owner: OwnerUsage
    var value: Shown
    var detail: String?
    var fraction: Double
    var color: Color
    var note: NoteKey?
    var trend: OwnerTrends.Resource?

    var body: some View {
        HStack(spacing: 9) {
            OwnerIcon(owner: owner.owner)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    let name = Text(owner.owner.name).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                    let qualifier = Text(detail.map { " · \($0)" } ?? "").font(.system(size: 13, weight: .medium)).foregroundStyle(Tokens.Palette.text3)
                    // The qualifier goes whole or not at all: "Docker · container r…" says less than "Docker".
                    ViewThatFits(in: .horizontal) {
                        Text("\(name)\(qualifier)").lineLimit(1)
                        name.lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 6)
                    if let note {
                        Text(note.text).font(Tokens.Typography.small).foregroundStyle(note.warn ? Tokens.Palette.warn : Tokens.Palette.text3)
                    }
                    if let trend {
                        MiniTrend(points: OwnerTrends.shared.trend(trend, owner.id), color: color)
                            .frame(width: 44, height: 14)
                            .help("Last minute")
                    }
                    InlineValue(shown: value).font(Tokens.Typography.small).lineLimit(1).fixedSize()
                }
                ShareBar(fraction: fraction, color: color)
            }
        }
        .padding(.vertical, Look.current.rowPadding)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(owner.owner.name), \(owner.kindDescription), \(value.spoken())")
    }
}

/// The last row of an owner list: what no row accounts for, so the list adds up to the
/// machine's total. Always an estimate; the reason it exists is in the tooltip.
///
/// It is often the largest share (WindowServer, Spotlight and the kernel run under other
/// accounts), so it sits apart from the rows: under a hairline, its bar a thin track showing
/// its share of the machine's total, not on the rows' scale.
struct RemainderRow: View {
    var title: String = String(localized: "Kernel and other accounts")
    var value: Shown
    /// Share of the machine's measured total, 0...1.
    var share: Double
    var color: Color
    var help: String

    var body: some View {
        VStack(spacing: 0) {
            Hairline().padding(.vertical, 3)
            HStack(spacing: 9) {
                SymbolTile(symbol: "lock.shield")
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
                        Spacer(minLength: 6)
                        InlineValue(shown: value).font(Tokens.Typography.small)
                    }
                    TotalShareTrack(share: share, color: color)
                        .help("\(Int((min(max(share, 0), 1) * 100).rounded()))% of the total")
                }
            }
            .padding(.vertical, Look.current.rowPadding)
            .padding(.horizontal, 6)
        }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(value.spoken()). \(help)")
    }
}

/// A 2 pt track filled to a share of the machine's total: unlike a row's share bar, which is
/// on the scale of the busiest row.
struct TotalShareTrack: View {
    var share: Double
    var color: Color

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Tokens.Palette.line)
            LeadingBar(fraction: min(max(share, 0), 1)).fill(color.opacity(0.45))
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

/// The owners a list leaves out, as one row, so the list adds up. Together they can exceed
/// the busiest row, so the bar shows their share of the total, not the rows' scale.
struct MoreOwnersRow: View {
    var count: Int
    var value: Shown
    /// Share of the machine's measured total, 0...1.
    var share: Double
    var color: Color

    var body: some View {
        HStack(spacing: 9) {
            SymbolTile(symbol: "ellipsis")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(count == 1 ? "1 more app" : "\(count) more apps").font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
                    Spacer(minLength: 6)
                    InlineValue(shown: value).font(Tokens.Typography.small)
                }
                TotalShareTrack(share: share, color: color)
                    .help("\(Int((min(max(share, 0), 1) * 100).rounded()))% of the total")
            }
        }
        .padding(.vertical, Look.current.rowPadding)
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
    }
}

/// The owners a list leaves out: every owner of the sample that is not one of its rows. The
/// model's ranked lists keep only the sixteen busiest, so what is left of those is not all of
/// the rest; taken from the sample, rows, "more apps" and the remainder add up to the total.
func ownersNotListed(_ rows: [OwnerUsage], in attribution: Attribution?) -> [OwnerUsage] {
    let listed = Set(rows.map(\.id))
    return (attribution?.owners ?? []).filter { !listed.contains($0.id) }
}

/// The short description under an owner's name in a panel.
func ownerDetail(_ o: OwnerUsage) -> String? {
    switch o.owner.id.kind {
    case .agentSession: return o.sessionCount > 1 ? String(localized: "\(o.sessionCount) sessions") : String(localized: "1 session")
    case .containerRuntime: return String(localized: "container runtime")
    case .modelServer: return String(localized: "model server")
    case .system: return String(localized: "\(o.processCount) services")
    case .appExtension: return String(localized: "extension")
    case .app, .process, .other: return o.processCount > 1 ? String(localized: "\(o.processCount) processes") : nil
    }
}

/// `ownerDetail`, or "1 process" where a panel row shows nothing (search, Lens).
func ownerCount(_ o: OwnerUsage) -> String {
    ownerDetail(o) ?? (o.processCount == 1 ? String(localized: "1 process") : String(localized: "\(o.processCount) processes"))
}

/// A short message in place of a section that has no data yet.
struct QuietNote: View {
    var text: String
    var body: some View {
        Text(text)
            .font(Tokens.Typography.small)
            .foregroundStyle(Tokens.Palette.text3)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Placeholder rows while a module's first read is under way: the list's shape, without
/// figures, so the panel does not jump when the rows arrive. Static by design: no shimmer,
/// nothing that animates while the panel is open.
struct SkeletonRows: View {
    var count = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(0..<count, id: \.self) { i in
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: Tokens.Radius.xs, style: .continuous).fill(Tokens.Palette.card2).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(Tokens.Palette.card2).frame(width: [140, 110, 160][i % 3], height: 8)
                        Capsule().fill(Tokens.Palette.card2.opacity(0.7)).frame(width: [80, 64, 96][i % 3], height: 6)
                    }
                    Spacer()
                    Capsule().fill(Tokens.Palette.card2).frame(width: 44, height: 8)
                }
                .padding(.horizontal, 4)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Loading"))
    }
}

/// A Stale or Failed state's note with a Retry button that reads again now.
struct RetryNote: View {
    var text: String
    var tone: Chip.Style = .plain
    var retry: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text)
                .font(Tokens.Typography.small)
                .foregroundStyle(tone == .warn ? Tokens.Palette.warn : Tokens.Palette.text3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button(String(localized: "Retry"), action: retry)
                .buttonStyle(.plain).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.accentText)
                .help(String(localized: "Read again now"))
        }
        .padding(.horizontal, 4)
    }
}

/// The footer line with the monitor's own cost.
struct SelfCostLine: View {
    var cost: SelfCost?
    var body: some View {
        let cpu = cost.map { Shown.from($0.cpu, unit: "%") { Format.cpuPercent($0) } } ?? .dash("")
        let memory = cost.map { Shown.bytes($0.footprintBytes) } ?? .dash("")
        // Compared by what it shows, so the line is skipped while its figures stay the same.
        // Nothing at all until there is a figure: a line of dashes says nothing.
        if !(cpu.isUnavailable && memory.isUnavailable) {
            SelfCostText(cpu: cpu, memory: memory).equatable()
        }
    }
}

private struct SelfCostText: View, Equatable {
    var cpu: Shown
    var memory: Shown
    var body: some View {
        Text("Sightglass itself: \(cpu.inline) CPU · \(memory.inline)")
            .font(Tokens.Typography.small)
            .foregroundStyle(Tokens.Palette.text3)
            .accessibilityLabel("Sightglass itself uses \(cpu.spoken("percent of one core")) and \(memory.spoken()) of memory")
    }
}

/// The start, middle and end times under a recorded graph ("09:10 · 21:10 · now").
struct GraphTimeAxis: View {
    var times: [Date]

    var body: some View {
        HStack {
            if let first = times.first { Text(first, format: .dateTime.hour().minute()) }
            Spacer()
            if times.count > 2 { Text(times[times.count / 2], format: .dateTime.hour().minute()) }
            Spacer()
            Text(String(localized: "now"))
        }
        .font(Tokens.Typography.small).monospacedDigit().foregroundStyle(Tokens.Palette.text3)
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
    }
}

extension Shown {
    /// True for a dash with its reason.
    var isUnavailable: Bool { if case .unavailable = state { true } else { false } }
}
