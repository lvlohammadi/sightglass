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
    /// Per bucket, the lowest and highest single sample of each series (the min-to-max band).
    private(set) var lower: [SeriesDescriptor: [Double?]] = [:]
    private(set) var upper: [SeriesDescriptor: [Double?]] = [:]
    /// The same series over the period before, bucket for bucket (the dotted line).
    private(set) var previous: [SeriesDescriptor: [Double?]] = [:]
    /// Moments worth marking on the graph, with their bucket.
    private(set) var markers: [GraphMarker] = []
    /// Stretches with nothing recorded, as bucket ranges.
    private(set) var gaps: [ClosedRange<Int>] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The band, previous period, markers and gaps of one series, scaled to a graph's units.
    func extras(_ descriptor: SeriesDescriptor, scale: Double = 1) -> GraphExtras {
        func scaled(_ v: [Double?]?) -> [Double?] { (v ?? []).map { $0.map { $0 * scale } } }
        return GraphExtras(lower: scaled(lower[descriptor]), upper: scaled(upper[descriptor]),
                           previous: scaled(previous[descriptor]), markers: markers, gaps: gaps)
    }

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
            var extras = Extras()
            var failure: String?
            let step = range.span / Double(slots)
            let before = DateInterval(start: interval.start.addingTimeInterval(-range.span), end: interval.start)
            for descriptor in descriptors {
                do {
                    let result = try await reader.series(descriptor, in: interval, step: step)
                    out[descriptor] = Self.bucket(result.points, in: interval, slots: slots)
                    extras.lower[descriptor] = Self.bucket(result.points.map { (start: $0.start, end: $0.end, value: $0.minimum) }, in: interval, slots: slots)
                    extras.upper[descriptor] = Self.bucket(result.points.map { (start: $0.start, end: $0.end, value: $0.maximum) }, in: interval, slots: slots)
                    if let earlier = try? await reader.series(descriptor, in: before, step: step) {
                        extras.previous[descriptor] = Self.bucket(earlier.points, in: before, slots: slots)
                    }
                } catch {
                    failure = "History could not be read"
                }
            }
            if let marks = try? await reader.markers(in: interval, kinds: [.spike, .thermalChange, .alert, .finding, .drop]) {
                extras.markers = marks.compactMap { GraphMarker($0, interval: interval, slots: slots) }
            }
            if let gaps = try? await reader.gaps(in: interval) {
                extras.gaps = RecordedOwners.gaps(gaps, interval: interval, slots: slots)
            }
            guard !Task.isCancelled else { return }
            let times = (0..<slots).map { interval.start.addingTimeInterval(step * (Double($0) + 0.5)) }
            self?.apply(out, extras: extras, times: times, failure: failure)
        }
    }

    /// Waits for the load in flight, for renders that must draw the loaded graph.
    func wait() async { await task?.value }

    func clear() {
        task?.cancel()
        range = nil
        values = [:]
        times = []
        lower = [:]; upper = [:]; previous = [:]; markers = []; gaps = []
        state = .idle
    }

    private struct Extras {
        var lower: [SeriesDescriptor: [Double?]] = [:]
        var upper: [SeriesDescriptor: [Double?]] = [:]
        var previous: [SeriesDescriptor: [Double?]] = [:]
        var markers: [GraphMarker] = []
        var gaps: [ClosedRange<Int>] = []
    }

    private func apply(_ out: [SeriesDescriptor: [Double?]], extras: Extras, times: [Date], failure: String?) {
        values = out
        lower = extras.lower
        upper = extras.upper
        previous = extras.previous
        markers = extras.markers
        gaps = extras.gaps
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

/// A recorded moment on a panel graph: its bucket and what to say about it.
struct GraphMarker: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case spike, thermal, alert, finding, drop }
    var bucket: Int
    var kind: Kind
    var detail: String

    init(bucket: Int, kind: Kind, detail: String) {
        self.bucket = bucket; self.kind = kind; self.detail = detail
    }

    init?(_ marker: Marker, interval: DateInterval, slots: Int) {
        guard slots > 0, interval.contains(marker.time) else { return nil }
        let kind: Kind
        switch marker.kind {
        case .spike: kind = .spike
        case .thermalChange: kind = .thermal
        case .alert: kind = .alert
        case .finding: kind = .finding
        case .drop: kind = .drop
        default: return nil
        }
        let index = Int((marker.time.timeIntervalSince(interval.start) / (interval.duration / Double(slots))).rounded(.down))
        self.init(bucket: min(max(index, 0), slots - 1), kind: kind, detail: marker.detail)
    }
}

/// What a recorded panel graph draws around its line (DESIGN.md 7.1.1).
struct GraphExtras: Equatable {
    var lower: [Double?] = []
    var upper: [Double?] = []
    var previous: [Double?] = []
    var markers: [GraphMarker] = []
    var gaps: [ClosedRange<Int>] = []
}
