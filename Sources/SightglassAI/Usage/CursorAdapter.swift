import Foundation
import SQLite3
import SightglassEngine

/// Cursor: the plan, and a count of requests that wrote code. Usage and limits live on
/// Cursor's server, so no token count, limit or reset is shown.
///
/// Read, and nothing else:
/// - `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`, one row:
///   `cursorAuth/stripeMembershipType` (the plan). The same table holds the sign-in; the query
///   names the plan's key exactly, so no other row is read.
/// - `~/.cursor/ai-tracking/ai-code-tracking.db`, table `ai_code_hashes`: distinct `requestId`
///   per `model` by `createdAt`. Cursor records there every request whose AI-written code it
///   tracks; requests that wrote no code are not in it.
public struct CursorAdapter: CodingToolAdapter {
    public let tool = CodingTool.cursor
    private let stateDatabase: String
    private let trackingDatabase: String
    private let appPath: String
    private let configFolder: String

    /// Reads under `home`.
    public init(home: String = NSHomeDirectory(), appPath: String = "/Applications/Cursor.app") {
        stateDatabase = home + "/Library/Application Support/Cursor/User/globalStorage/state.vscdb"
        trackingDatabase = home + "/.cursor/ai-tracking/ai-code-tracking.db"
        configFolder = home + "/.cursor"
        self.appPath = appPath
    }

    /// Whether Cursor or its folders exist; reads no file.
    public func isInstalled() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: appPath) || fm.fileExists(atPath: configFolder) || fm.fileExists(atPath: stateDatabase)
    }

    public func read(now: Date, timeZone: TimeZone) async throws -> ToolUsage {
        let fm = FileManager.default
        guard fm.fileExists(atPath: appPath) || fm.fileExists(atPath: configFolder) || fm.fileExists(atPath: stateDatabase) else {
            return .notInstalled(tool, looked: [appPath, configFolder], at: now)
        }
        var notes: [String] = []
        var files: [String] = []
        var plan: String?
        if fm.fileExists(atPath: stateDatabase) {
            files.append(stateDatabase)
            switch SQLiteReader.text(stateDatabase, sql: "SELECT value FROM ItemTable WHERE key = 'cursorAuth/stripeMembershipType'") {
            case .success(let value): plan = value.map(Self.unquoted)
            case .failure(let error): notes.append("The plan could not be read: \(error.message)")
            }
        }

        var estimates: [UsageEstimate] = []
        var estimatesReason: String?
        if fm.fileExists(atPath: trackingDatabase) {
            files.append(trackingDatabase)
            for kind in UsageWindowKind.allCases where kind != .currentBlock {
                guard let interval = LimitArithmetic.window(kind, now: now, timeZone: timeZone, entryTimes: []) else { continue }
                let start = Int64((interval.start.timeIntervalSince1970 * 1000).rounded(.down))
                let end = Int64((now.timeIntervalSince1970 * 1000).rounded(.down))
                let sql = """
                    SELECT COALESCE(model, 'unknown'), COUNT(DISTINCT requestId), MAX(createdAt) FROM ai_code_hashes
                    WHERE createdAt >= \(start) AND createdAt <= \(end) AND requestId IS NOT NULL GROUP BY 1
                    """
                // A request can carry code from more than one model, so the total is its own distinct count.
                let totalSQL = """
                    SELECT 'all', COUNT(DISTINCT requestId), MAX(createdAt) FROM ai_code_hashes
                    WHERE createdAt >= \(start) AND createdAt <= \(end) AND requestId IS NOT NULL
                    """
                switch SQLiteReader.rows(trackingDatabase, sql: sql).flatMap({ rows in
                    SQLiteReader.rows(trackingDatabase, sql: totalSQL).map { (rows, $0.first?.count ?? 0) }
                }) {
                case .success(let (rows, distinctTotal)):
                    var byModel: [String: Int] = [:]
                    var newest: Int64 = 0
                    for row in rows {
                        byModel[row.text ?? "unknown", default: 0] += Int(row.count)
                        newest = max(newest, row.newest)
                    }
                    estimates.append(UsageEstimate(
                        window: kind, start: interval.start, end: now,
                        totals: .unavailable(String(localized: "Cursor keeps token counts on its server", bundle: .sightglass)), byModel: [:],
                        newestEntry: newest > 0 ? Date(timeIntervalSince1970: Double(newest) / 1000) : nil,
                        codeRequests: .estimated(Int(distinctTotal)), codeRequestsByModel: byModel))
                case .failure(let error):
                    estimatesReason = "Cursor's AI code tracking could not be read: \(error.message)"
                }
            }
        } else {
            estimatesReason = "Cursor has not written its AI code tracking file"
        }
        if estimatesReason != nil { estimates = [] }

        return ToolUsage(tool: tool, installed: true, source: estimates.isEmpty ? .none : .usageLogs, limits: [],
                         limitsUnavailableReason: "Cursor has no command that reports usage; it is kept on Cursor's server",
                         estimates: estimates, estimatesUnavailableReason: estimatesReason, plan: plan, agentSessionIDs: [],
                         readAt: now, files: files, notes: notes)
    }

    /// The plan is stored as plain text or as a JSON string.
    static func unquoted(_ text: String) -> String {
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") { return String(text.dropFirst().dropLast()) }
        return text
    }
}

/// Read-only SQLite queries. Opened per query with `mode=ro`, so nothing is written and no
/// lock is held between polls; a busy database waits at most 250 ms.
enum SQLiteReader {
    struct Row: Sendable { var text: String?; var count: Int64; var newest: Int64 }

    static func open(_ path: String) -> Result<OpaquePointer, SourceError> {
        var db: OpaquePointer?
        let uri = "file:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path) + "?mode=ro"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK, let handle = db else {
            if let db { sqlite3_close(db) }
            return .failure(SourceError("the database could not be opened"))
        }
        sqlite3_busy_timeout(handle, 250)
        return .success(handle)
    }

    /// The first column of the first row, or nil when there is no row.
    static func text(_ path: String, sql: String) -> Result<String?, SourceError> {
        rows(path, sql: sql).map { $0.first?.text }
    }

    /// Up to three columns per row: text, integer, integer.
    static func rows(_ path: String, sql: String) -> Result<[Row], SourceError> {
        switch open(path) {
        case .failure(let e): return .failure(e)
        case .success(let db):
            defer { sqlite3_close(db) }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                return .failure(SourceError(String(cString: sqlite3_errmsg(db))))
            }
            defer { sqlite3_finalize(statement) }
            var out: [Row] = []
            let columns = sqlite3_column_count(statement)
            while true {
                let step = sqlite3_step(statement)
                if step == SQLITE_DONE { break }
                guard step == SQLITE_ROW else { return .failure(SourceError(String(cString: sqlite3_errmsg(db)))) }
                var row = Row(text: nil, count: 0, newest: 0)
                if columns > 0, let c = sqlite3_column_text(statement, 0) { row.text = String(cString: c) }
                if columns > 1 { row.count = sqlite3_column_int64(statement, 1) }
                if columns > 2 { row.newest = sqlite3_column_int64(statement, 2) }
                out.append(row)
            }
            return .success(out)
        }
    }
}
