import Darwin
import Foundation
import SQLite3

// 12. Local files of coding tools.
// PRIVACY: this probe prints paths (home shortened), formats, KEY NAMES, counts, ages and window lengths only.
// It never prints message content, prompts, tokens, credentials, account identifiers or file names of sessions.

private func json(_ path: String) -> Any? {
    guard let d = FileManager.default.contents(atPath: path) else { return nil }
    return try? JSONSerialization.jsonObject(with: d)
}

private func keys(_ v: Any?) -> String { ((v as? [String: Any])?.keys.sorted() ?? []).joined(separator: ", ") }

private func newestFile(under dir: String, suffix: String, maxDepth: Int) -> (path: String, mtime: Date, count: Int)? {
    var best: (String, Date)?
    var count = 0
    func walk(_ d: String, _ depth: Int) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: d) else { return }
        for n in names {
            let p = d + "/" + n
            var st = stat()
            guard lstat(p, &st) == 0 else { continue }
            if (st.st_mode & S_IFMT) == S_IFDIR { if depth < maxDepth { walk(p, depth + 1) } }
            else if n.hasSuffix(suffix) {
                count += 1
                let m = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                if best == nil || m > best!.1 { best = (p, m) }
            }
        }
    }
    walk(dir, 0)
    return best.map { ($0.0, $0.1, count) }
}

/// Last `maxBytes` of a file split into lines (session logs can be hundreds of MB).
private func tailLines(_ path: String, maxBytes: Int = 4 << 20) -> [Substring] {
    guard let h = FileHandle(forReadingAtPath: path) else { return [] }
    defer { try? h.close() }
    let size = (try? h.seekToEnd()) ?? 0
    try? h.seek(toOffset: size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0)
    let data = (try? h.readToEnd()) ?? Data()
    return String(decoding: data, as: UTF8.self).split(separator: "\n")
}

