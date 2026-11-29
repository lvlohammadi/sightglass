import AppKit
import Foundation
import Observation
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

    /// A moment the panel should show instead of now: pinned, or a selection's end.
    var past: Date? { pinned ? time : nil }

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
