import Foundation
import SightglassEngine

/// Why the store started a fresh file instead of using the one it found.
public enum RecoveryReason: Sendable, Equatable {
    /// SQLite reported the file as damaged or not a database.
    case damaged(String)
    /// The file was written by a newer build of Sightglass.
    case newerSchema(found: Int, known: Int)
    /// No longer produced: a file with other bucket widths is re-bucketed in place (see
    /// `OpenReport.retiered`). Kept so existing code that matches on it still compiles.
    case tierWidthsChanged
}

/// What happened when the store opened its file.
public struct OpenReport: Sendable, Equatable {
    /// Set when the old file could not be used and a fresh one was started.
    public var recovered: RecoveryReason?
    /// Where the unusable file was moved. It is kept, never deleted, until the next recovery.
    public var movedAsideTo: URL?
    /// Schema version found in the file (0 for a new file).
    public var schemaVersionFound: Int
    /// Seconds spent in `quick_check`.
    public var integrityCheckSeconds: Double
    /// Set when the file used other bucket widths (the retention setting changed) and its rows
    /// were moved to the new tiers.
    public var retiered: Retiering?

    /// What moving rows to new tiers did.
    public struct Retiering: Sendable, Equatable {
        /// Rows whose tier number changed or that were summed into a coarser tier.
        public var movedRows: Int
        /// Rows of a width coarser than every new tier. Such rows only hold data older than the
        /// finer tiers keep, which the new, shorter retention drops anyway.
        public var droppedRows: Int
    }

    init(recovered: RecoveryReason?, movedAsideTo: URL?, schemaVersionFound: Int, integrityCheckSeconds: Double,
         retiered: Retiering? = nil) {
        self.recovered = recovered; self.movedAsideTo = movedAsideTo; self.schemaVersionFound = schemaVersionFound
        self.integrityCheckSeconds = integrityCheckSeconds; self.retiered = retiered
    }
}

/// What one maintenance pass did.
public struct MaintenanceReport: Sendable, Equatable {
    /// Rows summed into a coarser tier.
    public var rolledUpRows: Int
    /// Rows dropped because they were older than the last tier's retention or over the cap.
    public var droppedRows: Int
    /// Extra roll-up or drop steps taken to get under the storage cap.
    public var capSteps: Int
    /// Bytes used by live pages after the pass.
    public var usedBytes: Int64
    /// Size of the database file after the pass (without the write-ahead log).
    public var fileBytes: Int64
}

