import Foundation
import Observation
import SightglassEngine
import SightglassHistory
import SwiftUI

/// The learned usual range for a panel's graph (DESIGN.md 15.4), loaded once per range choice.
/// Empty when the store has no baseline yet (fewer than four hours of that hour of day).
@MainActor @Observable
final class BaselineLoader {
    private(set) var points: [BaselineBandPoint] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    func load(_ subject: BaselineSubject, span: TimeInterval, store: RecordedHistoryStore, now: Date = Date()) {
        task?.cancel()
        store.open()
        guard let reader = store.reader else { points = []; return }
        // A little past now, so a live graph that moves for a while stays covered.
        let range = DateInterval(start: now.addingTimeInterval(-span), end: now.addingTimeInterval(min(span, 3_600)))
        let step = max(span / 60, 60)
        task = Task { [weak self] in
            let loaded = (try? await BaselineBands.load(reader, subject, in: range, step: step)) ?? []
            guard !Task.isCancelled else { return }
            self?.points = loaded
        }
    }

    /// The band placed on a graph showing `times`, whose top is `ceiling` after `scale`.
    func steps(times: [Date], ceiling: Double, scale: Double = 1) -> [BandStep] {
        guard let first = times.first, let last = times.last, last > first else { return [] }
        return BaselineBands.place(points, range: DateInterval(start: first, end: last), ceiling: ceiling, scale: scale)
    }

    var hasBand: Bool { points.contains { if case .ready = $0.status { true } else { false } } }
}

/// Who was using the CPU or memory at a past moment or over a stretch, from the recorded top
/// processes (the store keeps the busiest ten per interval, not every process).
@MainActor @Observable
final class RecordedProcesses {
    private(set) var totals: ProcessTotals?
    private(set) var interval: DateInterval?
    @ObservationIgnored private var task: Task<Void, Never>?

    func load(_ measure: OwnerMeasure, in interval: DateInterval?, store: RecordedHistoryStore, limit: Int) {
        guard interval != self.interval else { return }
        task?.cancel()
        self.interval = interval
        guard let interval else { totals = nil; return }
        store.open()
        guard let reader = store.reader else { totals = nil; return }
        task = Task { [weak self] in
            let loaded = try? await reader.processTotals(measure, in: interval, limit: limit)
            guard !Task.isCancelled else { return }
            self?.totals = loaded
        }
    }

    /// The stretch a panel's process list should show: the selection, the pinned moment's
    /// bucket, or the whole range when a range other than Live is chosen; nil for now.
    static func interval(playhead: GraphPlayhead, range: GraphRange, now: Date = Date()) -> DateInterval? {
        if let selection = playhead.selection { return selection }
        let bucket = max(range.span / Double(range.slots), 10)
        if let past = playhead.past {
            return DateInterval(start: past.addingTimeInterval(-bucket / 2), duration: bucket)
        }
        guard range != .live else { return nil }
        // To the minute, so a panel's one-second updates do not ask again.
        let end = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        return DateInterval(start: end.addingTimeInterval(-range.span), end: end)
    }
}

/// The recorded processes of a past moment or stretch, labelled as a recorded top list.
struct RecordedProcessRows: View {
    var recorded: RecordedProcesses
    var owners: [OwnerUsage]
    var color: Color
    var limit: Int
    var shown: (Double) -> Shown

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(caption).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                .padding(.horizontal, 6).padding(.bottom, 2)
                .help("History keeps the ten busiest processes of each interval, not every process; the last row is the rest of those ten.")
            if let totals = recorded.totals, !totals.processes.isEmpty {
                let rows = Array(totals.processes.prefix(limit))
                let top = max(rows.map(\.average).max() ?? 0, .leastNonzeroMagnitude)
                let byID = Dictionary(owners.map { ($0.id, $0.owner) }, uniquingKeysWith: { a, _ in a })
                ForEach(rows, id: \.process) { p in
                    RecordedProcessRow(name: p.process.name, pid: p.process.pid, owner: p.process.owner.flatMap { byID[$0] },
                                       value: shown(p.average), fraction: p.average / top, color: color)
                }
            } else if recorded.interval != nil {
                QuietNote(text: recorded.totals == nil ? String(localized: "Reading history…") : String(localized: "No processes recorded then"))
            }
        }
    }

    private var caption: String {
        guard let interval = recorded.interval else { return "" }
        return String(localized: "Recorded top processes · \(PlayheadBar.span(interval))")
    }
}

private struct RecordedProcessRow: View {
    var name: String
    var pid: Int32
    var owner: Owner?
    var value: Shown
    var fraction: Double
    var color: Color

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if let owner { OwnerIcon(owner: owner, size: 20) } else { SymbolTile(symbol: "terminal", size: 20) }
            }
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(Text(name).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1))\(Text(" · \(pid)").font(.system(size: 12, weight: .medium)).foregroundStyle(Tokens.Palette.text3))")
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    InlineValue(shown: value).font(Tokens.Typography.small).lineLimit(1).fixedSize()
                }
                ShareBar(fraction: min(fraction, 1), color: color)
            }
        }
        .padding(.vertical, Look.current.rowPadding)
        .padding(.horizontal, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(name), process \(pid), \(value.spoken())"))
    }
}
