import Foundation
import SightglassEngine

/// The same tiers as the database, kept in dictionaries. Shares every piece of arithmetic
/// with the SQLite store through `Rollup` and `QueryEngine`.
struct MemoryTables: RowSource {
    let vitalsTiers: TierLadder
    let ownerTiers: TierLadder
    let topN: Int
    private(set) var descriptors: [SeriesKey: SeriesDescriptor] = [:]
    private(set) var vitals: [SeriesKey: [[Int64: SeriesBucket]]] = [:]
    private(set) var usage: [OwnerMeasure: [[Int64: UsageSlots]]] = [:]
    private var slots: [OwnerID: Int64] = [:]
    private var names: [Int64: Owner] = [:]
    private var nextSlot: Int64 = 1
    private var pendingUsage: [Int64: [ResolvedUsageSample]] = [:]
    private var newestUsage: Int64?
    private(set) var newest: Int64?
    private var gapList: [Gap] = []
    private var markerList: [Marker] = []

    init(vitalsTiers: TierLadder, ownerTiers: TierLadder, topN: Int) {
        self.vitalsTiers = vitalsTiers; self.ownerTiers = ownerTiers; self.topN = max(1, topN)
    }

    // MARK: Writing

    mutating func slot(for owner: Owner) -> Int64 {
        if let known = slots[owner.id] {
            names[known] = owner
            return known
        }
        let slot = nextSlot
        nextSlot += 1
        slots[owner.id] = slot
        names[slot] = owner
        return slot
    }

    mutating func record(_ sample: VitalsSample) {
        guard let sample = Rollup.validated(sample) else { return }
        for (descriptor, t, bucket) in Rollup.buckets(for: sample, width: vitalsTiers.baseWidthMilliseconds) {
            if let known = descriptors[descriptor.key], known != descriptor { continue }
            descriptors[descriptor.key] = descriptor
            var levels = vitals[descriptor.key] ?? Array(repeating: [:], count: vitalsTiers.count)
            levels[0][t].merge(bucket)
            vitals[descriptor.key] = levels
        }
        newest = max(newest ?? .min, TimeMath.milliseconds(sample.time))
    }

    mutating func record(_ sample: UsageSample) {
        var resolve = self
        guard let resolved = Rollup.resolve(sample, slot: { resolve.slot(for: $0) }) else { return }
        self = resolve
        let start = TimeMath.alignDown(resolved.timeMilliseconds, ownerTiers.baseWidthMilliseconds)
        pendingUsage[start, default: []].append(resolved)
        newestUsage = max(newestUsage ?? .min, resolved.timeMilliseconds)
        newest = max(newest ?? .min, resolved.timeMilliseconds)
        closeUsage(force: false)
    }

    mutating func closeUsage(force: Bool) {
        let base = ownerTiers.baseWidthMilliseconds
        for t in pendingUsage.keys.sorted() where force || t + base <= (newestUsage ?? .min) {
            for measure in OwnerMeasure.allCases {
                guard let rows = Rollup.close(pendingUsage[t] ?? [], kindOf: measure, topN: topN) else { continue }
                put(rows, measure: measure, level: 0, t: t)
            }
            pendingUsage[t] = nil
        }
    }

    /// Adds rows to an interval, merging and trimming when it already has rows.
    private mutating func put(_ rows: UsageSlots, measure: OwnerMeasure, level: Int, t: Int64) {
        var levels = usage[measure] ?? Array(repeating: [:], count: ownerTiers.count)
        if var existing = levels[level][t] {
            Rollup.merge(&existing, rows)
            levels[level][t] = Rollup.trim(existing, topN: topN)
        } else {
            levels[level][t] = rows
        }
        usage[measure] = levels
    }

    mutating func addGap(_ gap: Gap) {
        guard gap.end > gap.start, !gapList.contains(gap) else { return }
        gapList.append(gap)
    }

    mutating func addMarker(_ marker: Marker) {
        if let owner = marker.owner { _ = slot(for: owner) }
        markerList.append(marker)
    }

    // MARK: Maintenance

