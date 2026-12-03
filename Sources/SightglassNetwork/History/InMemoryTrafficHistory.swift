import Foundation
import SightglassEngine

/// Traffic history held in memory: one-minute buckets for the last day, 15-minute buckets before
/// that, up to `maximumAge`. Totals for a range add every bucket that starts inside it, so a range
/// edge is exact to the minute (to the quarter hour for data older than a day). A quarter hour,
/// not an hour: local midnight falls on a quarter hour of UTC in every time zone, so the bucket
/// at the start of a week or month is never split by it (at UTC+5:30 or +5:45 an hour would be,
/// and was left out whole).
public actor InMemoryTrafficHistory: TrafficHistory {
    private struct SliceKey: Hashable {
        var app: String
        var site: String
        var interface: String
        var transport: TransportProtocol
        var isIPv6: Bool
    }

    private struct Bucket {
        var start: Date
        var end: Date
        var seconds: Int
        var slices: [SliceKey: TrafficSlice] = [:]
        var interfaces: [String: InterfaceAmount] = [:]
        var attributionAvailable = true
        var firstData: Date
        var lastData: Date
    }

    private var buckets: [Int: Bucket] = [:]  // keyed by bucket start (seconds since 1970)
    private let fineSeconds = 60
    private let coarseSeconds = 900
    private let fineSpan: TimeInterval
    private let maximumAge: TimeInterval

    /// Creates an empty history.
    /// - Parameters:
    ///   - fineSpan: how long one-minute buckets are kept before they are merged into quarter hours.
    ///   - maximumAge: data older than this is dropped.
    public init(fineSpan: TimeInterval = 24 * 3600, maximumAge: TimeInterval = 40 * 24 * 3600) {
        self.fineSpan = fineSpan
        self.maximumAge = maximumAge
    }

    public func record(_ batch: TrafficBatch) {
        let key = Int(floor(batch.end.timeIntervalSince1970 / Double(fineSeconds))) * fineSeconds
        var bucket = buckets[key] ?? Bucket(start: Date(timeIntervalSince1970: Double(key)),
                                            end: Date(timeIntervalSince1970: Double(key + fineSeconds)),
                                            seconds: fineSeconds, firstData: batch.start, lastData: batch.end)
        add(batch.slices, interfaces: batch.interfaces, available: batch.attributionAvailable, into: &bucket)
        bucket.firstData = min(bucket.firstData, batch.start)
        bucket.lastData = max(bucket.lastData, batch.end)
        buckets[key] = bucket
        compact(now: batch.end)
    }

    private func add(_ slices: [TrafficSlice], interfaces: [InterfaceAmount], available: Bool, into bucket: inout Bucket) {
        for s in slices {
            let k = SliceKey(app: s.app.key, site: s.site.key, interface: s.interface, transport: s.transport, isIPv6: s.isIPv6)
            if var existing = bucket.slices[k] {
                existing.amount += s.amount
                bucket.slices[k] = existing
            } else {
                bucket.slices[k] = s
            }
        }
        for i in interfaces {
            if var existing = bucket.interfaces[i.interface] {
                existing.rxBytes += i.rxBytes; existing.txBytes += i.txBytes
                bucket.interfaces[i.interface] = existing
            } else {
                bucket.interfaces[i.interface] = i
            }
        }
        bucket.attributionAvailable = bucket.attributionAvailable && available
    }

    private func compact(now: Date) {
        let oldest = now.addingTimeInterval(-maximumAge).timeIntervalSince1970
        let fineLimit = now.addingTimeInterval(-fineSpan).timeIntervalSince1970
        // Every aged minute leaves the table before any quarter hour is built: a coarse bucket has
        // the key of its first minute, so a minute merged while that first minute was still held
        // went into it and was dropped with it.
        var aged: [(key: Int, bucket: Bucket)] = []
        for (key, bucket) in buckets {
            if bucket.end.timeIntervalSince1970 <= oldest {
                buckets[key] = nil
                continue
            }
            guard bucket.seconds == fineSeconds, bucket.end.timeIntervalSince1970 <= fineLimit else { continue }
            buckets[key] = nil
            aged.append((key, bucket))
        }
        for (key, bucket) in aged {
            // A saved file from before may hold hour buckets; a minute inside one of them still
            // goes to its own quarter hour, or to the hour when it is the hour's first quarter.
            let coarseKey = Int(floor(Double(key) / Double(coarseSeconds))) * coarseSeconds
            var coarse = buckets[coarseKey] ?? Bucket(start: Date(timeIntervalSince1970: Double(coarseKey)),
                                                      end: Date(timeIntervalSince1970: Double(coarseKey + coarseSeconds)),
                                                      seconds: coarseSeconds, firstData: bucket.firstData, lastData: bucket.lastData)
            add(Array(bucket.slices.values), interfaces: Array(bucket.interfaces.values), available: bucket.attributionAvailable, into: &coarse)
            coarse.firstData = min(coarse.firstData, bucket.firstData)
            coarse.lastData = max(coarse.lastData, bucket.lastData)
            buckets[coarseKey] = coarse
        }
    }

    public func report(_ query: TrafficQuery) -> TrafficReport {
        var slices: [TrafficSlice] = []
        var interfaces: [InterfaceAmount] = []
        var available = true
        var first: Date?
        var last: Date?
        for bucket in buckets.values where bucket.start >= query.range.start && bucket.start < query.range.end {
            slices.append(contentsOf: bucket.slices.values)
            interfaces.append(contentsOf: bucket.interfaces.values)
            available = available && bucket.attributionAvailable
            first = min(first ?? bucket.firstData, bucket.firstData)
            last = max(last ?? bucket.lastData, bucket.lastData)
        }
        let covered = first.flatMap { f in last.map { DateInterval(start: f, end: max(f, $0)) } }
        return TrafficReport.build(range: query.range, covered: covered, windowSeconds: nil, slices: slices,
                                   interfaces: interfaces, scope: query.scope, grouping: query.grouping,
                                   attributionAvailable: available)
    }

    /// Every bucket's slices with the times data was actually seen in it.
    func windows() -> [(slices: [TrafficSlice], first: Date, last: Date)] {
        buckets.values.map { (Array($0.slices.values), $0.firstData, $0.lastData) }
    }

    public func clearSites() {
        dropSites { _ in true }
    }

    public func clearAll() {
        buckets.removeAll()
    }

    public func applyRetention(_ privacy: PrivacySettings, now: Date) {
        guard let cutoff = privacy.siteCutoff(now: now) else { return }
        dropSites { $0.end <= cutoff }
    }

    private func dropSites(where match: (Bucket) -> Bool) {
        for (key, bucket) in buckets where match(bucket) {
            var cleaned = bucket
            cleaned.slices = [:]
            let flattened = bucket.slices.values.map { s -> TrafficSlice in
                var copy = s
                copy.site = .notRecorded
                return copy
            }
            add(flattened, interfaces: [], available: true, into: &cleaned)
            cleaned.attributionAvailable = bucket.attributionAvailable
            buckets[key] = cleaned
        }
    }

    /// Number of buckets held; for tests and the memory figure.
    public var bucketCount: Int { buckets.count }

    /// Everything held, for saving. Each bucket keeps its `maxSlicesPerBucket` busiest slices; the rest
    /// of each app's traffic is folded into "Site not recorded" on the same interface, so per-app and
    /// per-interface totals stay exact while the number of sites saved is bounded.
    public func archive(maxSlicesPerBucket: Int = 40) -> TrafficArchive {
        TrafficArchive(buckets: buckets.values.sorted { $0.start < $1.start }.map { b in
            let ranked = b.slices.values.sorted { $0.amount.totalBytes > $1.amount.totalBytes }
            var kept = Array(ranked.prefix(maxSlicesPerBucket))
            var folded: [String: TrafficSlice] = [:]
            for s in ranked.dropFirst(maxSlicesPerBucket) {
                let key = "\(s.app.key)|\(s.interface)|\(s.transport.rawValue)|\(s.isIPv6)"
                if var f = folded[key] { f.amount += s.amount; folded[key] = f } else { var f = s; f.site = .notRecorded; folded[key] = f }
            }
            kept.append(contentsOf: folded.values)
            return TrafficArchive.Bucket(start: b.start, end: b.end, seconds: b.seconds, slices: kept, interfaces: Array(b.interfaces.values),
                                         attributionAvailable: b.attributionAvailable, firstData: b.firstData, lastData: b.lastData)
        })
    }

    /// Adds saved buckets back (at start-up). Buckets already held for the same start are merged.
    public func restore(_ archive: TrafficArchive, now: Date = Date()) {
        for b in archive.buckets {
            let key = Int(b.start.timeIntervalSince1970)
            var bucket = buckets[key] ?? Bucket(start: b.start, end: b.end, seconds: b.seconds, firstData: b.firstData, lastData: b.lastData)
            add(b.slices, interfaces: b.interfaces, available: b.attributionAvailable, into: &bucket)
            bucket.firstData = min(bucket.firstData, b.firstData)
            bucket.lastData = max(bucket.lastData, b.lastData)
            buckets[key] = bucket
        }
        compact(now: now)
    }
}

/// Saved traffic history: what `InMemoryTrafficHistory.archive()` writes and `restore(_:)` reads.
public struct TrafficArchive: Sendable, Codable, Equatable {
    /// One saved bucket.
    public struct Bucket: Sendable, Codable, Equatable {
        public var start: Date
        public var end: Date
        public var seconds: Int
        public var slices: [TrafficSlice]
        public var interfaces: [InterfaceAmount]
        public var attributionAvailable: Bool
        public var firstData: Date
        public var lastData: Date
    }

    public var buckets: [Bucket]
    /// Format version, so a later change can refuse an old file instead of misreading it.
    public var version = 1

    /// Creates an archive.
    public init(buckets: [Bucket]) { self.buckets = buckets }
}