func probeCodingTools() {
    header("12. Coding-tool local files (paths, formats, key names only)")
    let home = NSHomeDirectory()
    let now = Date()

    // ---------- Claude Code
    print("Claude Code:")
    let cj = home + "/.claude.json"
    if let root = json(cj) as? [String: Any] {
        print("  ~/.claude.json (JSON, \(root.count) top-level keys)")
        if let u = root["cachedUsageUtilization"] as? [String: Any], let util = u["utilization"] as? [String: Any] {
            let age = (u["fetchedAtMs"] as? NSNumber).map { now.timeIntervalSince1970 - $0.doubleValue / 1000 }
            print("    cachedUsageUtilization keys: \(keys(u)); age of cache = \(age.map { f($0 / 3600, 1) + " h" } ?? "?") (fetchedAtMs is unix ms)")
            for w in ["five_hour", "seven_day"] {
                if let d = util[w] as? [String: Any] {
                    let reset = (d["resets_at"] as? String).flatMap { ISO8601DateFormatter.flexible($0) }
                    print("    utilization.\(w) keys: \(keys(d)) | utilization is \(d["utilization"].map { "\(type(of: $0))" } ?? "absent") (percent 0-100) | resets_at parses as ISO-8601: \(reset != nil), in the future: \(reset.map { $0 > now } ?? false)")
                } else { print("    utilization.\(w): absent/null") }
            }
            if let limits = util["limits"] as? [[String: Any]], let l = limits.first {
                print("    utilization.limits[\(limits.count)] element keys: \(keys(l)); kinds: \(limits.compactMap { $0["kind"] as? String })")
            }
            let nonNull = util.filter { !($0.value is NSNull) }.keys.sorted()
            print("    utilization non-null keys: \(nonNull.joined(separator: ", "))")
        } else { print("    cachedUsageUtilization: absent") }
        if let p = root["projects"] as? [String: Any], let one = p.values.compactMap({ $0 as? [String: Any] }).first(where: { $0["lastSessionId"] != nil }) {
            print("    projects.<absolute cwd> (\(p.count) entries) keys incl.: \(one.keys.filter { $0.hasPrefix("last") }.sorted().joined(separator: ", "))")
        }
    } else { unavailable("~/.claude.json", "missing or not JSON") }

    let sessDir = home + "/.claude/sessions"
    if let names = try? FileManager.default.contentsOfDirectory(atPath: sessDir) {
        let js = names.filter { $0.hasSuffix(".json") }
        var live = 0
        var sampleKeys = ""
        var statuses = Set<String>()
        for n in js {
            guard let d = json(sessDir + "/" + n) as? [String: Any] else { continue }
            sampleKeys = keys(d)
            if let pid = (d["pid"] as? NSNumber)?.int32Value, kill(pid, 0) == 0 { live += 1 }
            if let s = d["status"] as? String { statuses.insert(s) }
        }
        print("  ~/.claude/sessions/<pid>.json: \(js.count) files, \(live) with a live pid; status values seen: \(statuses.sorted())")
        print("    keys: \(sampleKeys)")
    } else { print("  ~/.claude/sessions: absent") }

    if let newest = newestFile(under: home + "/.claude/projects", suffix: ".jsonl", maxDepth: 1) {
        print("  ~/.claude/projects/<cwd with '/' -> '-'>/<session uuid>.jsonl: \(newest.count) files (JSON Lines); newest modified \(f(now.timeIntervalSince(newest.mtime), 0)) s ago")
        var usageKeys = Set<String>(), lineKeys = Set<String>()
        var types = Set<String>()
        for line in tailLines(newest.path).suffix(400) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let t = o["type"] as? String { types.insert(t) }
            guard o["type"] as? String == "assistant", let m = o["message"] as? [String: Any], let u = m["usage"] as? [String: Any] else { continue }
            lineKeys.formUnion(["timestamp", "sessionId", "cwd", "gitBranch", "requestId", "version", "isSidechain"].filter { o[$0] != nil })
            if m["model"] != nil { lineKeys.insert("message.model") }
            usageKeys.formUnion(u.keys)
        }
        print("    line types (tail): \(types.sorted().joined(separator: ", "))")
        print("    assistant line keys we need: \(lineKeys.sorted().joined(separator: ", "))")
        print("    message.usage keys: \(usageKeys.sorted().joined(separator: ", "))")
    }
    if let sc = json(home + "/.claude/stats-cache.json") as? [String: Any] {
        print("  ~/.claude/stats-cache.json keys: \(keys(sc))")
    }

    // ---------- Codex
    print("Codex:")
    if let newest = newestFile(under: home + "/.codex/sessions", suffix: ".jsonl", maxDepth: 4) {
        print("  ~/.codex/sessions/YYYY/MM/DD/rollout-<timestamp>-<uuid>.jsonl: \(newest.count) files (JSON Lines); newest modified \(f(now.timeIntervalSince(newest.mtime) / 86400, 1)) days ago")
        var found = false
        var types = Set<String>()
        for line in tailLines(newest.path).reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let t = o["type"] as? String { types.insert(t) }
            guard !found, let p = o["payload"] as? [String: Any], p["type"] as? String == "token_count", let rl = p["rate_limits"] as? [String: Any] else { continue }
            found = true
            print("    event_msg / payload.type=token_count: payload keys: \(keys(p)); info keys: \(keys(p["info"])); rate_limits keys: \(keys(rl))")
            for w in ["primary", "secondary"] {
                if let d = rl[w] as? [String: Any] {
                    let reset = (d["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                    print("    rate_limits.\(w) keys: \(keys(d)) | window_minutes=\(d["window_minutes"] ?? "?") | resets_at is unix seconds, in the future: \(reset.map { $0 > now } ?? false)")
                }
            }
            if let info = p["info"] as? [String: Any] { print("    info.total_token_usage keys: \(keys(info["total_token_usage"]))") }
        }
        print("    line types (tail): \(types.sorted().joined(separator: ", "))")
        if !found { print("    no token_count event with rate_limits in the tail of the newest file") }
    } else { print("  ~/.codex/sessions: no rollout files") }

    // ---------- Cursor
    print("Cursor:")
    let db = home + "/Library/Application Support/Cursor/User/globalStorage/state.vscdb"
    if FileManager.default.fileExists(atPath: db) {
        var handle: OpaquePointer?
        // immutable=1: never take locks or touch the WAL of a database another app has open.
        let uri = "file:" + (db.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? db) + "?mode=ro&immutable=1"
        if sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let handle {
            defer { sqlite3_close(handle) }
            func column0(_ sql: String) -> [String] {
                var stmt: OpaquePointer?
                var out: [String] = []
                guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return ["<prepare failed: \(String(cString: sqlite3_errmsg(handle)))>"] }
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW { if let c = sqlite3_column_text(stmt, 0) { out.append(String(cString: c)) } }
                return out
            }
            print("  ~/Library/Application Support/Cursor/User/globalStorage/state.vscdb (SQLite): tables \(column0("select name from sqlite_master where type='table' order by 1"))")
            print("    ItemTable keys under cursorAuth/ (names only): \(column0("select key from ItemTable where key like 'cursorAuth/%' order by 1"))")
            let usage = column0("select count(*) from ItemTable where (lower(key) like '%usage%' or lower(key) like '%quota%' or lower(key) like '%ratelimit%' or lower(key) like '%resets%') ")
            print("    ItemTable keys mentioning usage/quota/ratelimit/resets: \(usage.first ?? "?")")
        } else { unavailable("Cursor state.vscdb", "sqlite3_open_v2 failed") }
    } else { print("  state.vscdb: absent") }
    let cursorHome = home + "/.cursor"
    if let names = try? FileManager.default.contentsOfDirectory(atPath: cursorHome) {
        print("  ~/.cursor entries: \(names.sorted().joined(separator: ", "))")
        if let cfg = json(cursorHome + "/cli-config.json") as? [String: Any] { print("    cli-config.json keys: \(keys(cfg))") }
    }
}

extension ISO8601DateFormatter {
    /// Accepts both "…Z" and fractional-second forms.
    static func flexible(_ s: String) -> Date? {
        let a = ISO8601DateFormatter()
        a.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = a.date(from: s) { return d }
        let b = ISO8601DateFormatter()
        b.formatOptions = [.withInternetDateTime]
        return b.date(from: s)
    }
}