    /// The same roll-up and retention as `HistoryStore.maintain()`, without a storage cap.
    mutating func maintain() {
        guard let newest else { return }
        for key in vitals.keys {
            guard var levels = vitals[key] else { continue }
            for level in 0..<(vitalsTiers.count - 1) {
                let tiers = vitalsTiers.tiers
                let cutoff = TimeMath.alignDown(newest - tiers[level].retentionMilliseconds, tiers[level + 1].widthMilliseconds)
                let old = levels[level].filter { $0.key < cutoff }
                guard !old.isEmpty else { continue }
                for (t, bucket) in Rollup.series(old.map { (t: $0.key, bucket: $0.value) }, to: tiers[level + 1].widthMilliseconds) {
                    levels[level + 1][t].merge(bucket)
                }
                for t in old.keys { levels[level][t] = nil }
            }
            let last = vitalsTiers.tiers[vitalsTiers.count - 1]
            let cutoff = TimeMath.alignDown(newest - last.retentionMilliseconds, last.widthMilliseconds)
            levels[vitalsTiers.count - 1] = levels[vitalsTiers.count - 1].filter { $0.key >= cutoff }
            vitals[key] = levels
        }
        for measure in OwnerMeasure.allCases {
            for level in 0..<(ownerTiers.count - 1) {
                guard let levels = usage[measure] else { continue }
                let tiers = ownerTiers.tiers
                let cutoff = TimeMath.alignDown(newest - tiers[level].retentionMilliseconds, tiers[level + 1].widthMilliseconds)
                let old = levels[level].filter { $0.key < cutoff }
                guard !old.isEmpty else { continue }
                let coarse = Rollup.usage(old.map { (t: $0.key, slots: $0.value) }, to: tiers[level + 1].widthMilliseconds, topN: topN)
                var updated = levels
                for t in old.keys { updated[level][t] = nil }
                usage[measure] = updated
                for (t, rows) in coarse { put(rows, measure: measure, level: level + 1, t: t) }
            }
            if var levels = usage[measure] {
                let last = ownerTiers.tiers[ownerTiers.count - 1]
                let cutoff = TimeMath.alignDown(newest - last.retentionMilliseconds, last.widthMilliseconds)
                levels[ownerTiers.count - 1] = levels[ownerTiers.count - 1].filter { $0.key >= cutoff }
                usage[measure] = levels
            }
        }
        let lastVitals = vitalsTiers.tiers[vitalsTiers.count - 1]
        let lastOwners = ownerTiers.tiers[ownerTiers.count - 1]
        let oldest = min(TimeMath.alignDown(newest - lastVitals.retentionMilliseconds, lastVitals.widthMilliseconds),
                         TimeMath.alignDown(newest - lastOwners.retentionMilliseconds, lastOwners.widthMilliseconds))
        gapList.removeAll { TimeMath.milliseconds($0.end) < oldest }
        markerList.removeAll { TimeMath.milliseconds($0.time) < oldest }
    }

    // MARK: RowSource

    func seriesRows(_ descriptor: SeriesDescriptor, from: Int64, to: Int64, overlapping: Bool) -> [SeriesRow] {
        guard descriptors[descriptor.key] == descriptor, let levels = vitals[descriptor.key] else { return [] }
        var rows: [SeriesRow] = []
        for (level, tier) in vitalsTiers.tiers.enumerated() {
            let width = tier.widthMilliseconds
            let low = overlapping ? from - width + 1 : from
            for (t, bucket) in levels[level] where t >= low && t < to {
                rows.append(SeriesRow(t: t, width: width, bucket: bucket))
            }
        }
        return rows.sorted { $0.t < $1.t }
    }

    func usageRows(_ measure: OwnerMeasure, from: Int64, to: Int64, overlapping: Bool) -> [UsageRow] {
        guard let levels = usage[measure] else { return [] }
        var rows: [UsageRow] = []
        for (level, tier) in ownerTiers.tiers.enumerated() {
            let width = tier.widthMilliseconds
            let low = overlapping ? from - width + 1 : from
            for (t, slots) in levels[level] where t >= low && t < to {
                for (slot, bucket) in slots { rows.append(UsageRow(t: t, width: width, slot: slot, bucket: bucket)) }
            }
        }
        return rows.sorted { ($0.t, $0.slot) < ($1.t, $1.slot) }
    }

    func usageRows(_ measure: OwnerMeasure, containing t: Int64) -> [UsageRow] {
        guard let levels = usage[measure] else { return [] }
        var rows: [UsageRow] = []
        for (level, tier) in ownerTiers.tiers.enumerated() {
            let start = TimeMath.alignDown(t, tier.widthMilliseconds)
            for (slot, bucket) in levels[level][start] ?? [:] {
                rows.append(UsageRow(t: start, width: tier.widthMilliseconds, slot: slot, bucket: bucket))
            }
        }
        return rows
    }

    func owner(_ slot: Int64) -> Owner? { names[slot] }

