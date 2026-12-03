import Foundation

/// Which per-owner figure a history window is about.
public enum HistoryResource: String, Sendable, Codable, CaseIterable {
    /// Share of one core.
    case cpu
    /// Footprint in bytes.
    case memory
    /// CPU energy in watts.
    case energy
}

/// One owner's figures at one process sweep.
public struct OwnerPoint: Sendable, Equatable, Codable {
    public var cpu: Double?
    public var memoryBytes: Double
    public var energyWatts: Double?

    public init(cpu: Double?, memoryBytes: Double, energyWatts: Double?) {
        self.cpu = cpu; self.memoryBytes = memoryBytes; self.energyWatts = energyWatts
    }

    func value(_ resource: HistoryResource) -> Double? {
        switch resource {
        case .cpu: cpu
        case .memory: memoryBytes
        case .energy: energyWatts
        }
    }
}

/// What the machine and its owners did in one process sweep.
public struct OwnerFrame: Sendable, Equatable, Codable {
    public var time: Date
    /// The busiest owners of this sweep (at most `OwnerHistory.ownersPerFrame`), by CPU.
    public var owners: [OwnerID: OwnerPoint]
    public var names: [OwnerID: Owner]
    /// Everything else, summed: the owners not kept plus the remainder row.
    public var rest: OwnerPoint
}

/// A stretch of history laid out for a graph: `buckets` equal steps from `start`.
public struct HistoryWindow: Sendable, Equatable {
    public struct Layer: Sendable, Equatable, Identifiable {
        public var owner: Owner
        /// Average per bucket; nil where nothing was recorded.
        public var values: [Double?]
        /// The owner's average over the whole window, and its peak with its bucket index.
        public var average: Double
        public var peak: Double
        public var peakBucket: Int?
        public var id: OwnerID { owner.id }

        public init(owner: Owner, values: [Double?], average: Double, peak: Double, peakBucket: Int?) {
            self.owner = owner; self.values = values; self.average = average; self.peak = peak; self.peakBucket = peakBucket
        }
    }

    public init(start: Date, step: TimeInterval, buckets: Int, total: [Double?], minimum: [Double?], maximum: [Double?],
                layers: [Layer], other: [Double?]) {
        self.start = start; self.step = step; self.buckets = buckets; self.total = total
        self.minimum = minimum; self.maximum = maximum; self.layers = layers; self.other = other
    }

    public var start: Date
    public var step: TimeInterval
    public var buckets: Int
    /// The total per bucket: average, minimum and maximum of the samples in it.
    public var total: [Double?]
    public var minimum: [Double?]
    public var maximum: [Double?]
    /// The top owners of the window, busiest first, and everything else.
    public var layers: [Layer]
    public var other: [Double?]

    public func time(ofBucket index: Int) -> Date { start.addingTimeInterval(step * (Double(index) + 0.5)) }

    /// The bucket a time falls in, clamped to the window.
    public func bucket(at time: Date) -> Int {
        // A window with no step has no buckets to tell apart; dividing by it is not a number.
        guard step > 0 else { return 0 }
        // Clamped before converting: a time far outside the window does not fit an Int.
        let position = (time.timeIntervalSince(start) / step).rounded(.down)
        return Int(min(max(position, 0), Double(max(buckets - 1, 0))))
    }

    /// Each layer's value in one bucket, busiest first: who was using it then.
    public func ranking(at bucket: Int) -> [(owner: Owner, value: Double)] {
        layers.compactMap { layer in
            guard bucket >= 0, bucket < layer.values.count, let v = layer.values[bucket] else { return nil }
            return (layer.owner, v)
        }.sorted { $0.value > $1.value }
    }
}

/// Per-owner history kept in memory: one frame per process sweep, the last hour.
///
/// This is the in-memory hour the panels use today. The SQLite store (its own module)
/// serves longer ranges through the same `HistoryWindow` shape.
public struct OwnerHistory: Sendable {
    public static let ownersPerFrame = 12
    public let span: TimeInterval
    private var frames: [OwnerFrame] = []

    public init(span: TimeInterval = 3_600) { self.span = span }

    public var count: Int { frames.count }

