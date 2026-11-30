import Foundation
import Observation
import SightglassHistory

/// Series from the recorded history on disk for the 6 h, 24 h and 7 d ranges, laid out in
/// `GraphRange.slots` equal buckets ending now. Loaded once when a panel picks the range, not
/// on a timer: at these ranges a bucket is two minutes or more.
@MainActor @Observable
final class RecordedSeries {
    enum State: Equatable {
        case idle, loading, ready
        case unavailable(String)
    }

    private(set) var state: State = .idle
    private(set) var values: [SeriesDescriptor: [Double?]] = [:]
    private(set) var times: [Date] = []
    private(set) var range: GraphRange?
    @ObservationIgnored private var task: Task<Void, Never>?

    func values(_ descriptor: SeriesDescriptor) -> [Double?] { values[descriptor] ?? [] }

    /// Loads `descriptors` over `range` from the store; a range kept in memory clears instead.
    func load(_ descriptors: [SeriesDescriptor], range: GraphRange, store: RecordedHistoryStore, now: Date = Date()) {
        task?.cancel()
        guard range.isRecorded else { clear(); return }
        self.range = range
        state = .loading
        store.open()
        guard let reader = store.reader else {
            values = [:]; times = []
            state = .unavailable("Nothing recorded yet")
            return
        }
        let interval = DateInterval(start: now.addingTimeInterval(-range.span), end: now)
        let slots = range.slots
        task = Task { [weak self] in
            var out: [SeriesDescriptor: [Double?]] = [:]
            var failure: String?
            for descriptor in descriptors {
                do {
                    let result = try await reader.series(descriptor, in: interval, step: range.span / Double(slots))
                    out[descriptor] = Self.bucket(result.points, in: interval, slots: slots)
                } catch {
                    failure = "History could not be read"
                }
            }
            guard !Task.isCancelled else { return }
            let times = (0..<slots).map { interval.start.addingTimeInterval(range.span / Double(slots) * (Double($0) + 0.5)) }
            self?.apply(out, times: times, failure: failure)
        }
    }

    /// Waits for the load in flight, for renders that must draw the loaded graph.
    func wait() async { await task?.value }

    func clear() {
        task?.cancel()
        range = nil
        values = [:]
        times = []
        state = .idle
    }

    private func apply(_ out: [SeriesDescriptor: [Double?]], times: [Date], failure: String?) {
        values = out
        self.times = times
        if let failure, out.isEmpty {
            state = .unavailable(failure)
        } else if out.values.allSatisfy({ $0.allSatisfy { $0 == nil } }) {
            state = .unavailable("Nothing recorded in this range yet")
        } else {
            state = .ready
        }
    }

    /// Points placed in equal buckets by their middle; a bucket with no point is a gap (nil).
    /// A point wider than a bucket (older, thinned history) fills every bucket it covers.
    nonisolated static func bucket(_ points: [SeriesPoint], in interval: DateInterval, slots: Int) -> [Double?] {
        bucket(points.map { (start: $0.start, end: $0.end, value: $0.average) }, in: interval, slots: slots)
    }

    nonisolated static func bucket(_ points: [(start: Date, end: Date, value: Double)], in interval: DateInterval, slots: Int) -> [Double?] {
        guard slots > 0, interval.duration > 0 else { return [] }
        let step = interval.duration / Double(slots)
        var sums = [Double](repeating: 0, count: slots), counts = [Int](repeating: 0, count: slots)
        for point in points {
            let first = Int(((point.start.timeIntervalSince(interval.start)) / step).rounded(.down))
            let last = Int(((point.end.timeIntervalSince(interval.start)) / step).rounded(.up)) - 1
            let lo = max(first, 0), hi = min(max(last, first), slots - 1)
            guard lo <= hi else { continue }
            for index in lo...hi {
                sums[index] += point.value
                counts[index] += 1
            }
        }
        return (0..<slots).map { counts[$0] > 0 ? sums[$0] / Double(counts[$0]) : nil }
    }
}
