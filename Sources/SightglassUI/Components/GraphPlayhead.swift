import AppKit
import Foundation
import Observation
import SightglassEngine
import SightglassHistory
import SightglassInsights
import SwiftUI

/// The playhead and the selected stretch of a panel's graph (DESIGN.md 7.1.1). Hover moves
/// the playhead, a click pins it there (a second click lets it follow again), a drag selects a
/// stretch. The panel's hero and lists read `time` and `selection` to show that moment.
@MainActor @Observable
final class GraphPlayhead {
    /// The moment under the pointer, or the pinned one.
    private(set) var time: Date?
    private(set) var pinned = false
    private(set) var selection: DateInterval?

    /// How far a recorded range is panned back from now, in seconds (zero or less).
    private(set) var panOffset: TimeInterval = 0
    /// A pinch asked for a narrower (-1) or wider (+1) range; the panel applies and clears it.
    private(set) var zoomRequest = 0

    /// A moment the panel should show instead of now: pinned, or a selection's end.
    var past: Date? { pinned ? time : nil }

    /// Pins the playhead at `moment` (arrow-key stepping), without toggling it off.
    func pin(at moment: Date) {
        time = moment
        pinned = true
        selection = nil
    }

    /// Whether the graph shows a recorded range, the only kind that pans; live and 1 h end now.
    var pannable = true

    /// Pans a recorded range by `seconds` (negative is back in time), never past now or a week back.
    func pan(by seconds: TimeInterval) {
        guard pannable else { return }
        let next = min(0, max(panOffset + seconds, -7 * 86_400))
        if next != panOffset { panOffset = next }
    }

    func zoom(_ direction: Int) { zoomRequest = direction }
    func clearZoom() { zoomRequest = 0 }

    func hover(_ moment: Date?) {
        guard !pinned else { return }
        if time != moment { time = moment }
    }

    func toggle(at moment: Date?) {
        if pinned { pinned = false; time = nil; return }
        guard let moment else { return }
        time = moment
        pinned = true
        selection = nil
    }

    func select(_ a: Date, _ b: Date) {
        let start = min(a, b), end = max(a, b)
        guard end.timeIntervalSince(start) >= 1 else { selection = nil; return }
        selection = DateInterval(start: start, end: end)
        pinned = false
    }

    func reset() {
        time = nil
        pinned = false
        selection = nil
        panOffset = 0
    }

    /// The index of the time nearest `moment` in `times`.
    static func index(of moment: Date, in times: [Date]) -> Int? {
        guard !times.isEmpty else { return nil }
        var best = 0, distance = Double.infinity
        for (i, t) in times.enumerated() {
            let d = abs(t.timeIntervalSince(moment))
            if d < distance { best = i; distance = d }
        }
        return best
    }
}

/// Under a graph: the pinned moment with "Now", or the selected stretch with its actions
/// (Share, Export, open in Timeline). Nothing while the playhead only follows the pointer.
struct PlayheadBar: View {
    var playhead: GraphPlayhead
    var model: AppModel

    var body: some View {
        if let selection = playhead.selection {
            HStack(spacing: 10) {
                Text(Self.span(selection)).font(Tokens.Typography.smallSemibold).monospacedDigit()
                    .foregroundStyle(Tokens.Palette.text1)
                Spacer(minLength: 4)
                ShareEntry(model: model, range: selection)
                ForEach(TimelineExport.Format.allCases, id: \.self) { format in
                    Button(format.rawValue.uppercased()) { StretchExport.save(selection, format: format, model: model) }
                        .help("Export the stretch's figures, one row per step, as \(format.rawValue.uppercased())")
                }
                Button("Timeline") { TimelineFocus.shared.show(TimeRange(start: selection.start, end: selection.end)) }
                    .help("Open this stretch in the Timeline")
                Button {
                    playhead.reset()
                } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Clear the selection")
                    .keyboardShortcut(.cancelAction)
            }
            .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.accentText)
            .padding(.horizontal, 4)
            StretchSummaryCard(stretch: selection, model: model)
        } else if playhead.past == nil, playhead.panOffset < 0 {
            // Panned back: say where the graph ends, and offer the way back to now.
            HStack {
                Text("Ending \(Date().addingTimeInterval(playhead.panOffset).formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                    .font(Tokens.Typography.smallSemibold).monospacedDigit().foregroundStyle(Tokens.Palette.text1)
                Spacer()
                Button("Now") { playhead.reset() }
                    .buttonStyle(.plain).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.accentText)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 4)
        } else if let time = playhead.past {
            HStack {
                Text("At \(time.formatted(.dateTime.hour().minute().second()))").font(Tokens.Typography.smallSemibold)
                    .monospacedDigit().foregroundStyle(Tokens.Palette.text1)
                Spacer()
                Button("Now") { playhead.reset() }
                    .buttonStyle(.plain).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.accentText)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 4)
        }
    }

    static func span(_ range: DateInterval) -> String {
        let f = range.duration < 120 ? Date.FormatStyle.dateTime.hour().minute().second() : Date.FormatStyle.dateTime.hour().minute()
        return "\(range.start.formatted(f))–\(range.end.formatted(f))"
    }
}

