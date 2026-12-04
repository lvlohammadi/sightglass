import Foundation
import SightglassEngine

/// Rows read from the database through one connection.
final class SQLiteRowSource: RowSource {
    let vitalsTiers: TierLadder
    let ownerTiers: TierLadder
    let db: Connection
    private var seriesIDs: [SeriesKey: Int64] = [:]
    private var owners: [Int64: Owner] = [:]

    init(db: Connection, vitalsTiers: TierLadder, ownerTiers: TierLadder) {
        self.db = db; self.vitalsTiers = vitalsTiers; self.ownerTiers = ownerTiers
    }

    private func seriesID(_ descriptor: SeriesDescriptor) throws -> Int64? {
        if let id = seriesIDs[descriptor.key] { return id }
        let s = try db.statement("SELECT id, kind, unit FROM series WHERE key = ?")
        s.bind(1, descriptor.key.rawValue)
        defer { s.reset() }
        // Only a stored series with the same kind and unit answers.
        guard try s.step(), Int(s.int64(1)) == descriptor.kind.rawValue, Int(s.int64(2)) == descriptor.unit.rawValue else {
            return nil
        }
        seriesIDs[descriptor.key] = s.int64(0)
        return s.int64(0)
    }

    func seriesRows(_ descriptor: SeriesDescriptor, from: Int64, to: Int64, overlapping: Bool) throws -> [SeriesRow] {
        guard let id = try seriesID(descriptor) else { return [] }
        let s = try db.statement("SELECT t, sum, dur, n, n_est, lo, hi, hi_t FROM vitals WHERE series = ? AND level = ? AND t >= ? AND t < ?")
        var rows: [SeriesRow] = []
        for (level, tier) in vitalsTiers.tiers.enumerated() {
            let width = tier.widthMilliseconds
            s.bind(1, id).bind(2, level).bind(3, overlapping ? from - width + 1 : from).bind(4, to)
            while try s.step() {
                rows.append(SeriesRow(t: s.int64(0), width: width, bucket: SeriesBucket(
                    sum: s.int64(1), durationNanoseconds: s.int64(2), count: s.int64(3), estimatedCount: s.int64(4),
                    minimum: s.double(5), maximum: s.double(6), maximumAtMilliseconds: s.int64(7))))
            }
            s.reset()
        }
        return rows
    }

    private func readUsage(_ s: Statement, width: Int64, into rows: inout [UsageRow]) throws {
        while try s.step() {
            rows.append(UsageRow(t: s.int64(0), width: width, slot: s.int64(1), bucket: UsageBucket(
                sum: s.int64(2), durationNanoseconds: s.int64(3), count: s.int64(4), estimatedCount: s.int64(5),
                maximum: s.double(6), maximumAtMilliseconds: s.int64(7))))
        }
        s.reset()
    }

    func usageRows(_ key: UsageKey, from: Int64, to: Int64, overlapping: Bool) throws -> [UsageRow] {
        let s = try db.statement("SELECT t, owner, sum, dur, n, n_est, hi, hi_t FROM usage WHERE measure = ? AND level = ? AND t >= ? AND t < ?")
        var rows: [UsageRow] = []
        for (level, tier) in ownerTiers.tiers.enumerated() {
            let width = tier.widthMilliseconds
            s.bind(1, key.code).bind(2, level).bind(3, overlapping ? from - width + 1 : from).bind(4, to)
            try readUsage(s, width: width, into: &rows)
        }
        return rows
    }

    func usageRows(_ key: UsageKey, containing t: Int64) throws -> [UsageRow] {
        let s = try db.statement("SELECT t, owner, sum, dur, n, n_est, hi, hi_t FROM usage WHERE measure = ? AND level = ? AND t = ?")
        var rows: [UsageRow] = []
        for (level, tier) in ownerTiers.tiers.enumerated() {
            let width = tier.widthMilliseconds
            s.bind(1, key.code).bind(2, level).bind(3, TimeMath.alignDown(t, width))
            try readUsage(s, width: width, into: &rows)
        }
        return rows
    }

