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
    private(set) var usage: [UsageKey: [[Int64: UsageSlots]]] = [:]
    private var slots: [SubjectID: Int64] = [:]
    private var names: [Int64: SubjectInfo] = [:]
    private var hourlyValues: [HourlySubject: [Int64: HourValue]] = [:]
    private var hourlyThrough: Int64?
    private var nextSlot: Int64 = 1
    private var pendingUsage: [Int64: [ResolvedUsageSample]] = [:]
    private var latestUsage: Int64?
    private(set) var newest: Int64?
    private var gapList: [Gap] = []
    private var markerList: [Marker] = []

    init(vitalsTiers: TierLadder, ownerTiers: TierLadder, topN: Int) {
        self.vitalsTiers = vitalsTiers; self.ownerTiers = ownerTiers; self.topN = max(1, topN)
    }

    // MARK: Writing

    mutating func slot(for owner: Owner) -> Int64 { slot(for: SubjectInfo(owner)) }

    mutating func slot(for subject: SubjectInfo) -> Int64 {
        if let known = slots[subject.identity] {
            names[known] = subject
            return known
        }
        let slot = nextSlot
        nextSlot += 1
        slots[subject.identity] = slot
        names[slot] = subject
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
        guard let resolved = Rollup.resolve(sample, slot: { resolve.slot(for: $0) },
                                            worktreeSlot: { resolve.slot(for: SubjectInfo($0)) },
                                            processSlot: { resolve.slot(for: SubjectInfo($0)) }) else { return }
        self = resolve
        let start = TimeMath.alignDown(resolved.timeMilliseconds, ownerTiers.baseWidthMilliseconds)
        pendingUsage[start, default: []].append(resolved)
        latestUsage = resolved.timeMilliseconds
        newest = max(newest ?? .min, resolved.timeMilliseconds)
        closeUsage(force: false)
    }

    mutating func closeUsage(force: Bool) {
        // Every interval but the one the last sweep fell into, as in `HistoryStore.writePending`.
        let open = latestUsage.map { TimeMath.alignDown($0, ownerTiers.baseWidthMilliseconds) }
        for t in pendingUsage.keys.sorted() where force || t != open {
            for key in UsageKey.all {
                guard let rows = Rollup.close(pendingUsage[t] ?? [], key: key, topN: topN) else { continue }
                put(rows, key: key, level: 0, t: t)
            }
            pendingUsage[t] = nil
        }
    }

    /// Adds rows to an interval, merging and trimming when it already has rows.
    private mutating func put(_ rows: UsageSlots, key: UsageKey, level: Int, t: Int64) {
        var levels = usage[key] ?? Array(repeating: [:], count: ownerTiers.count)
        if var existing = levels[level][t] {
            Rollup.merge(&existing, rows)
            levels[level][t] = Rollup.trim(existing, topN: topN)
        } else {
            levels[level][t] = rows
        }
        usage[key] = levels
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
        updateHourly(newest: newest)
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
        for measure in UsageKey.all {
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
                for (t, rows) in coarse { put(rows, key: measure, level: level + 1, t: t) }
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

    func usageRows(_ key: UsageKey, from: Int64, to: Int64, overlapping: Bool) -> [UsageRow] {
        guard let levels = usage[key] else { return [] }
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

    func usageRows(_ key: UsageKey, containing t: Int64) -> [UsageRow] {
        guard let levels = usage[key] else { return [] }
        var rows: [UsageRow] = []
        for (level, tier) in ownerTiers.tiers.enumerated() {
            let start = TimeMath.alignDown(t, tier.widthMilliseconds)
            for (slot, bucket) in levels[level][start] ?? [:] {
                rows.append(UsageRow(t: start, width: tier.widthMilliseconds, slot: slot, bucket: bucket))
            }
        }
        return rows
    }

    func owner(_ slot: Int64) -> Owner? { names[slot]?.owner }

    func slot(for subject: SubjectID) -> Int64? { slots[subject] }

    func subject(_ slot: Int64) -> SubjectInfo? { names[slot] }

    func findOwners(_ text: String) -> [Owner] {
        let needle = text.lowercased()
        return names.keys.sorted().compactMap { slot in
            guard let info = names[slot], info.name.lowercased().contains(needle) || info.key.lowercased().contains(needle) else { return nil }
            return info.owner
        }
    }

    func hasRows(from: Int64, to: Int64) -> Bool {
        descriptors.values.contains { !seriesRows($0, from: from, to: to, overlapping: true).isEmpty }
    }

    func hourly(_ subject: HourlySubject, from: Int64, to: Int64) -> [HourValue] {
        (hourlyValues[subject] ?? [:]).values.filter { $0.hour >= from && $0.hour < to }.sorted { $0.hour < $1.hour }
    }

    func hourlyDone() -> Int64? { hourlyThrough }

    /// Stores hour values for hours completed since the last pass, before roll-up can trim
    /// owners out of them; keeps 31 days. Same steps as `HistoryStore`.
    private mutating func updateHourly(newest: Int64) {
        // An hour whose last usage interval is still open is not complete yet; it is held back
        // by one hour at most, as in `HistoryStore`.
        let newestHour = TimeMath.alignDown(newest, Hourly.width)
        let complete = max(TimeMath.alignDown(min(newest, pendingUsage.keys.min() ?? newest), Hourly.width), newestHour - Hourly.width)
        let keep = newestHour - Hourly.keep
        let start = max(hourlyThrough ?? keep, keep)
        if start < complete {
            for (key, descriptor) in descriptors {
                for value in Hourly.series(seriesRows(descriptor, from: start, to: complete, overlapping: false)).values {
                    hourlyValues[.series(key), default: [:]][value.hour] = value
                }
            }
            for key in UsageKey.all {
                for (slot, hours) in Hourly.usage(usageRows(key, from: start, to: complete, overlapping: false)) {
                    for value in hours.values { hourlyValues[.usage(key, slot), default: [:]][value.hour] = value }
                }
            }
            hourlyThrough = complete
        }
        for subject in hourlyValues.keys { hourlyValues[subject] = hourlyValues[subject]?.filter { $0.key >= keep } }
    }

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
        (tables.usage[.owners(measure)] ?? []).flatMap(\.values).reduce(Int64(0)) { $0.saturatingAdd($1[OwnerSlot.total]?.sum ?? 0) }
    }

    /// Every interval, for invariant checks.
    func intervals(_ measure: OwnerMeasure, worktree: Bool = false) -> [[Int64: UsageSlots]] {
        tables.usage[UsageKey(measure: measure, worktree: worktree)] ?? []
    }

    /// See `HistoryQuerying.baseline(_:window:asOf:timeZone:)`.
    public func baseline(_ subject: BaselineSubject, window: BaselineWindow, asOf: Date, timeZone: TimeZone) throws -> Baseline {
        try QueryFront.baseline(tables, subject, window: window, asOf: asOf, timeZone: timeZone)
    }

    /// See `HistoryQuerying.sustained(_:above:minutes:in:)`.
    public func sustained(_ subject: BaselineSubject, above threshold: Double, minutes: Double,
                          in range: DateInterval) throws -> SustainedRun? {
        try QueryFront.sustained(tables, subject, above: threshold, minutes: minutes, in: range)
    }

    /// See `HistoryQuerying.receipt(_:in:)`.
    public func receipt(_ subject: ReceiptSubject, in range: DateInterval) throws -> Receipt {
        try QueryFront.receipt(tables, subject, in: range)
    }

    /// See `HistoryQuerying.ownerTimeline(_:in:step:top:)`.
    public func ownerTimeline(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) async throws -> OwnerTimeline {
        try QueryFront.ownerTimeline(tables, measure, in: range, step: step, top: top)
    }

    /// See `HistoryQuerying.findOwners(matching:)`.
    public func findOwners(matching text: String) async throws -> [Owner] { tables.findOwners(text) }

    /// See `HistoryQuerying.processTotals(_:in:limit:)`.
    public func processTotals(_ measure: OwnerMeasure, in range: DateInterval, limit: Int) async throws -> ProcessTotals {
        try QueryFront.processTotals(tables, measure, in: range, limit: limit)
    }

    /// See `HistoryQuerying.stackedProcesses(_:in:step:top:)`.
    public func stackedProcesses(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) async throws -> StackedProcesses {
        try QueryFront.stackedProcesses(tables, measure, in: range, step: step, top: top)
    }

    /// See `HistoryQuerying.hasHistory(in:)`.
    public func hasHistory(in range: DateInterval) async throws -> Bool {
        let (a, b) = QueryFront.bounds(range)
        return tables.hasRows(from: a, to: b)
    }

    /// See `HistoryQuerying.stackedWorktrees(_:in:step:top:)`.
    public func stackedWorktrees(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) async throws -> StackedWorktrees {
        try QueryFront.stackedWorktrees(tables, measure, in: range, step: step, top: top)
    }

    /// See `HistoryQuerying.replayFrames(series:measures:in:step:top:)`.
    public func replayFrames(series: [SeriesDescriptor], measures: [OwnerMeasure], in range: DateInterval,
                             step: TimeInterval, top: Int) throws -> [ReplayFrame] {
        try QueryFront.replay(tables, series: series, measures: measures, in: range, step: step, top: top)
    }
}
