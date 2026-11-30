import Foundation
import Observation
import SightglassEngine
import SightglassHistory
import SwiftUI

/// CPU of one kind of owner over a recorded range (agents and containers, or model servers),
/// summed from the store's per-owner layers. The store keeps the busiest owners of the range by
/// name, so an owner outside them is in "other" and not counted: the caption says so.
@MainActor @Observable
final class KindActivity {
    private(set) var values: [Double?] = []
    private(set) var times: [Date] = []
    private(set) var state: RecordedSeries.State = .idle
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Renders only: activity already read, by kinds, so a window capture shows the graph and
    /// not "Reading history…". A card for those kinds starts from it.
    static var preloaded: [Set<OwnerKind>: KindActivity] = [:]

    /// Reads now and waits for it (renders).
    func loadNow(_ kinds: Set<OwnerKind>, range: GraphRange, store: RecordedHistoryStore) async {
        load(kinds, range: range, store: store)
        await task?.value
    }

    func load(_ kinds: Set<OwnerKind>, range: GraphRange, store: RecordedHistoryStore, now: Date = Date()) {
        task?.cancel()
        store.open()
        guard let reader = store.reader else { state = .unavailable(String(localized: "Nothing recorded yet")); values = []; return }
        state = .loading
        let interval = DateInterval(start: now.addingTimeInterval(-range.span), end: now)
        let step = range.span / Double(range.slots)
        task = Task { [weak self] in
            let stacked = try? await reader.stackedOwners(.cpuTime, in: interval, step: step, top: 12)
            guard !Task.isCancelled else { return }
            self?.apply(stacked, kinds: kinds, interval: interval, slots: range.slots)
        }
    }

    private func apply(_ stacked: StackedOwners?, kinds: Set<OwnerKind>, interval: DateInterval, slots: Int) {
        guard let stacked else { state = .unavailable(String(localized: "History could not be read")); values = []; return }
        let columns = stacked.owners.enumerated().filter { kinds.contains($0.element.id.kind) }.map(\.offset)
        let points = stacked.points.map { point in
            (start: point.start, end: point.start.addingTimeInterval(point.width),
             value: columns.reduce(0.0) { $0 + (point.values.indices.contains($1) ? point.values[$1] : 0) })
        }
        values = RecordedSeries.bucket(points, in: interval, slots: slots)
        times = (0..<slots).map { interval.start.addingTimeInterval(interval.duration / Double(slots) * (Double($0) + 0.5)) }
        state = columns.isEmpty ? .unavailable(String(localized: "None recorded in this range")) : .ready
    }
}

/// A small graph of `KindActivity` with its own range control (1 h to 7 d; Live is the panel).
struct KindActivityCard: View {
    var title: String
    var kinds: Set<OwnerKind>
    var color: Color
    var model: AppModel
    /// Shown in place of "Reading history…" and "None recorded" when nothing of this kind runs
    /// now, such as "No model server running".
    var emptyText: String? = nil
    /// The graph's height; the window gives it more room than a panel.
    var graphHeight: CGFloat = 44
    @State private var range: GraphRange = .hour
    @State private var activity: KindActivity
    /// A snapshot cannot wait for the history query, so it leaves the card out.
    @Environment(\.isSnapshot) private var isSnapshot

    init(title: String, kinds: Set<OwnerKind>, color: Color, model: AppModel, emptyText: String? = nil, graphHeight: CGFloat = 44) {
        self.title = title; self.kinds = kinds; self.color = color; self.model = model
        self.emptyText = emptyText; self.graphHeight = graphHeight
        _activity = State(initialValue: KindActivity.preloaded[kinds] ?? KindActivity())
    }

    var body: some View {
        if !isSnapshot { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: title) {
                Segmented(options: [GraphRange.hour, .sixHours, .day, .week].map { ($0, $0.label, true) }, selection: $range, label: String(localized: "Range"))
                    .fixedSize()
            }
            ZStack {
                GridLines().stroke(Tokens.Palette.line.opacity(0.6), lineWidth: 1)
                Sparkline(values: activity.values, color: color, ceiling: nil, slots: max(activity.values.count, 2), fillOpacity: 0.3)
                GraphScrubber(values: activity.values, times: activity.times, slots: max(activity.values.count, 2), ceiling: nil, color: color,
                              format: { String(localized: "\(Format.cpuPercent($0))% CPU") })
                switch activity.state {
                case .unavailable(let reason): Text(emptyText ?? reason).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                case .loading where activity.values.isEmpty:
                    Text(emptyText ?? String(localized: "Reading history…")).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                default: EmptyView()
                }
            }
            .frame(height: graphHeight * Look.current.graphScale)
            .background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .help("CPU of the busiest owners of this kind in the range, from recorded history; ones outside the busiest are not counted.")
            .accessibilityElement()
            .accessibilityLabel(String(localized: "\(title) over \(range.spokenSpan)"))
        }
        .onChange(of: range, initial: true) { _, new in
            // A preloaded activity (renders) is already read for the first range.
            if activity.state == .ready, KindActivity.preloaded[kinds] === activity, new == .hour { return }
            activity.load(kinds, range: new, store: model.historyStore)
        }
    }
}