    func owner(_ slot: Int64) throws -> Owner? {
        if let known = owners[slot] { return known }
        let s = try db.statement("SELECT kind, key, name, bundle_path FROM owners WHERE id = ?")
        s.bind(1, slot)
        defer { s.reset() }
        guard try s.step(), let kindText = s.text(0), let kind = OwnerKind(rawValue: kindText), let key = s.text(1) else {
            return nil
        }
        let owner = Owner(id: OwnerID(kind: kind, key: key), name: s.text(2) ?? key, bundlePath: s.text(3))
        owners[slot] = owner
        return owner
    }

    func slot(for subject: SubjectID) throws -> Int64? {
        let s = try db.statement("SELECT id FROM owners WHERE kind = ? AND key = ?")
        s.bind(1, subject.kind).bind(2, subject.key)
        defer { s.reset() }
        return try s.step() ? s.int64(0) : nil
    }

    /// The number a subject is stored under in the `hourly` table: a series id, or
    /// 2^40 + measure code × 2^32 + slot for a usage slot.
    func hourlyCode(_ subject: HourlySubject) throws -> Int64? {
        switch subject {
        case .series(let key):
            if let id = seriesIDs[key] { return id }
            let s = try db.statement("SELECT id FROM series WHERE key = ?")
            s.bind(1, key.rawValue)
            defer { s.reset() }
            return try s.step() ? s.int64(0) : nil
        case .usage(let key, let slot):
            return Self.usageCode(key, slot)
        }
    }

    static func usageCode(_ key: UsageKey, _ slot: Int64) -> Int64 {
        (Int64(1) << 40) + (Int64(key.code) << 32) + slot
    }

    func hourly(_ subject: HourlySubject, from: Int64, to: Int64) throws -> [HourValue] {
        guard let code = try hourlyCode(subject) else { return [] }
        let s = try db.statement("SELECT hour, sum, dur, n, n_est FROM hourly WHERE subject = ? AND hour >= ? AND hour < ? ORDER BY hour")
        s.bind(1, code).bind(2, from).bind(3, to)
        defer { s.reset() }
        var values: [HourValue] = []
        while try s.step() {
            values.append(HourValue(hour: s.int64(0), sum: s.int64(1), durationNanoseconds: s.int64(2), count: s.int64(3),
                                    estimatedCount: s.int64(4)))
        }
        return values
    }

    func hourlyDone() throws -> Int64? {
        guard let text = try db.text("SELECT value FROM meta WHERE key = 'hourly_done'") else { return nil }
        return Int64(text)
    }

    func subject(_ slot: Int64) throws -> SubjectInfo? {
        let s = try db.statement("SELECT kind, key, name, bundle_path FROM owners WHERE id = ?")
        s.bind(1, slot)
        defer { s.reset() }
        guard try s.step(), let kind = s.text(0), let key = s.text(1) else { return nil }
        return SubjectInfo(kind: kind, key: key, name: s.text(2) ?? key, bundlePath: s.text(3))
    }

    func hasRows(from: Int64, to: Int64) throws -> Bool {
        let ids = try db.statement("SELECT id FROM series")
        var all: [Int64] = []
        while try ids.step() { all.append(ids.int64(0)) }
        ids.reset()
        let s = try db.statement("SELECT EXISTS(SELECT 1 FROM vitals WHERE series = ? AND level = ? AND t >= ? AND t < ?)")
        for id in all {
            for (level, tier) in vitalsTiers.tiers.enumerated() {
                s.bind(1, id).bind(2, level).bind(3, from - tier.widthMilliseconds + 1).bind(4, to)
                let found = try s.step() && s.int64(0) == 1
                s.reset()
                if found { return true }
            }
        }
        return false
    }

    /// Names may change while the app runs; forget cached ones.
    func forgetNames() { owners.removeAll(keepingCapacity: true) }

    func gaps(from: Int64, to: Int64) throws -> [Gap] {
        let s = try db.statement("SELECT start, \"end\", reason FROM gaps WHERE \"end\" > ? AND start < ? ORDER BY start, \"end\"")
        s.bind(1, from).bind(2, to)
        defer { s.reset() }
        var gaps: [Gap] = []
        while try s.step() {
            guard let reason = GapReason(rawValue: Int(s.int64(2))) else { continue }
            gaps.append(Gap(start: TimeMath.date(s.int64(0)), end: TimeMath.date(s.int64(1)), reason: reason))
        }
        return gaps
    }