    func gaps(from: Int64, to: Int64) -> [Gap] {
        gapList.filter { TimeMath.milliseconds($0.end) > from && TimeMath.milliseconds($0.start) < to }
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    func markers(from: Int64, to: Int64, kinds: Set<MarkerKind>) -> [Marker] {
        markerList.enumerated()
            .filter {
                let t = TimeMath.milliseconds($0.element.time)
                return t >= from && t < to && (kinds.isEmpty || kinds.contains($0.element.kind))
            }
            .sorted { (TimeMath.milliseconds($0.element.time), $0.offset) < (TimeMath.milliseconds($1.element.time), $1.offset) }
            .map(\.element)
    }
}

/// History kept only in memory, with the same tiers, top-owner rule and answers as the
/// database. The app can use it when the database cannot be opened, and tests use it as an
/// independent reference for the SQLite store.
public actor InMemoryHistory: HistoryWriting, HistoryQuerying {
    private var tables: MemoryTables

    /// Creates an empty history with the given tiers and number of owners kept by name.
    public init(vitalsTiers: TierLadder = .vitals, ownerTiers: TierLadder = .owners, topOwners: Int = 10) {
        tables = MemoryTables(vitalsTiers: vitalsTiers, ownerTiers: ownerTiers, topN: topOwners)
    }

    /// Adds one vitals sample.
    public func record(_ sample: VitalsSample) { tables.record(sample) }
    /// Adds one usage sample.
    public func record(_ sample: UsageSample) { tables.record(sample) }
    /// Records a stretch with no samples.
    public func recordGap(_ gap: Gap) { tables.addGap(gap) }
    /// Adds a marker.
    public func addMarker(_ marker: Marker) { tables.addMarker(marker) }
    /// Closes the usage interval still open.
    public func flush() { tables.closeUsage(force: true) }
    /// End time of the newest sample.
    public func newestSampleTime() -> Date? { tables.newest.map(TimeMath.date) }
    /// Sums aged data into coarser tiers and drops data past the last tier.
    public func maintain() { tables.maintain() }

    /// See `HistoryQuerying.series(_:in:step:)`.
    public func series(_ descriptor: SeriesDescriptor, in range: DateInterval, step: TimeInterval) throws -> SeriesResult {
        try QueryFront.series(tables, descriptor, in: range, step: step)
    }

    /// See `HistoryQuerying.stackedOwners(_:in:step:top:)`.
    public func stackedOwners(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) throws -> StackedOwners {
        try QueryFront.stacked(tables, measure, in: range, step: step, top: top)
    }

    /// See `HistoryQuerying.ranking(_:at:limit:)`.
    public func ranking(_ measure: OwnerMeasure, at time: Date, limit: Int) throws -> OwnerRanking? {
        try QueryFront.ranking(tables, measure, at: time, limit: limit)
    }

    /// See `HistoryQuerying.totals(_:in:)`.
    public func totals(_ descriptor: SeriesDescriptor, in range: DateInterval) throws -> SeriesTotals {
        try QueryFront.totals(tables, descriptor, in: range)
    }

    /// See `HistoryQuerying.ownerTotals(_:in:limit:)`.
    public func ownerTotals(_ measure: OwnerMeasure, in range: DateInterval, limit: Int) throws -> OwnerTotals {
        try QueryFront.ownerTotals(tables, measure, in: range, limit: limit)
    }

    /// See `HistoryQuerying.markers(in:kinds:)`.
    public func markers(in range: DateInterval, kinds: Set<MarkerKind>) -> [Marker] {
        let (a, b) = QueryFront.bounds(range)
        return tables.markers(from: a, to: b, kinds: kinds)
    }

    /// See `HistoryQuerying.gaps(in:)`.
    public func gaps(in range: DateInterval) -> [Gap] {
        let (a, b) = QueryFront.bounds(range)
        return tables.gaps(from: a, to: b)
    }

    /// Exact sum of a series over every tier; for checks.
    func storedSum(_ key: SeriesKey) -> Int64 {
        (tables.vitals[key] ?? []).flatMap(\.values).reduce(Int64(0)) { $0.saturatingAdd($1.sum) }
    }

    /// Exact sum of a measure's totals over every tier; for checks.
    func storedUsageTotal(_ measure: OwnerMeasure) -> Int64 {
        (tables.usage[measure] ?? []).flatMap(\.values).reduce(Int64(0)) { $0.saturatingAdd($1[OwnerSlot.total]?.sum ?? 0) }
    }

    /// Every interval, for invariant checks.
    func intervals(_ measure: OwnerMeasure) -> [[Int64: UsageSlots]] { tables.usage[measure] ?? [] }
}