/// Export of a stretch picked in a panel: the Timeline's own export, on the smallest Timeline
/// range that holds the stretch, cut to the stretch.
@MainActor
enum StretchExport {
    static func save(_ stretch: DateInterval, format: TimelineExport.Format, model: AppModel) {
        let store = model.historyStore
        store.open()
        guard let reader = store.reader else { return }
        let range = TimelineRange.allCases.first { $0.length >= Date().timeIntervalSince(stretch.start) } ?? .quarter
        Task { @MainActor in
            guard let data = try? await TimelineLoader.load(reader, range: range, end: Date()) else { return }
            _ = try? TimelineExport.save(data, range: TimeRange(start: stretch.start, end: stretch.end), format: format)
        }
    }
}

/// What a selected stretch comes to (DESIGN.md 7.1.1): average and peak CPU, core-minutes,
/// watt-hours, and the owners by share of CPU time, the leading one first. Read once per
/// selection from the stored sums.
struct StretchSummaryCard: View {
    var stretch: DateInterval
    var model: AppModel
    /// Renders only: the summary already read, so the image shows it without waiting.
    var preset: SightglassHistory.StretchSummary? = nil
    @State private var loaded: SightglassHistory.StretchSummary?
    @State private var failed = false

    private var summary: SightglassHistory.StretchSummary? { preset ?? loaded }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let summary, summary.summed != nil {
                Text(Self.line(summary))
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(summary.owners.owners.prefix(3).enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 6) {
                        Text(row.owner?.name ?? String(localized: "Other"))
                            .font(index == 0 ? Tokens.Typography.smallSemibold : Tokens.Typography.small)
                            .foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                        Spacer(minLength: 6)
                        ShareBar(fraction: row.share, color: Tokens.Palette.cpu, height: 4).frame(width: 80)
                        Text("\(Format.percent(row.share))%").font(Tokens.Typography.small).monospacedDigit()
                            .foregroundStyle(Tokens.Palette.text2).frame(width: 40, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else if summary != nil || failed {
                QuietNote(text: String(localized: "Nothing recorded in this stretch"))
            }
        }
        .padding(.horizontal, 4)
        .task(id: stretch) {
            guard preset == nil else { return }
            loaded = nil
            failed = false
            let store = model.historyStore
            store.open()
            guard let reader = store.reader else { failed = true; return }
            let cores = model.snapshot?.machine.coreCount ?? 1
            do { loaded = try await reader.summary(of: stretch, cores: cores) } catch { failed = true }
        }
    }

    /// "Average 23% · peak 61% at 14:02 · 12.4 core-min · 3.1 Wh"; parts that were not recorded are left out.
    static func line(_ s: SightglassHistory.StretchSummary) -> String {
        var parts: [String] = []
        let mark = s.estimated ? "≈ " : ""
        if let share = s.averageShare { parts.append(String(localized: "Average \(mark)\(Format.percent(share))%")) }
        if let peak = s.peakCores, let share = s.averageShare, let average = s.averageCores, average > 0 {
            let peakShare = peak * share / average
            let at = s.peakAt.map { " " + String(localized: "at \($0.formatted(.dateTime.hour().minute()))") } ?? ""
            parts.append(String(localized: "peak \(Format.percent(peakShare))%") + at)
        }
        if let minutes = s.coreMinutes { parts.append(String(localized: "\(Format.duration(seconds: minutes * 60)) of core time")) }
        if let wh = s.wattHours { parts.append(String(localized: "\(Format.trimmed(wh)) Wh")) }
        // Each part whole, and the last never alone on a line: it is tied to the one before.
        let whole = parts.map { Format.unbreakable($0) }
        guard whole.count > 1 else { return whole.joined() }
        return whole.dropLast().joined(separator: " · ") + "\u{00A0}·\u{00A0}" + (whole.last ?? "")
    }
}

/// Keyboard and trackpad on a panel graph (DESIGN.md 7.1.1): a pinch steps to the next
/// narrower or wider range, and a new range starts from now again.
struct GraphNavigation: ViewModifier {
    @Binding var range: GraphRange
    var playhead: GraphPlayhead

    func body(content: Content) -> some View {
        content
            .onChange(of: range, initial: true) { _, new in playhead.pannable = new.isRecorded }
            .onChange(of: playhead.zoomRequest) { _, request in
            guard request != 0 else { return }
            playhead.clearZoom()
            let ranges = GraphRange.allCases.filter(\.isAvailable)
            guard let i = ranges.firstIndex(of: range) else { return }
            let next = min(max(i + request, 0), ranges.count - 1)
            if next != i { range = ranges[next] }
        }
    }
}

extension View {
    func graphNavigation(range: Binding<GraphRange>, playhead: GraphPlayhead) -> some View {
        modifier(GraphNavigation(range: range, playhead: playhead))
    }
}