/// The single writer of a history database.
///
/// Samples are summed in memory into finest-tier buckets and written in one transaction per
/// flush, at most `flushIntervalSeconds` of sample time apart. `maintain()` sums aged data
/// into coarser tiers, drops data past the last tier and enforces the storage cap. Reads go
/// through `HistoryReader`, which uses its own connection so it never waits on writes.
///
/// The store never takes the app down: a damaged file is moved aside and a fresh one started,
/// and other write errors are kept in `lastError` while the samples stay in memory for the
/// next attempt.
public actor HistoryStore: HistoryWriting {
    /// The settings this store was opened with.
    public nonisolated let configuration: HistoryConfiguration
    /// What happened when the file was opened.
    public private(set) var openReport: OpenReport
    /// The last write error, if the last flush or maintenance failed.
    public private(set) var lastError: HistoryDatabaseError?
    /// How many times the file was found damaged while running and replaced.
    public private(set) var runtimeRecoveries = 0

    private var db: Connection?
    private var seriesIDs: [SeriesKey: (id: Int64, descriptor: SeriesDescriptor)]
    private var nextSeriesID: Int64
    private var ownerSlots: [SubjectID: Int64]
    private var ownerInfo: [Int64: SubjectInfo]
    private var nextOwnerSlot: Int64
    private var unsavedSeries: Set<SeriesKey> = []
    private var unsavedOwners: Set<Int64> = []
    private var seenOwners: [Int64: Int64] = [:]
    /// Process instances held in `ownerSlots`/`ownerInfo`, with when each was last recorded.
    /// Only processes recorded in the last `instanceCacheMilliseconds` stay in memory; older
    /// ones are looked up in the file when they come back (`slot(for:at:)`).
    private var cachedInstances: [Int64: Int64] = [:]
    private var lastInstancePruneMs: Int64?
    /// True once owners appeared in the file that this store did not number: pruning stops.
    private(set) var otherWriterSeen = false
    static let instanceCacheMilliseconds: Int64 = 10 * 60_000
    static let instancePruneEveryMilliseconds: Int64 = 10 * 60_000
    private var pendingVitals: [PendingKey: SeriesBucket] = [:]
    private var pendingUsage: [Int64: [ResolvedUsageSample]] = [:]
    private var pendingGaps: [Gap] = []
    private var pendingMarkers: [Marker] = []
    private var newestMs: Int64?
    /// Time of the usage sample recorded last; not the newest one ever after the clock is set back.
    private var latestUsageMs: Int64?
    private var lastFlushMs: Int64?
    private var closed = false
    /// Tests set this to make the next write fail as if SQLite had returned the error.
    var injectedWriteError: HistoryDatabaseError?

    /// Pending vitals buckets kept while writes fail before the oldest are dropped (about
    /// an hour of 30 series).
    private static let pendingLimit = 120_000

    struct PendingKey: Hashable {
        var series: Int64
        var t: Int64
    }

    /// Opens or creates the database at `configuration.fileURL`.
    ///
    /// Throws only when no database can be created at all (for example a read-only folder);
    /// the app can then fall back to `InMemoryHistory`.
    public init(configuration: HistoryConfiguration = HistoryConfiguration()) throws {
        self.configuration = configuration
        let opened = try Self.open(configuration)
        self.db = opened.connection
        self.openReport = opened.report
        let state = try Self.loadState(opened.connection)
        self.seriesIDs = state.series
        self.nextSeriesID = state.nextSeriesID
        self.ownerSlots = state.ownerSlots
        self.ownerInfo = state.ownerInfo
        self.nextOwnerSlot = state.nextOwnerSlot
        self.newestMs = state.newest
    }

    // MARK: Opening and recovery

    private struct Opened {
        var connection: Connection
        var report: OpenReport
    }

    private static func widths(_ ladder: TierLadder) -> String {
        ladder.tiers.map { String($0.widthMilliseconds) }.joined(separator: ",")
    }

    private static func open(_ configuration: HistoryConfiguration) throws -> Opened {
        let url = configuration.fileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var reason: RecoveryReason?
        var seconds = 0.0
        var found = 0
        do {
            let connection = try Connection(path: url.path)
            try configure(connection)
            if configuration.checkIntegrityOnOpen {
                let start = ContinuousClock.now
                let result = try connection.text("PRAGMA quick_check(1)") ?? "no result"
                seconds = Self.seconds(ContinuousClock.now - start)
                if result != "ok" { throw HistoryDatabaseError(code: 11, message: "quick_check: \(result)") }
            }
            found = try Schema.migrate(connection, migrations: configuration.migrations)
            try Schema.ensureIndexes(connection)
            let retiered = try reconcileWidths(connection, configuration)
            return Opened(connection: connection,
                          report: OpenReport(recovered: nil, movedAsideTo: nil, schemaVersionFound: found,
                                             integrityCheckSeconds: seconds, retiered: retiered))
        } catch let error as HistoryDatabaseError where error.isCorruption {
            reason = .damaged(error.message)
        } catch let error as Schema.NewerSchema {
            reason = .newerSchema(found: error.found, known: error.known)
        }
        // The connection above is released here; move the file aside and start again.
        let moved = try moveAside(url)
        let connection = try Connection(path: url.path)
        try configure(connection)
        try Schema.migrate(connection, migrations: configuration.migrations)
        try Schema.ensureIndexes(connection)
        _ = try reconcileWidths(connection, configuration)
        return Opened(connection: connection,
                      report: OpenReport(recovered: reason, movedAsideTo: moved, schemaVersionFound: found,
                                         integrityCheckSeconds: seconds))
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private static func configure(_ connection: Connection) throws {
        // Must come before the first table exists to take effect; harmless afterwards.
        try connection.execute("PRAGMA auto_vacuum = INCREMENTAL")
        let mode = try connection.text("PRAGMA journal_mode = WAL")
        guard mode?.lowercased() == "wal" else {
            throw HistoryDatabaseError(code: 1, message: "journal_mode is \(mode ?? "unknown"), not wal")
        }
        // The log is truncated back to 4 MB after each checkpoint, so one large roll-up does
        // not leave a large file behind.
        try connection.execute("""
            PRAGMA synchronous = NORMAL; PRAGMA temp_store = MEMORY; PRAGMA cache_size = -8000;
            PRAGMA journal_size_limit = 4194304
            """)
    }

    /// Records the widths in a new file. When an existing file uses other widths (the retention
    /// setting changed), moves its rows to the new tiers in one transaction instead of starting
    /// over: a width the new ladder keeps only changes its tier number; a removed width is summed
    /// into the next coarser kept width; a removed width coarser than every new one holds only
    /// data older than the new retention, and is dropped as that retention would.
    static func reconcileWidths(_ connection: Connection, _ configuration: HistoryConfiguration) throws -> OpenReport.Retiering? {
        var moved = 0, dropped = 0, changed = false
        let plans: [(key: String, table: String, column: String, ladder: TierLadder)] = [
            ("vitals_widths", "vitals", "series", configuration.vitalsTiers),
            ("owner_widths", "usage", "measure", configuration.ownerTiers),
        ]
        try connection.transaction {
            for plan in plans {
                let value = widths(plan.ladder)
                let read = try connection.statement("SELECT value FROM meta WHERE key = ?")
                read.bind(1, plan.key)
                let stored = try read.step() ? read.text(0) : nil
                read.reset()
                if let stored, stored != value {
                    let old = stored.split(separator: ",").compactMap { Int64($0) }
                    let result = try retier(connection, table: plan.table, from: old, to: plan.ladder, topN: configuration.topOwners)
                    moved += result.moved
                    dropped += result.dropped
                    changed = true
                }
                if stored != value {
                    let write = try connection.statement("INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value")
                    write.bind(1, plan.key).bind(2, value)
                    try write.run()
                }
            }
        }
        return changed ? OpenReport.Retiering(movedRows: moved, droppedRows: dropped) : nil
    }

    /// Moves one table's rows from the `old` widths (by tier number) to the new ladder.
    private static func retier(_ db: Connection, table: String, from old: [Int64], to ladder: TierLadder,
                               topN: Int) throws -> (moved: Int, dropped: Int) {
        let new = ladder.tiers.map(\.widthMilliseconds)
        // Park every old tier at 1000 + its number, so renumbering never collides.
        try db.execute("UPDATE \(table) SET level = level + 1000")
        var moved = 0, dropped = 0
        for (level, width) in old.enumerated() {
            let parked = 1_000 + level
            if let target = new.firstIndex(of: width) {
                try db.execute("UPDATE \(table) SET level = \(target) WHERE level = \(parked)")
                moved += Int(db.changes())
            } else if let target = new.firstIndex(where: { $0 > width && $0 % width == 0 }) {
                moved += try rollUp(db, table: table, parkedLevel: parked, into: target, width: new[target], topN: topN)
            } else {
                try db.execute("DELETE FROM \(table) WHERE level = \(parked)")
                dropped += Int(db.changes())
            }
        }
        // Rows of a tier number the old widths did not list (should not exist) are dropped too.
        try db.execute("DELETE FROM \(table) WHERE level >= 1000")
        dropped += Int(db.changes())
        return (moved, dropped)
    }

    /// Sums one parked tier into the new tier `target` of `width`, merging with rows already there.
    private static func rollUp(_ db: Connection, table: String, parkedLevel: Int, into target: Int, width: Int64, topN: Int) throws -> Int {
        var count = 0
        if table == "vitals" {
            let select = try db.statement("SELECT series, t, sum, dur, n, n_est, lo, hi, hi_t FROM vitals WHERE level = ?")
            select.bind(1, parkedLevel)
            var rows: [Int64: [(t: Int64, bucket: SeriesBucket)]] = [:]
            while try select.step() {
                rows[select.int64(0), default: []].append((select.int64(1), SeriesBucket(
                    sum: select.int64(2), durationNanoseconds: select.int64(3), count: select.int64(4), estimatedCount: select.int64(5),
                    minimum: select.double(6), maximum: select.double(7), maximumAtMilliseconds: select.int64(8))))
                count += 1
            }
            select.reset()
            let upsert = try db.statement(upsertVitals)
            for (series, list) in rows {
                for (t, b) in Rollup.series(list, to: width) {
                    upsert.bind(1, series).bind(2, target).bind(3, t).bind(4, b.sum).bind(5, b.durationNanoseconds).bind(6, b.count)
                        .bind(7, b.estimatedCount).bind(8, b.minimum).bind(9, b.maximum).bind(10, b.maximumAtMilliseconds)
                    try upsert.run()
                }
            }
        } else {
            let select = try db.statement("SELECT measure, t, owner, sum, dur, n, n_est, hi, hi_t FROM usage WHERE level = ?")
            select.bind(1, parkedLevel)
            var rows: [Int64: [Int64: UsageSlots]] = [:]
            while try select.step() {
                rows[select.int64(0), default: [:]][select.int64(1), default: [:]][select.int64(2)] = UsageBucket(
                    sum: select.int64(3), durationNanoseconds: select.int64(4), count: select.int64(5), estimatedCount: select.int64(6),
                    maximum: select.double(7), maximumAtMilliseconds: select.int64(8))
                count += 1
            }
            select.reset()
            let existing = try db.statement("SELECT owner, sum, dur, n, n_est, hi, hi_t FROM usage WHERE measure = ? AND level = ? AND t = ?")
            let delete = try db.statement("DELETE FROM usage WHERE measure = ? AND level = ? AND t = ?")
            let insert = try db.statement("INSERT INTO usage(measure, level, t, owner, sum, dur, n, n_est, hi, hi_t) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")
            for (measure, intervals) in rows {
                for (t, slots) in Rollup.usage(intervals.map { (t: $0.key, slots: $0.value) }, to: width, topN: topN) {
                    var merged = slots
                    existing.bind(1, measure).bind(2, target).bind(3, t)
                    var found: UsageSlots = [:]
                    while try existing.step() {
                        found[existing.int64(0)] = UsageBucket(sum: existing.int64(1), durationNanoseconds: existing.int64(2),
                                                               count: existing.int64(3), estimatedCount: existing.int64(4),
                                                               maximum: existing.double(5), maximumAtMilliseconds: existing.int64(6))
                    }
                    existing.reset()
                    if !found.isEmpty {
                        Rollup.merge(&merged, found)
                        merged = Rollup.trim(merged, topN: topN)
                        delete.bind(1, measure).bind(2, target).bind(3, t)
                        try delete.run()
                    }
                    for (slot, b) in merged {
                        insert.bind(1, measure).bind(2, target).bind(3, t).bind(4, slot).bind(5, b.sum).bind(6, b.durationNanoseconds)
                            .bind(7, b.count).bind(8, b.estimatedCount).bind(9, b.maximum).bind(10, b.maximumAtMilliseconds)
                        try insert.run()
                    }
                }
            }
        }
        try db.execute("DELETE FROM \(table) WHERE level = \(parkedLevel)")
        return count
    }

    /// Moves the file and its log aside as `<name>.damaged.sqlite`, replacing an older copy.
    private static func moveAside(_ url: URL) throws -> URL? {
        let fm = FileManager.default
        let target = url.deletingPathExtension().appendingPathExtension("damaged.sqlite")
        guard fm.fileExists(atPath: url.path) else { return nil }
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: url.path + suffix)
            let to = URL(fileURLWithPath: target.path + suffix)
            if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
            if fm.fileExists(atPath: from.path) { try fm.moveItem(at: from, to: to) }
        }
        return target
    }

    private struct LoadedState {
        var series: [SeriesKey: (id: Int64, descriptor: SeriesDescriptor)] = [:]
        var nextSeriesID: Int64 = 1
        var ownerSlots: [SubjectID: Int64] = [:]
        var ownerInfo: [Int64: SubjectInfo] = [:]
        var nextOwnerSlot: Int64 = 1
        var newest: Int64?
    }

    private static func loadState(_ db: Connection) throws -> LoadedState {
        var state = LoadedState()
        let series = try db.statement("SELECT id, key, kind, unit FROM series")
        while try series.step() {
            guard let key = series.text(1), let kind = SeriesKind(rawValue: Int(series.int64(2))),
                  let unit = HistoryUnit(rawValue: Int(series.int64(3))) else { continue }
            let id = series.int64(0)
            state.series[SeriesKey(rawValue: key)] = (id, SeriesDescriptor(key: SeriesKey(rawValue: key), kind: kind, unit: unit))
            state.nextSeriesID = max(state.nextSeriesID, id + 1)
        }
        series.reset()
        // Single process instances (tens of thousands after a day) stay in the file: they are
        // looked up when recorded again, so launch neither reads nor holds them all.
        state.nextOwnerSlot = max(1, (try db.integer("SELECT max(id) FROM owners") ?? 0) + 1)
        let owners = try db.statement("SELECT id, kind, key, name, bundle_path FROM owners WHERE kind != ?")
        owners.bind(1, SubjectInfo.processKind)
        while try owners.step() {
            let slot = owners.int64(0)
            state.nextOwnerSlot = max(state.nextOwnerSlot, slot + 1)
            guard let kind = owners.text(1), let key = owners.text(2) else { continue }
            let info = SubjectInfo(kind: kind, key: key, name: owners.text(3) ?? key, bundlePath: owners.text(4))
            state.ownerSlots[info.identity] = slot
            state.ownerInfo[slot] = info
        }
        owners.reset()
        if let text = try db.text("SELECT value FROM meta WHERE key = 'newest'"), let value = Int64(text) {
            state.newest = value
        }
        return state
    }

    /// Replaces a file found damaged while running with a fresh one and keeps going.
    private func recoverInPlace(_ error: HistoryDatabaseError) throws {
        db = nil
        let moved = try Self.moveAside(configuration.fileURL)
        let connection = try Connection(path: configuration.fileURL.path)
        try Self.configure(connection)
        try Schema.migrate(connection, migrations: configuration.migrations)
        // As when opening: without it the fresh file has no index for the minute's look-up of
        // stale process instances until the next launch.
        try Schema.ensureIndexes(connection)
        _ = try Self.reconcileWidths(connection, configuration)
        db = connection
        runtimeRecoveries += 1
        openReport.recovered = .damaged(error.message)
        openReport.movedAsideTo = moved
        // Owners and series keep their numbers; write them all into the new file.
        unsavedSeries = Set(seriesIDs.keys)
        unsavedOwners = Set(ownerInfo.keys)
    }

    // MARK: Writing

    private func seriesID(_ descriptor: SeriesDescriptor) -> Int64? {
        if let known = seriesIDs[descriptor.key] {
            // A key's kind and unit are fixed once stored; a mismatched value is refused.
            return known.descriptor == descriptor ? known.id : nil
        }
        let id = nextSeriesID
        nextSeriesID += 1
        seriesIDs[descriptor.key] = (id, descriptor)
        unsavedSeries.insert(descriptor.key)
        return id
    }

    private func slot(for owner: Owner, at time: Int64) -> Int64 {
        slot(for: SubjectInfo(owner), at: time)
    }

    private func slot(for subject: SubjectInfo, at time: Int64) -> Int64 {
        let slot: Int64
        if subject.kind == SubjectInfo.processKind, ownerSlots[subject.identity] == nil, let stored = storedInstance(subject) {
            ownerSlots[subject.identity] = stored.slot
            ownerInfo[stored.slot] = stored.info
        }
        if let known = ownerSlots[subject.identity] {
            slot = known
            if let info = ownerInfo[known], info.name != subject.name || info.bundlePath != subject.bundlePath {
                ownerInfo[known] = subject
                unsavedOwners.insert(known)
            }
        } else {
            slot = nextOwnerSlot
            nextOwnerSlot += 1
            ownerSlots[subject.identity] = slot
            ownerInfo[slot] = subject
            unsavedOwners.insert(slot)
        }
        seenOwners[slot] = max(seenOwners[slot] ?? .min, time)
        if subject.kind == SubjectInfo.processKind { cachedInstances[slot] = max(cachedInstances[slot] ?? .min, time) }
        return slot
    }

    /// A process instance already in the file, by its identity (the UNIQUE(kind, key) index).
    private func storedInstance(_ subject: SubjectInfo) -> (slot: Int64, info: SubjectInfo)? {
        guard let db, let s = try? db.statement("SELECT id, name, bundle_path FROM owners WHERE kind = ? AND key = ?") else { return nil }
        s.bind(1, subject.kind).bind(2, subject.key)
        defer { s.reset() }
        guard (try? s.step()) == true else { return nil }
        return (s.int64(0), SubjectInfo(kind: subject.kind, key: subject.key, name: s.text(1) ?? subject.key, bundlePath: s.text(2)))
    }

    /// Lets go of process instances not recorded for a while; they stay in the file.
    private func evictInstances(olderThan cutoff: Int64) {
        for (slot, seen) in cachedInstances where seen < cutoff && !unsavedOwners.contains(slot) {
            if let info = ownerInfo.removeValue(forKey: slot) { ownerSlots[info.identity] = nil }
            cachedInstances[slot] = nil
        }
    }

    /// Deletes process instances that no kept usage row refers to and that were last seen
    /// before the finest owner tier ends: coarser tiers keep only the top owners per bucket,
    /// so the rest have no data left. Bounds the owners table by the history kept.
    @discardableResult
    func pruneInstances(_ db: Connection, newest: Int64) throws -> Int {
        let fine = configuration.ownerTiers.tiers[0]
        let cutoff = newest - fine.retentionMilliseconds
        var referenced = Set<Int64>()
        let used = try db.statement("SELECT DISTINCT owner FROM usage WHERE measure IN (?, ?)")
        used.bind(1, UsageKey.processes(.cpuTime).code).bind(2, UsageKey.processes(.memory).code)
        while try used.step() { referenced.insert(used.int64(0)) }
        used.reset()
        let candidates = try db.statement("SELECT id FROM owners WHERE kind = ? AND last_seen < ?")
        candidates.bind(1, SubjectInfo.processKind).bind(2, cutoff)
        var gone: [Int64] = []
        while try candidates.step() {
            let slot = candidates.int64(0)
            if !referenced.contains(slot) { gone.append(slot) }
        }
        candidates.reset()
        let delete = try db.statement("DELETE FROM owners WHERE id = ?")
        var deleted: [Int64] = []
        for slot in gone where !unsavedOwners.contains(slot) {
            delete.bind(1, slot)
            try delete.run()
            deleted.append(slot)
        }
        // The foreign-key check: no kept usage row may lose its owner. Process instances appear
        // only in the two process measures, whose owners are `referenced`, read in this same
        // transaction; a deleted owner among them rolls every deletion back. (A full scan of
        // the usage table before and after cost about 17 ms each on a 38 MB file.)
        if deleted.contains(where: referenced.contains) {
            throw HistoryDatabaseError(code: 19, message: "pruning would orphan usage rows; nothing was pruned")
        }
        for slot in deleted {
            if let info = ownerInfo.removeValue(forKey: slot) { ownerSlots[info.identity] = nil }
            cachedInstances[slot] = nil
            seenOwners[slot] = nil
        }
        return deleted.count
    }

    /// Adds one vitals sample.
    public func record(_ sample: VitalsSample) {
        guard !closed, let sample = Rollup.validated(sample) else { return }
        for (descriptor, t, bucket) in Rollup.buckets(for: sample, width: configuration.vitalsTiers.baseWidthMilliseconds) {
            guard let id = seriesID(descriptor) else { continue }
            pendingVitals[PendingKey(series: id, t: t)].merge(bucket)
        }
        noteSample(TimeMath.milliseconds(sample.time))
    }

    /// Adds one usage sample. Pass every owner; the store keeps the top owners and "other".
    public func record(_ sample: UsageSample) {
        guard !closed else { return }
        let time = TimeMath.milliseconds(sample.time)
        guard let resolved = Rollup.resolve(sample, slot: { slot(for: $0, at: time) },
                                            worktreeSlot: { slot(for: SubjectInfo($0), at: time) },
                                            processSlot: { slot(for: SubjectInfo($0), at: time) }) else { return }
        let start = TimeMath.alignDown(resolved.timeMilliseconds, configuration.ownerTiers.baseWidthMilliseconds)
        pendingUsage[start, default: []].append(resolved)
        latestUsageMs = resolved.timeMilliseconds
        noteSample(resolved.timeMilliseconds)
    }

    /// Records a stretch with no samples.
    public func recordGap(_ gap: Gap) {
        guard !closed, gap.end > gap.start else { return }
        pendingGaps.append(gap)
    }

    /// Adds a marker.
    public func addMarker(_ marker: Marker) {
        guard !closed else { return }
        pendingMarkers.append(marker)
    }

    /// End time of the newest sample written or held.
    public func newestSampleTime() -> Date? { newestMs.map(TimeMath.date) }

    private func noteSample(_ time: Int64) {
        newestMs = max(newestMs ?? .min, time)
        guard let last = lastFlushMs else {
            lastFlushMs = time
            return
        }
        let interval = Int64(configuration.flushIntervalSeconds * 1_000)
        if time - last >= interval || time < last - interval {
            flushPending(force: false)
            // Counted from this sample, not from the newest one ever stored: after the clock is
            // set back, every sample lies before the newest and each would be written on its own.
            lastFlushMs = time
        }
    }

    /// Writes everything held in memory, including the usage interval still open.
    public func flush() {
        flushPending(force: true)
    }

    private func flushPending(force: Bool) {
        lastFlushMs = newestMs
        do {
            try writePending(force: force)
            lastError = nil
        } catch let error as HistoryDatabaseError {
            lastError = error
            if error.isCorruption, (try? recoverInPlace(error)) != nil {
                do { try writePending(force: force); lastError = nil } catch let again as HistoryDatabaseError { lastError = again } catch {}
            }
            if pendingVitals.count > Self.pendingLimit {
                // Writes keep failing; keep the newest hour rather than grow without bound.
                let cutoff = (newestMs ?? 0) - 3_600_000
                let dropped = pendingVitals.keys.filter { $0.t < cutoff }
                if let first = dropped.map(\.t).min() {
                    pendingGaps.append(Gap(start: TimeMath.date(first), end: TimeMath.date(cutoff), reason: .stalled))
                }
                for key in dropped { pendingVitals[key] = nil }
                for t in pendingUsage.keys where t < cutoff { pendingUsage[t] = nil }
            }
        } catch {
            lastError = HistoryDatabaseError(code: 1, message: String(describing: error))
        }
    }

    private static let upsertVitals = """
        INSERT INTO vitals(series, level, t, sum, dur, n, n_est, lo, hi, hi_t) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(series, level, t) DO UPDATE SET
            sum = sum + excluded.sum, dur = dur + excluded.dur, n = n + excluded.n, n_est = n_est + excluded.n_est,
            lo = min(lo, excluded.lo),
            hi_t = CASE WHEN excluded.hi > hi OR (excluded.hi = hi AND excluded.hi_t < hi_t) THEN excluded.hi_t ELSE hi_t END,
            hi = max(hi, excluded.hi)
        """

    private func connection() throws -> Connection {
        guard let db else { throw HistoryDatabaseError(code: 21, message: "the store is closed") }
        return db
    }

    private func writePending(force: Bool) throws {
        if let injected = injectedWriteError {
            injectedWriteError = nil
            throw injected
        }
        let db = try connection()
        let base = configuration.ownerTiers.baseWidthMilliseconds
        // Every interval is closed except the one the last sweep fell into. Judged by the newest
        // sweep ever recorded, every interval after the clock was set back counted as closed while
        // it was still filling, and was written, merged and trimmed again at each flush.
        let open = latestUsageMs.map { TimeMath.alignDown($0, base) }
        let closedIntervals = pendingUsage.keys.filter { force || $0 != open }.sorted()
        guard !pendingVitals.isEmpty || !closedIntervals.isEmpty || !pendingGaps.isEmpty || !pendingMarkers.isEmpty
            || !unsavedOwners.isEmpty || !unsavedSeries.isEmpty else { return }
        // `saveRegistry` forgets what it has written; when the transaction is rolled back those
        // rows are not in the file, so they are marked unsaved again. Without this a write that
        // failed once (a full disk) left its new series and owners without a row for good: the
        // reader could not find the series or name the owner.
        let registrySeries = unsavedSeries
        var registryOwners = unsavedOwners
        do {
            try db.transaction {
                try saveRegistry(db)
                let upsert = try db.statement(Self.upsertVitals)
                for (key, b) in pendingVitals {
                    try bindVitals(upsert, series: key.series, level: 0, t: key.t, b).run()
                }
                for t in closedIntervals {
                    for key in UsageKey.all {
                        guard let slots = Rollup.close(pendingUsage[t] ?? [], key: key, topN: configuration.topOwners) else { continue }
                        try replaceUsage(db, key: key, level: 0, t: t, adding: slots)
                    }
                }
                let gap = try db.statement("INSERT OR IGNORE INTO gaps(start, \"end\", reason) VALUES (?, ?, ?)")
                for g in pendingGaps {
                    gap.bind(1, TimeMath.milliseconds(g.start)).bind(2, TimeMath.milliseconds(g.end)).bind(3, g.reason.rawValue)
                    try gap.run()
                }
                let marker = try db.statement("INSERT INTO markers(t, kind, series, owner, value, detail) VALUES (?, ?, ?, ?, ?, ?)")
                for m in pendingMarkers {
                    let owner = m.owner.map { slot(for: $0, at: TimeMath.milliseconds(m.time)) }
                    marker.bind(1, TimeMath.milliseconds(m.time)).bind(2, m.kind.rawValue).bind(3, m.series?.rawValue)
                        .bind(4, owner).bind(5, m.value).bind(6, m.detail)
                    try marker.run()
                }
                // Owners named only by markers are saved too.
                registryOwners.formUnion(unsavedOwners)
                try saveRegistry(db)
                if let newestMs {
                    let meta = try db.statement("INSERT INTO meta(key, value) VALUES ('newest', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value")
                    meta.bind(1, String(newestMs))
                    try meta.run()
                }
            }
        } catch {
            unsavedSeries.formUnion(registrySeries)
            unsavedOwners.formUnion(registryOwners)
            throw error
        }
        pendingVitals.removeAll(keepingCapacity: true)
        for t in closedIntervals { pendingUsage[t] = nil }
        pendingGaps.removeAll()
        pendingMarkers.removeAll()
    }

    private func saveRegistry(_ db: Connection) throws {
        if !unsavedSeries.isEmpty {
            let s = try db.statement("INSERT OR REPLACE INTO series(id, key, kind, unit) VALUES (?, ?, ?, ?)")
            for key in unsavedSeries.sorted() {
                guard let entry = seriesIDs[key] else { continue }
                s.bind(1, entry.id).bind(2, key.rawValue).bind(3, entry.descriptor.kind.rawValue).bind(4, entry.descriptor.unit.rawValue)
                try s.run()
            }
            unsavedSeries.removeAll()
        }
        if !unsavedOwners.isEmpty {
            let s = try db.statement("""
                INSERT INTO owners(id, kind, key, name, bundle_path, first_seen, last_seen) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name = excluded.name, bundle_path = excluded.bundle_path,
                    last_seen = max(last_seen, excluded.last_seen)
                """)
            for slot in unsavedOwners.sorted() {
                guard let owner = ownerInfo[slot] else { continue }
                let seen = seenOwners[slot] ?? newestMs ?? 0
                s.bind(1, slot).bind(2, owner.kind).bind(3, owner.key).bind(4, owner.name)
                    .bind(5, owner.bundlePath).bind(6, seen).bind(7, seen)
                try s.run()
            }
            unsavedOwners.removeAll()
        }
    }

    @discardableResult
    private func bindVitals(_ s: Statement, series: Int64, level: Int, t: Int64, _ b: SeriesBucket) -> Statement {
        s.bind(1, series).bind(2, level).bind(3, t).bind(4, b.sum).bind(5, b.durationNanoseconds).bind(6, b.count)
            .bind(7, b.estimatedCount).bind(8, b.minimum).bind(9, b.maximum).bind(10, b.maximumAtMilliseconds)
    }

    private func readUsage(_ db: Connection, key: UsageKey, level: Int, t: Int64) throws -> UsageSlots {
        let s = try db.statement("SELECT owner, sum, dur, n, n_est, hi, hi_t FROM usage WHERE measure = ? AND level = ? AND t = ?")
        s.bind(1, key.code).bind(2, level).bind(3, t)
        defer { s.reset() }
        var slots: UsageSlots = [:]
        while try s.step() {
            slots[s.int64(0)] = UsageBucket(sum: s.int64(1), durationNanoseconds: s.int64(2), count: s.int64(3),
                                            estimatedCount: s.int64(4), maximum: s.double(5), maximumAtMilliseconds: s.int64(6))
        }
        return slots
    }

    /// Writes one interval's rows, merging with rows already stored for it (a late sample
    /// after the clock was set back) and trimming again so "other" absorbs the excess.
    private func replaceUsage(_ db: Connection, key: UsageKey, level: Int, t: Int64, adding slots: UsageSlots) throws {
        var rows = slots
        let existing = try readUsage(db, key: key, level: level, t: t)
        if !existing.isEmpty {
            Rollup.merge(&rows, existing)
            rows = Rollup.trim(rows, topN: configuration.topOwners)
            let delete = try db.statement("DELETE FROM usage WHERE measure = ? AND level = ? AND t = ?")
            delete.bind(1, key.code).bind(2, level).bind(3, t)
            try delete.run()
        }
        let insert = try db.statement("INSERT INTO usage(measure, level, t, owner, sum, dur, n, n_est, hi, hi_t) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")
        for (slot, b) in rows {
            insert.bind(1, key.code).bind(2, level).bind(3, t).bind(4, slot).bind(5, b.sum)
                .bind(6, b.durationNanoseconds).bind(7, b.count).bind(8, b.estimatedCount).bind(9, b.maximum)
                .bind(10, b.maximumAtMilliseconds)
            try insert.run()
        }
    }

    // MARK: Maintenance

    /// Sums aged data into coarser tiers, drops data past the last tier, and enforces the
    /// storage cap. Retention is measured back from the newest stored sample, not from the
    /// wall clock at maintenance time; samples recorded under a clock set far forward therefore
    /// age older history early. Call it about once a minute.
    @discardableResult
    public func maintain() -> MaintenanceReport {
        flushPending(force: false)
        var report = MaintenanceReport(rolledUpRows: 0, droppedRows: 0, capSteps: 0, usedBytes: 0, fileBytes: 0)
        do {
            report = try runMaintenance()
            lastError = nil
        } catch let error as HistoryDatabaseError {
            lastError = error
            if error.isCorruption { try? recoverInPlace(error) }
        } catch {
            lastError = HistoryDatabaseError(code: 1, message: String(describing: error))
        }
        return report
    }

    private func runMaintenance() throws -> MaintenanceReport {
        let db = try connection()
        var report = MaintenanceReport(rolledUpRows: 0, droppedRows: 0, capSteps: 0, usedBytes: 0, fileBytes: 0)
        guard let newest = newestMs else {
            report.usedBytes = try db.usedBytes()
            report.fileBytes = try db.fileBytes()
            return report
        }
        try db.transaction {
            try updateHourly(db, newest: newest)
            for level in 0..<(configuration.vitalsTiers.count - 1) {
                let tiers = configuration.vitalsTiers.tiers
                let cutoff = TimeMath.alignDown(newest - tiers[level].retentionMilliseconds, tiers[level + 1].widthMilliseconds)
                report.rolledUpRows += try rollUpVitals(db, level: level, before: cutoff)
            }
            for level in 0..<(configuration.ownerTiers.count - 1) {
                let tiers = configuration.ownerTiers.tiers
                let cutoff = TimeMath.alignDown(newest - tiers[level].retentionMilliseconds, tiers[level + 1].widthMilliseconds)
                report.rolledUpRows += try rollUpUsage(db, level: level, before: cutoff)
            }
            try saveSeen(db)
            // Another writer (a copy from before the recorder lock) numbers owners on its own: when
            // the file holds owners numbered past ours, take numbers after theirs and do not prune,
            // since its pending rows may refer to instances no stored row refers to yet.
            let stored = try db.integer("SELECT max(id) FROM owners") ?? 0
            if stored >= nextOwnerSlot {
                nextOwnerSlot = stored + 1
                otherWriterSeen = true
            }
            report.droppedRows += try dropExpired(db, newest: newest)
            if !otherWriterSeen, lastInstancePruneMs.map({ newest - $0 >= Self.instancePruneEveryMilliseconds }) ?? true {
                report.droppedRows += try pruneInstances(db, newest: newest)
                lastInstancePruneMs = newest
            }
        }
        evictInstances(olderThan: newest - Self.instanceCacheMilliseconds)
        report.capSteps = try enforceCap(db, report: &report)
        // Give back free pages when a quarter of the file is free (after a big roll-up or a
        // cap eviction); in steady state freed pages are reused and nothing happens here.
        let pages = try db.integer("PRAGMA page_count") ?? 0
        let free = try db.integer("PRAGMA freelist_count") ?? 0
        if free > 256, free * 4 > pages { try db.execute("PRAGMA incremental_vacuum") }
        report.usedBytes = try db.usedBytes()
        report.fileBytes = try db.fileBytes()
        return report
    }

    /// Stores exact hour values for every hour completed since the last pass (at most 31 days
    /// back), before roll-up can trim owners out of coarse intervals; drops those past 31 days.
    private func updateHourly(_ db: Connection, newest: Int64) throws {
        let newestHour = TimeMath.alignDown(newest, Hourly.width)
        // An hour is complete once nothing of it is still held in memory: the last usage interval
        // of an hour stays open until the next sweep, a few seconds into the next hour, and an
        // hour value written before that would miss it for good.
        var oldestHeld = newest
        if let usage = pendingUsage.keys.min() { oldestHeld = min(oldestHeld, usage) }
        if let vitals = pendingVitals.keys.map(\.t).min() { oldestHeld = min(oldestHeld, vitals) }
        // Held back by one hour at most: an interval left open for longer (no sweeps at all) does
        // not stop the hours after it.
        let complete = max(TimeMath.alignDown(oldestHeld, Hourly.width), newestHour - Hourly.width)
        let keep = newestHour - Hourly.keep
        let done = Int64(try db.text("SELECT value FROM meta WHERE key = 'hourly_done'") ?? "") ?? keep
        let start = max(done, keep)
        if start < complete {
            let rows = SQLiteRowSource(db: db, vitalsTiers: configuration.vitalsTiers, ownerTiers: configuration.ownerTiers)
            let insert = try db.statement("INSERT OR REPLACE INTO hourly(subject, hour, sum, dur, n, n_est) VALUES (?, ?, ?, ?, ?, ?)")
            func write(_ code: Int64, _ value: HourValue) throws {
                insert.bind(1, code).bind(2, value.hour).bind(3, value.sum).bind(4, value.durationNanoseconds)
                    .bind(5, value.count).bind(6, value.estimatedCount)
                try insert.run()
            }
            for (key, entry) in seriesIDs {
                _ = key
                for value in Hourly.series(try rows.seriesRows(entry.descriptor, from: start, to: complete, overlapping: false)).values {
                    try write(entry.id, value)
                }
            }
            for key in UsageKey.all {
                for (slot, hours) in Hourly.usage(try rows.usageRows(key, from: start, to: complete, overlapping: false)) {
                    for value in hours.values { try write(SQLiteRowSource.usageCode(key, slot), value) }
                }
            }
            let meta = try db.statement("INSERT INTO meta(key, value) VALUES ('hourly_done', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value")
            meta.bind(1, String(complete))
            try meta.run()
        }
        let drop = try db.statement("DELETE FROM hourly WHERE hour < ?")
        drop.bind(1, keep)
        try drop.run()
    }

    private func saveSeen(_ db: Connection) throws {
        guard !seenOwners.isEmpty else { return }
        let s = try db.statement("UPDATE owners SET last_seen = max(last_seen, ?) WHERE id = ?")
        for (slot, seen) in seenOwners {
            s.bind(1, seen).bind(2, slot)
            try s.run()
        }
        seenOwners.removeAll(keepingCapacity: true)
    }

    private var seriesIDList: [Int64] { seriesIDs.values.map(\.id).sorted() }

    /// Moves vitals rows of `level` that start before `cutoff` into `level + 1`.
    private func rollUpVitals(_ db: Connection, level: Int, before cutoff: Int64) throws -> Int {
        let width = configuration.vitalsTiers.tiers[level + 1].widthMilliseconds
        let select = try db.statement("SELECT t, sum, dur, n, n_est, lo, hi, hi_t FROM vitals WHERE series = ? AND level = ? AND t < ?")
        let upsert = try db.statement(Self.upsertVitals)
        let delete = try db.statement("DELETE FROM vitals WHERE series = ? AND level = ? AND t < ?")
        var moved = 0
        for id in seriesIDList {
            select.bind(1, id).bind(2, level).bind(3, cutoff)
            var rows: [(t: Int64, bucket: SeriesBucket)] = []
            while try select.step() {
                rows.append((select.int64(0), SeriesBucket(sum: select.int64(1), durationNanoseconds: select.int64(2),
                                                            count: select.int64(3), estimatedCount: select.int64(4),
                                                            minimum: select.double(5), maximum: select.double(6),
                                                            maximumAtMilliseconds: select.int64(7))))
            }
            select.reset()
            guard !rows.isEmpty else { continue }
            for (t, bucket) in Rollup.series(rows, to: width) {
                try bindVitals(upsert, series: id, level: level + 1, t: t, bucket).run()
            }
            delete.bind(1, id).bind(2, level).bind(3, cutoff)
            try delete.run()
            moved += rows.count
        }
        return moved
    }

    /// Moves usage rows of `level` that start before `cutoff` into `level + 1`, keeping the
    /// top owners per coarse interval.
    private func rollUpUsage(_ db: Connection, level: Int, before cutoff: Int64) throws -> Int {
        let width = configuration.ownerTiers.tiers[level + 1].widthMilliseconds
        let select = try db.statement("SELECT t, owner, sum, dur, n, n_est, hi, hi_t FROM usage WHERE measure = ? AND level = ? AND t < ?")
        let delete = try db.statement("DELETE FROM usage WHERE measure = ? AND level = ? AND t < ?")
        var moved = 0
        for key in UsageKey.all {
            select.bind(1, key.code).bind(2, level).bind(3, cutoff)
            var intervals: [Int64: UsageSlots] = [:]
            while try select.step() {
                intervals[select.int64(0), default: [:]][select.int64(1)] = UsageBucket(
                    sum: select.int64(2), durationNanoseconds: select.int64(3), count: select.int64(4),
                    estimatedCount: select.int64(5), maximum: select.double(6), maximumAtMilliseconds: select.int64(7))
                moved += 1
            }
            select.reset()
            guard !intervals.isEmpty else { continue }
            let coarse = Rollup.usage(intervals.map { (t: $0.key, slots: $0.value) }, to: width, topN: configuration.topOwners)
            for (t, slots) in coarse.sorted(by: { $0.key < $1.key }) {
                try replaceUsage(db, key: key, level: level + 1, t: t, adding: slots)
            }
            delete.bind(1, key.code).bind(2, level).bind(3, cutoff)
            try delete.run()
        }
        return moved
    }

    private func dropExpired(_ db: Connection, newest: Int64) throws -> Int {
        var dropped = 0
        let lastVitals = configuration.vitalsTiers.tiers[configuration.vitalsTiers.count - 1]
        let vitalsCutoff = TimeMath.alignDown(newest - lastVitals.retentionMilliseconds, lastVitals.widthMilliseconds)
        let deleteVitals = try db.statement("DELETE FROM vitals WHERE series = ? AND level = ? AND t < ?")
        for id in seriesIDList {
            deleteVitals.bind(1, id).bind(2, configuration.vitalsTiers.count - 1).bind(3, vitalsCutoff)
            try deleteVitals.run()
            dropped += Int(db.changes())
        }
        let lastOwners = configuration.ownerTiers.tiers[configuration.ownerTiers.count - 1]
        let ownersCutoff = TimeMath.alignDown(newest - lastOwners.retentionMilliseconds, lastOwners.widthMilliseconds)
        let deleteUsage = try db.statement("DELETE FROM usage WHERE measure = ? AND level = ? AND t < ?")
        for key in UsageKey.all {
            deleteUsage.bind(1, key.code).bind(2, configuration.ownerTiers.count - 1).bind(3, ownersCutoff)
            try deleteUsage.run()
            dropped += Int(db.changes())
        }
        let oldest = min(vitalsCutoff, ownersCutoff)
        let gaps = try db.statement("DELETE FROM gaps WHERE \"end\" < ?")
        gaps.bind(1, oldest)
        try gaps.run()
        let markers = try db.statement("DELETE FROM markers WHERE t < ?")
        markers.bind(1, oldest)
        try markers.run()
        // Single processes come and go; forget the names of those no longer in any kept data.
        let stale = try db.statement("SELECT id FROM owners WHERE kind = ? AND last_seen < ?")
        stale.bind(1, SubjectInfo.processKind).bind(2, oldest)
        var gone: [Int64] = []
        while try stale.step() { gone.append(stale.int64(0)) }
        stale.reset()
        if !gone.isEmpty {
            let delete = try db.statement("DELETE FROM owners WHERE id = ?")
            for slot in gone {
                delete.bind(1, slot)
                try delete.run()
                if let info = ownerInfo.removeValue(forKey: slot) { ownerSlots[info.identity] = nil }
                seenOwners[slot] = nil
            }
        }
        return dropped
    }

    /// Oldest and newest bucket start at a level, over every series or measure.
    private func span(_ db: Connection, vitals: Bool, level: Int) throws -> (Int64, Int64)? {
        var low = Int64.max, high = Int64.min
        if vitals {
            let s = try db.statement("SELECT MIN(t), MAX(t) FROM vitals WHERE series = ? AND level = ?")
            for id in seriesIDList {
                s.bind(1, id).bind(2, level)
                if try s.step(), !s.isNull(0) { low = min(low, s.int64(0)); high = max(high, s.int64(1)) }
                s.reset()
            }
        } else {
            let s = try db.statement("SELECT MIN(t), MAX(t) FROM usage WHERE measure = ? AND level = ?")
            for key in UsageKey.all {
                s.bind(1, key.code).bind(2, level)
                if try s.step(), !s.isNull(0) { low = min(low, s.int64(0)); high = max(high, s.int64(1)) }
                s.reset()
            }
        }
        return low <= high ? (low, high) : nil
    }

    /// Gets the used size under the cap: first sums the oldest fine-grained data into the
    /// next tier early (detail is lost, totals are not), tier by tier, and only then drops
    /// the oldest data of the last tier.
    private func enforceCap(_ db: Connection, report: inout MaintenanceReport) throws -> Int {
        var steps = 0
        guard try db.usedBytes() > configuration.storageCapBytes else { return 0 }
        let levels = max(configuration.vitalsTiers.count, configuration.ownerTiers.count)
        for level in 0..<(levels - 1) {
            for fraction in [8, 4, 2, 1] {
                guard try db.usedBytes() > configuration.storageCapBytes else { break }
                try db.transaction {
                    if level < configuration.vitalsTiers.count - 1, let (low, high) = try span(db, vitals: true, level: level) {
                        let width = configuration.vitalsTiers.tiers[level + 1].widthMilliseconds
                        let cutoff = fraction == 1 ? high + width : TimeMath.alignDown(low + (high - low) / Int64(fraction), width) + width
                        report.rolledUpRows += try rollUpVitals(db, level: level, before: cutoff)
                    }
                    if level < configuration.ownerTiers.count - 1, let (low, high) = try span(db, vitals: false, level: level) {
                        let width = configuration.ownerTiers.tiers[level + 1].widthMilliseconds
                        let cutoff = fraction == 1 ? high + width : TimeMath.alignDown(low + (high - low) / Int64(fraction), width) + width
                        report.rolledUpRows += try rollUpUsage(db, level: level, before: cutoff)
                    }
                }
                steps += 1
            }
        }
        // Still over: drop the oldest coarse data, an eighth of what is left at a time.
        var rounds = 0
        while try db.usedBytes() > configuration.storageCapBytes, rounds < 64 {
            rounds += 1
            let vitalsLevel = configuration.vitalsTiers.count - 1
            let ownersLevel = configuration.ownerTiers.count - 1
            let vSpan = try span(db, vitals: true, level: vitalsLevel)
            let oSpan = try span(db, vitals: false, level: ownersLevel)
            guard vSpan != nil || oSpan != nil else { break }
            try db.transaction {
                if let (low, high) = vSpan {
                    let cutoff = low + max(configuration.vitalsTiers.tiers[vitalsLevel].widthMilliseconds, (high - low) / 8)
                    let s = try db.statement("DELETE FROM vitals WHERE series = ? AND level = ? AND t < ?")
                    for id in seriesIDList {
                        s.bind(1, id).bind(2, vitalsLevel).bind(3, cutoff)
                        try s.run()
                        report.droppedRows += Int(db.changes())
                    }
                }
                if let (low, high) = oSpan {
                    let cutoff = low + max(configuration.ownerTiers.tiers[ownersLevel].widthMilliseconds, (high - low) / 8)
                    let s = try db.statement("DELETE FROM usage WHERE measure = ? AND level = ? AND t < ?")
                    for key in UsageKey.all {
                        s.bind(1, key.code).bind(2, ownersLevel).bind(3, cutoff)
                        try s.run()
                        report.droppedRows += Int(db.changes())
                    }
                }
            }
            steps += 1
        }
        try db.execute("PRAGMA incremental_vacuum")
        return steps
    }

    // MARK: Lifecycle and checks

    /// A reader with its own connection. Readers see everything flushed so far.
    public func makeReader() throws -> HistoryReader {
        try HistoryReader(configuration: configuration)
    }

    /// Flushes, checkpoints the log into the main file and closes the connection.
    /// Later samples are ignored.
    public func close() {
        flushPending(force: true)
        try? db?.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        db = nil
        closed = true
    }

    /// Checks the stored invariants and returns a description of each violation (empty when
    /// all hold): every owner interval has exactly one total row, and the owners plus
    /// "other" equal that total exactly.
    public func verify() throws -> [String] {
        let db = try connection()
        let s = try db.statement("""
            SELECT measure, level, t,
                   SUM(CASE WHEN owner >= 0 THEN sum ELSE 0 END),
                   SUM(CASE WHEN owner = -1 THEN sum ELSE 0 END),
                   SUM(owner = -1)
            FROM usage GROUP BY measure, level, t
            HAVING SUM(CASE WHEN owner >= 0 THEN sum ELSE 0 END) != SUM(CASE WHEN owner = -1 THEN sum ELSE 0 END)
                OR SUM(owner = -1) != 1
            LIMIT 100
            """)
        defer { s.reset() }
        var problems: [String] = []
        while try s.step() {
            problems.append("measure \(s.int64(0)) level \(s.int64(1)) t \(s.int64(2)): owners+other \(s.int64(3)) total \(s.int64(4)) totals \(s.int64(5))")
        }
        return problems
    }

    /// Row counts per tier, for diagnostics and benchmarks.
    /// Usage rows whose owner has no row in `owners`: the reader cannot name them, so their data
    /// is lost to every query. Zero in a file only this store writes.
    func orphanUsageRows() throws -> Int { try Self.orphanCount(connection()) }

    static func orphanCount(_ db: Connection) throws -> Int {
        Int(try db.integer("SELECT count(*) FROM usage u WHERE u.owner > 0 AND NOT EXISTS (SELECT 1 FROM owners o WHERE o.id = u.owner)") ?? 0)
    }

    /// A one-time repair of usage rows that lost their owner row (two copies of the app wrote
    /// one file, one from before the recorder lock). Nothing in the file says whose they were,
    /// so they cannot be restored: they are removed, and how many is recorded in `meta`
    /// (`orphans_removed`) and returned, so the app can say so once.
    @discardableResult
    public func repairOrphans() throws -> Int {
        let db = try connection()
        if let done = try db.text("SELECT value FROM meta WHERE key = 'orphans_removed'") { return Int(done) ?? 0 }
        var removed = 0
        try db.transaction {
            try db.execute("DELETE FROM usage WHERE owner > 0 AND NOT EXISTS (SELECT 1 FROM owners o WHERE o.id = usage.owner)")
            removed = Int(db.changes())
            let s = try db.statement("INSERT OR REPLACE INTO meta(key, value) VALUES ('orphans_removed', ?)")
            s.bind(1, String(removed))
            try s.run()
        }
        return removed
    }

    /// Process instances held in memory (tests: the menu-bar-only memory bound).
    var heldInstanceCount: Int { ownerInfo.values.reduce(0) { $0 + ($1.kind == SubjectInfo.processKind ? 1 : 0) } }

    /// Process-instance rows in the file (tests: the owners table bound).
    func storedInstanceCount() throws -> Int {
        Int(try connection().integer("SELECT count(*) FROM owners WHERE kind = '\(SubjectInfo.processKind)'") ?? 0)
    }

    public func rowCounts() throws -> (vitals: [Int], usage: [Int]) {
        let db = try connection()
        var vitals: [Int] = [], usage: [Int] = []
        let v = try db.statement("SELECT COUNT(*) FROM vitals WHERE level = ?")
        for level in 0..<configuration.vitalsTiers.count {
            v.bind(1, level)
            vitals.append(try v.step() ? Int(v.int64(0)) : 0)
            v.reset()
        }
        let u = try db.statement("SELECT COUNT(*) FROM usage WHERE level = ?")
        for level in 0..<configuration.ownerTiers.count {
            u.bind(1, level)
            usage.append(try u.step() ? Int(u.int64(0)) : 0)
            u.reset()
        }
        return (vitals, usage)
    }

    /// Size of the database file and its write-ahead log, in bytes.
    public func diskBytes() -> Int64 {
        let fm = FileManager.default
        return ["", "-wal"].reduce(Int64(0)) { total, suffix in
            let size = (try? fm.attributesOfItem(atPath: configuration.fileURL.path + suffix)[.size] as? NSNumber)?.int64Value ?? 0
            return total + size
        }
    }

    /// Exact sum of a series over every stored tier; for checks.
    func storedSum(_ key: SeriesKey) throws -> Int64 {
        guard let id = seriesIDs[key]?.id else { return 0 }
        let s = try connection().statement("SELECT COALESCE(SUM(sum), 0) FROM vitals WHERE series = ?")
        s.bind(1, id)
        defer { s.reset() }
        return try s.step() ? s.int64(0) : 0
    }

    /// Exact sum of a measure's totals over every stored tier; for checks.
    func storedUsageTotal(_ measure: OwnerMeasure) throws -> Int64 {
        let s = try connection().statement("SELECT COALESCE(SUM(sum), 0) FROM usage WHERE measure = ? AND owner = -1")
        s.bind(1, measure.rawValue)
        defer { s.reset() }
        return try s.step() ? s.int64(0) : 0
    }

    /// Every stored bucket as text, in key order; for tests that compare whole databases.
    func dumpRows() throws -> [String] {
        let db = try connection()
        var out: [String] = []
        let v = try db.statement("SELECT series, level, t, sum, dur, n, n_est, lo, hi, hi_t FROM vitals ORDER BY series, level, t")
        while try v.step() {
            out.append("v \(v.int64(0)) \(v.int64(1)) \(v.int64(2)) \(v.int64(3)) \(v.int64(4)) \(v.int64(5)) \(v.int64(6)) \(v.double(7)) \(v.double(8)) \(v.int64(9))")
        }
        v.reset()
        let u = try db.statement("SELECT measure, level, t, owner, sum, dur, n, n_est, hi, hi_t FROM usage ORDER BY measure, level, t, owner")
        while try u.step() {
            out.append("u \(u.int64(0)) \(u.int64(1)) \(u.int64(2)) \(u.int64(3)) \(u.int64(4)) \(u.int64(5)) \(u.int64(6)) \(u.int64(7)) \(u.double(8)) \(u.int64(9))")
        }
        u.reset()
        return out
    }

    /// Makes the next write fail with `error`; for tests of the recovery path.
    func injectWriteError(_ error: HistoryDatabaseError) { injectedWriteError = error }

    /// Runs raw SQL on the writer connection; for tests that damage or inspect the file.
    func execute(_ sql: String) throws { try connection().execute(sql) }
}