    /// Records one sweep. Frames older than the span are dropped, so memory stays bounded.
    public mutating func record(_ attribution: Attribution, at time: Date) {
        let kept = attribution.owners.prefix(Self.ownersPerFrame)
        var owners: [OwnerID: OwnerPoint] = [:]
        var names: [OwnerID: Owner] = [:]
        for o in kept {
            owners[o.id] = OwnerPoint(cpu: o.cpu.value, memoryBytes: Double(o.memoryBytes), energyWatts: o.energyWatts.value)
            names[o.id] = o.owner
        }
        var rest = OwnerPoint(cpu: 0, memoryBytes: 0, energyWatts: 0)
        for o in attribution.owners.dropFirst(Self.ownersPerFrame) {
            rest.cpu = (rest.cpu ?? 0) + (o.cpu.value ?? 0)
            rest.memoryBytes += Double(o.memoryBytes)
            rest.energyWatts = (rest.energyWatts ?? 0) + (o.energyWatts.value ?? 0)
        }
        if let r = attribution.remainder {
            // An unknown remainder leaves out only itself: the owners summed above were measured.
            if let c = r.cpu.value { rest.cpu = (rest.cpu ?? 0) + c }
            if let m = r.memoryBytes.value { rest.memoryBytes += Double(m) }
            if let e = r.energyWatts.value { rest.energyWatts = (rest.energyWatts ?? 0) + e }
        }
        // Times only move forward: a clock set back starts a fresh history rather than
        // interleaving two timelines.
        if let last = frames.last, time < last.time { frames.removeAll(keepingCapacity: true) }
        frames.append(OwnerFrame(time: time, owners: owners, names: names, rest: rest))
        let cutoff = time.addingTimeInterval(-span)
        if let firstKept = frames.firstIndex(where: { $0.time >= cutoff }), firstKept > 0 {
            frames.removeFirst(firstKept)
        }
    }

    /// The window `[end - length, end)` in `buckets` steps, with the top `layers` owners of
    /// the window as layers and the rest as "other".
    public func window(_ resource: HistoryResource, length: TimeInterval, end: Date, buckets: Int, layers: Int = 4) -> HistoryWindow {
        let count = max(buckets, 1)
        let step = length / Double(count)
        let start = end.addingTimeInterval(-length)
        var totals = [[Double]](repeating: [], count: count)
        var perOwner: [OwnerID: [[Double]]] = [:]
        var names: [OwnerID: Owner] = [:]
        var sums: [OwnerID: Double] = [:]

        for frame in frames where frame.time >= start && frame.time < end {
            let index = min(Int(frame.time.timeIntervalSince(start) / step), count - 1)
            var total = frame.rest.value(resource) ?? 0
            for (id, point) in frame.owners {
                guard let v = point.value(resource) else { continue }
                total += v
                perOwner[id, default: [[Double]](repeating: [], count: count)][index].append(v)
                sums[id, default: 0] += v
                names[id] = frame.names[id]
            }
            totals[index].append(total)
        }

        func average(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }
        let total = totals.map(average)
        let samples = max(totals.reduce(0) { $0 + $1.count }, 1)
        let top = sums.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.key < $1.key.key }.prefix(layers).map(\.key)

        var layerList: [HistoryWindow.Layer] = []
        for id in top {
            guard let owner = names[id], let values = perOwner[id] else { continue }
            // An owner absent from a bucket that has samples used nothing in it: 0, not a gap.
            let series: [Double?] = (0..<count).map { i in totals[i].isEmpty ? nil : (average(values[i]) ?? 0) * Double(values[i].count) / Double(totals[i].count) }
            let peak = series.enumerated().compactMap { i, v in v.map { (i, $0) } }.max { $0.1 < $1.1 }
            layerList.append(.init(owner: owner, values: series, average: (sums[id] ?? 0) / Double(samples),
                                   peak: peak?.1 ?? 0, peakBucket: peak?.0))
        }
        let other: [Double?] = (0..<count).map { i in
            guard let t = total[i] else { return nil }
            return max(0, t - layerList.reduce(0) { $0 + ($1.values[i] ?? 0) })
        }
        return HistoryWindow(start: start, step: step, buckets: count, total: total,
                             minimum: totals.map { $0.min() }, maximum: totals.map { $0.max() },
                             layers: layerList, other: other)
    }
}

/// Where the panels read history from. The engine's in-memory hour conforms today; the
/// SQLite store conforms when it is merged, and serves the longer ranges.
public protocol HistoryReading: Sendable {
    /// Per-owner history for `[end - length, end)` in `buckets` steps.
    func ownerWindow(_ resource: HistoryResource, length: TimeInterval, end: Date, buckets: Int) async -> HistoryWindow
}
