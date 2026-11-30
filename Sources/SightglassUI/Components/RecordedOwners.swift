import Foundation
import Observation
import SightglassEngine
import SightglassHistory

/// Owners stacked over the 6 h, 24 h and 7 d ranges, from the recorded history on disk, laid
/// out as the same `HistoryWindow` the last hour uses, so a panel draws one stacked graph and
/// one set of activity strips at every range. Loaded once when a panel picks the range.
@MainActor @Observable
final class RecordedOwners {
    private(set) var window: HistoryWindow?
    /// Recorded stretches with nothing in them, as bucket ranges of `window`.
    private(set) var gaps: [ClosedRange<Int>] = []
    private(set) var range: GraphRange?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Loads the `layers` busiest owners of `measure` over `range`; `band` is the total series
    /// whose per-bucket minimum and maximum frame the stack. A range kept in memory clears.
    func load(_ measure: OwnerMeasure, band: SeriesDescriptor?, range: GraphRange, store: RecordedHistoryStore,
              layers: Int = 4, now: Date = Date()) {
        task?.cancel()
        guard range.isRecorded else { clear(); return }
        self.range = range
        store.open()
        guard let reader = store.reader else { window = nil; gaps = []; return }
        let interval = DateInterval(start: now.addingTimeInterval(-range.span), end: now)
        let slots = range.slots
        task = Task { [weak self] in
            let step = range.span / Double(slots)
            guard let stacked = try? await reader.stackedOwners(measure, in: interval, step: step, top: layers) else { return }
            var series: SeriesResult?
            if let band { series = try? await reader.series(band, in: interval, step: step) }
            guard !Task.isCancelled else { return }
            let window = Self.window(stacked, band: series, interval: interval, slots: slots)
            self?.apply(window, gaps: Self.gaps(stacked.gaps, interval: interval, slots: slots))
        }
    }

    /// Waits for the load in flight, for renders that must draw the loaded graph.
    func wait() async { await task?.value }

    func clear() {
        task?.cancel()
        range = nil
        window = nil
        gaps = []
    }

    private func apply(_ window: HistoryWindow?, gaps: [ClosedRange<Int>]) {
        self.window = window
        self.gaps = gaps
    }

    /// The stacked steps in equal buckets; nil when nothing at all was recorded in the range.
    nonisolated static func window(_ stacked: StackedOwners, band: SeriesResult?, interval: DateInterval, slots: Int) -> HistoryWindow? {
        guard !stacked.points.isEmpty, slots > 0 else { return nil }
        func spread(_ value: (StackedPoint) -> Double) -> [Double?] {
            RecordedSeries.bucket(stacked.points.map { (start: $0.start, end: $0.start.addingTimeInterval($0.width), value: value($0)) },
                                  in: interval, slots: slots)
        }
        let layers: [HistoryWindow.Layer] = stacked.owners.enumerated().map { index, owner in
            let values = spread { index < $0.values.count ? $0.values[index] : 0 }
            let known = values.enumerated().compactMap { i, v in v.map { (i, $0) } }
            let peak = known.max { $0.1 < $1.1 }
            return HistoryWindow.Layer(owner: owner, values: values,
                                       average: known.isEmpty ? 0 : known.map(\.1).reduce(0, +) / Double(known.count),
                                       peak: peak?.1 ?? 0, peakBucket: peak?.0)
        }
        let minimum = band.map { b in
            RecordedSeries.bucket(b.points.map { (start: $0.start, end: $0.end, value: $0.minimum) }, in: interval, slots: slots)
        } ?? Array(repeating: nil, count: slots)
        let maximum = band.map { b in
            RecordedSeries.bucket(b.points.map { (start: $0.start, end: $0.end, value: $0.maximum) }, in: interval, slots: slots)
        } ?? Array(repeating: nil, count: slots)
        return HistoryWindow(start: interval.start, step: interval.duration / Double(slots), buckets: slots,
                             total: spread(\.total), minimum: minimum, maximum: maximum,
                             layers: layers, other: spread(\.other))
    }

    /// Gaps as the bucket ranges they cover, clamped to the window.
    nonisolated static func gaps(_ gaps: [Gap], interval: DateInterval, slots: Int) -> [ClosedRange<Int>] {
        guard slots > 0, interval.duration > 0 else { return [] }
        let step = interval.duration / Double(slots)
        return gaps.compactMap { gap in
            let lo = max(Int((gap.start.timeIntervalSince(interval.start) / step).rounded(.down)), 0)
            let hi = min(Int((gap.end.timeIntervalSince(interval.start) / step).rounded(.up)) - 1, slots - 1)
            return lo <= hi ? lo...hi : nil
        }
    }
}