    func markers(from: Int64, to: Int64, kinds: Set<MarkerKind>) throws -> [Marker] {
        let s = try db.statement("SELECT t, kind, series, owner, value, detail FROM markers WHERE t >= ? AND t < ? ORDER BY t, id")
        s.bind(1, from).bind(2, to)
        var rows: [(Int64, MarkerKind, String?, Int64?, Double?, String)] = []
        while try s.step() {
            guard let kind = MarkerKind(rawValue: Int(s.int64(1))), kinds.isEmpty || kinds.contains(kind) else { continue }
            rows.append((s.int64(0), kind, s.text(2), s.isNull(3) ? nil : s.int64(3), s.isNull(4) ? nil : s.double(4), s.text(5) ?? ""))
        }
        s.reset()
        return try rows.map { row in
            Marker(time: TimeMath.date(row.0), kind: row.1, series: row.2.map(SeriesKey.init(rawValue:)),
                   owner: try row.3.flatMap { try owner($0) }, value: row.4, detail: row.5)
        }
    }
}

/// Answers history queries from the database file through its own read-only connection,
/// so reads never wait for the writer (write-ahead logging). Sees everything the writer has
/// flushed. If the writer replaces a damaged file, the reader reopens the new one.
public actor HistoryReader: HistoryQuerying {
    /// The settings shared with the writer.
    public nonisolated let configuration: HistoryConfiguration
    private var source: SQLiteRowSource
    private var fileID: UInt64

    /// Opens a reader on an existing database file.
    public init(configuration: HistoryConfiguration) throws {
        self.configuration = configuration
        let opened = try Self.open(configuration)
        self.source = opened.source
        self.fileID = opened.fileID
    }

    private static func fileID(_ path: String) -> UInt64? {
        var info = stat()
        return stat(path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    private static func open(_ configuration: HistoryConfiguration) throws -> (source: SQLiteRowSource, fileID: UInt64) {
        let path = configuration.fileURL.path
        guard let id = fileID(path) else {
            throw HistoryDatabaseError(code: 14, message: "no history database at \(path)")
        }
        let db = try Connection(path: path)
        try db.execute("PRAGMA query_only = 1")
        return (SQLiteRowSource(db: db, vitalsTiers: configuration.vitalsTiers, ownerTiers: configuration.ownerTiers), id)
    }

    /// Reopens when the writer has replaced the file.
    private func current() throws -> SQLiteRowSource {
        if let id = Self.fileID(configuration.fileURL.path), id != fileID {
            let opened = try Self.open(configuration)
            source = opened.source
            fileID = opened.fileID
        }
        return source
    }

    /// Runs one query against one consistent snapshot of the file. Each query reads several
    /// tiers; without this, a roll-up committed between two reads could count rows twice or not at all.
    private func snapshot<T>(_ body: (SQLiteRowSource) throws -> T) throws -> T {
        let source = try current()
        return try source.db.read { try body(source) }
    }

    /// See `HistoryQuerying.series(_:in:step:)`.
    public func series(_ descriptor: SeriesDescriptor, in range: DateInterval, step: TimeInterval) throws -> SeriesResult {
        try snapshot { try QueryFront.series($0, descriptor, in: range, step: step) }
    }

    /// See `HistoryQuerying.stackedOwners(_:in:step:top:)`.
    public func stackedOwners(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) throws -> StackedOwners {
        try snapshot { source in
            source.forgetNames()
            return try QueryFront.stacked(source, measure, in: range, step: step, top: top)
        }
    }

    /// See `HistoryQuerying.ranking(_:at:limit:)`.
    public func ranking(_ measure: OwnerMeasure, at time: Date, limit: Int) throws -> OwnerRanking? {
        try snapshot { try QueryFront.ranking($0, measure, at: time, limit: limit) }
    }

    /// See `HistoryQuerying.totals(_:in:)`.
    public func totals(_ descriptor: SeriesDescriptor, in range: DateInterval) throws -> SeriesTotals {
        try snapshot { try QueryFront.totals($0, descriptor, in: range) }
    }

    /// See `HistoryQuerying.ownerTotals(_:in:limit:)`.
    public func ownerTotals(_ measure: OwnerMeasure, in range: DateInterval, limit: Int) throws -> OwnerTotals {
        try snapshot { try QueryFront.ownerTotals($0, measure, in: range, limit: limit) }
    }

    /// See `HistoryQuerying.markers(in:kinds:)`.
    public func markers(in range: DateInterval, kinds: Set<MarkerKind>) throws -> [Marker] {
        let (a, b) = QueryFront.bounds(range)
        return try snapshot { try $0.markers(from: a, to: b, kinds: kinds) }
    }

    /// See `HistoryQuerying.gaps(in:)`.
    public func gaps(in range: DateInterval) throws -> [Gap] {
        let (a, b) = QueryFront.bounds(range)
        return try snapshot { try $0.gaps(from: a, to: b) }
    }

    /// See `HistoryQuerying.baseline(_:window:asOf:timeZone:)`.
    public func baseline(_ subject: BaselineSubject, window: BaselineWindow, asOf: Date, timeZone: TimeZone) throws -> Baseline {
        try snapshot { try QueryFront.baseline($0, subject, window: window, asOf: asOf, timeZone: timeZone) }
    }

    /// See `HistoryQuerying.sustained(_:above:minutes:in:)`.
    public func sustained(_ subject: BaselineSubject, above threshold: Double, minutes: Double,
                          in range: DateInterval) throws -> SustainedRun? {
        try snapshot { try QueryFront.sustained($0, subject, above: threshold, minutes: minutes, in: range) }
    }

    /// See `HistoryQuerying.receipt(_:in:)`.
    public func receipt(_ subject: ReceiptSubject, in range: DateInterval) throws -> Receipt {
        try snapshot { try QueryFront.receipt($0, subject, in: range) }
    }

    /// See `HistoryQuerying.ownerTimeline(_:in:step:top:)`.
    public func ownerTimeline(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) async throws -> OwnerTimeline {
        try snapshot { try QueryFront.ownerTimeline($0, measure, in: range, step: step, top: top) }
    }

    /// See `HistoryQuerying.findOwners(matching:)`.
    public func findOwners(matching text: String) async throws -> [Owner] {
        try snapshot { source in
            // The text is matched as written: `%` and `_` in it are characters, not wildcards.
            let s = try source.db.statement("""
                SELECT id FROM owners WHERE (name LIKE ? ESCAPE '\\' OR key LIKE ? ESCAPE '\\') ORDER BY last_seen DESC LIMIT 50
                """)
            let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            let pattern = "%" + escaped + "%"
            s.bind(1, pattern).bind(2, pattern)
            var slots: [Int64] = []
            while try s.step() { slots.append(s.int64(0)) }
            s.reset()
            return try slots.compactMap { try source.owner($0) }
        }
    }

    /// See `HistoryQuerying.processTotals(_:in:limit:)`.
    public func processTotals(_ measure: OwnerMeasure, in range: DateInterval, limit: Int) async throws -> ProcessTotals {
        try snapshot { try QueryFront.processTotals($0, measure, in: range, limit: limit) }
    }

    /// See `HistoryQuerying.stackedProcesses(_:in:step:top:)`.
    public func stackedProcesses(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) async throws -> StackedProcesses {
        try snapshot { try QueryFront.stackedProcesses($0, measure, in: range, step: step, top: top) }
    }

    /// See `HistoryQuerying.hasHistory(in:)`.
    public func hasHistory(in range: DateInterval) async throws -> Bool {
        let (a, b) = QueryFront.bounds(range)
        return try snapshot { try $0.hasRows(from: a, to: b) }
    }

    /// See `HistoryQuerying.stackedWorktrees(_:in:step:top:)`.
    public func stackedWorktrees(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval, top: Int) async throws -> StackedWorktrees {
        try snapshot { try QueryFront.stackedWorktrees($0, measure, in: range, step: step, top: top) }
    }

    /// See `HistoryQuerying.replayFrames(series:measures:in:step:top:)`.
    public func replayFrames(series: [SeriesDescriptor], measures: [OwnerMeasure], in range: DateInterval,
                             step: TimeInterval, top: Int) throws -> [ReplayFrame] {
        try snapshot { try QueryFront.replay($0, series: series, measures: measures, in: range, step: step, top: top) }
    }
}
