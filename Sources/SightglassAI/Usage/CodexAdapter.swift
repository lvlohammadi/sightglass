import Foundation
import SightglassEngine

/// Codex: limits and usage from the `token_count` events in its session logs.
///
/// Read, and nothing else: `token_count` lines of `$CODEX_HOME/sessions/**/rollout-*.jsonl`
/// and `$CODEX_HOME/archived_sessions/*.jsonl` (`$CODEX_HOME` defaults to `~/.codex`):
/// `info.total_token_usage` and `rate_limits` (`used_percent`, `window_minutes`, `resets_at`,
/// `plan_type`). `auth.json` holds the sign-in and is never opened.
public actor CodexAdapter: CodingToolAdapter {
    public nonisolated let tool = CodingTool.codex
    private let root: String
    private let maxAge: TimeInterval
    private let cli: CodexCLISource?

    private var lines = LineFiles()
    /// Per session file, in file order.
    private var events: [String: [CodexEvent]] = [:]

    /// One `token_count` event.
    struct CodexEvent: Sendable, Equatable {
        var time: Date
        /// Cumulative for the session.
        var total: CodexTotals?
        var limits: CodexLimits?
    }

    struct CodexTotals: Sendable, Equatable {
        var input: Int
        var cachedInput: Int
        var cacheWrite: Int
        var output: Int
    }

    struct CodexLimits: Sendable, Equatable {
        struct Window: Sendable, Equatable {
            var usedPercent: Double?
            var windowMinutes: Double?
            var resetsAt: Date?
        }
        var primary: Window?
        var secondary: Window?
        var plan: String?
    }

    /// Reads `$CODEX_HOME`, or `home/.codex`.
    public init(home: String = NSHomeDirectory(), maxAge: TimeInterval = 15 * 60,
                environment: [String: String] = ProcessInfo.processInfo.environment, cli: CodexCLISource? = nil) {
        self.cli = cli
        if let custom = environment["CODEX_HOME"], !custom.isEmpty { root = custom } else { root = home + "/.codex" }
        self.maxAge = maxAge
    }

    /// Whether Codex's session folders exist; reads no file.
    public nonisolated func isInstalled() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: root + "/sessions") || fm.fileExists(atPath: root + "/archived_sessions")
    }

    public func read(now: Date, timeZone: TimeZone) async throws -> ToolUsage {
        let sessions = root + "/sessions", archived = root + "/archived_sessions"
        let fm = FileManager.default
        guard fm.fileExists(atPath: sessions) || fm.fileExists(atPath: archived) else {
            return .notInstalled(tool, looked: [sessions, archived], at: now)
        }
        // Codex's own command answers while the logs are read, not after them.
        async let cliRead = cli?.report(now: now)
        // The newest limits may sit in an old session that was resumed, so limits look at every
        // file; usage only needs files touched within the last 7 days.
        let horizon = now.addingTimeInterval(-7 * 86_400)
        let files = LineFiles.find(under: sessions, maxDepth: 4, modifiedSince: nil)
            + LineFiles.find(under: archived, maxDepth: 1, modifiedSince: nil)
        var listed = Set<String>()
        for file in files {
            listed.insert(file.path)
            var fresh: [CodexEvent] = []
            let restarted = lines.readNewLines(file, containing: Self.needle) { data in
                if let e = Self.parseLine(data) { fresh.append(e) }
            }
            if restarted { events[file.path] = Self.compact(fresh, horizon: horizon) }
            else if !fresh.isEmpty { events[file.path] = Self.compact((events[file.path] ?? []) + fresh, horizon: horizon) }
        }
        lines.retain(only: listed)
        events = events.filter { listed.contains($0.key) }

        // Limits: Codex's own app server when switched on; otherwise the newest log event that carries
        // them, while its window is still open.
        var limits: [LimitWindow] = []
        var plan: String?
        var source = UsageSource.usageLogs
        var notes: [String] = []
        var days: [CodexCLIReport.Day] = []
        var daysAt: Date?
        if let cli, let read = await cliRead {
            switch read.result {
            case .success(let report):
                plan = report.plan
                source = .toolCLI
                days = report.days
                daysAt = read.at
                let fresh = 3 * cli.interval
                limits = report.windows.map { w in
                    Self.limitWindow(slot: w.slot, CodexLimits.Window(usedPercent: w.usedPercent, windowMinutes: w.windowMinutes, resetsAt: w.resetsAt),
                                     asOf: read.at, now: now, maxAge: fresh)
                }
            case .failure(let error):
                notes.append("codex app-server: \(error.message)")
            }
        }
        if limits.isEmpty, let newest = events.values.flatMap({ $0 }).filter({ $0.limits != nil }).max(by: { $0.time < $1.time }),
           let l = newest.limits {
            plan = plan ?? l.plan
            for (slot, window) in [("primary", l.primary), ("secondary", l.secondary)] {
                guard let window, window.resetsAt.map({ $0 > now }) ?? false else { continue }
                limits.append(Self.limitWindow(slot: slot, window, asOf: newest.time, now: now, maxAge: maxAge))
            }
            if !limits.isEmpty { source = .localLimitFile }
        }
        let reason: String? = limits.isEmpty ? "Turn on Live limits to ask the codex command" : nil

        // Usage: the growth of each session's cumulative total, placed at the event that showed it.
        let responses = Self.responses(events, horizon: horizon).sorted { $0.time < $1.time }
        let estimates = UsageEstimator.estimates(responses, now: now, timeZone: timeZone)

        return ToolUsage(tool: tool, installed: true, source: source, limits: limits,
                         limitsUnavailableReason: reason, estimates: estimates, estimatesUnavailableReason: nil, plan: plan,
                         agentSessionIDs: [], readAt: now, files: [sessions + "/**/*.jsonl", archived + "/*.jsonl"],
                         notes: notes, vendorDailyTokens: days, vendorDailyTokensReadAt: daysAt)
    }

    static let needle = Array("\"token_count\"".utf8)

    static func limitWindow(slot: String, _ w: CodexLimits.Window, asOf: Date, now: Date, maxAge: TimeInterval) -> LimitWindow {
        let minutes = w.windowMinutes
        let (id, label): (String, String) = switch minutes {
        case 300?: ("five-hour", "5-hour")
        case 10_080?: ("weekly", "Weekly")
        case let m?: (slot, m.truncatingRemainder(dividingBy: 1440) == 0 ? "\(Int(m / 1440))-day" : "\(Int(m))-minute")
        case nil: (slot, slot == "primary" ? "Primary" : "Secondary")
        }
        let reading: Reading<Double> = w.usedPercent.map { .measured(min(max($0 / 100, 0), 1)) } ?? .unavailable(String(localized: "Codex wrote no percentage", bundle: .sightglass))
        return LimitWindow(id: id, label: label, lengthSeconds: minutes.map { $0 * 60 },
                           used: .judge(reading, asOf: asOf, now: now, maxAge: maxAge, validUntil: w.resetsAt),
                           resetsAt: w.resetsAt, countdownSeconds: LimitArithmetic.countdown(to: w.resetsAt, now: now))
    }

    /// Keeps every event newer than `horizon`, the last one before it that carries a total (the
    /// baseline for the first delta) and the newest event with limits. Codex also writes
    /// `token_count` events with limits and no total; one of those is not a baseline, and keeping
    /// it as one would count the session's whole earlier total as the first turn inside the horizon.
    static func compact(_ list: [CodexEvent], horizon: Date) -> [CodexEvent] {
        guard let firstInside = list.firstIndex(where: { $0.time >= horizon }) else {
            // Nothing recent: keep the newest event with a total (a baseline) and the newest with limits.
            var kept: [CodexEvent] = []
            if let lim = list.last(where: { $0.limits != nil }) { kept.append(lim) }
            if let base = list.last(where: { $0.total != nil }), base != kept.last { kept.append(base) }
            return kept.sorted { $0.time < $1.time }
        }
        var kept = Array(list[firstInside...])
        let earlier = list[..<firstInside]
        let base = earlier.last(where: { $0.total != nil })
        if let base { kept.insert(base, at: 0) }
        if let lim = earlier.last(where: { $0.limits != nil }), lim != base { kept.insert(lim, at: 0) }
        return kept
    }

    /// Per-turn usage from cumulative totals. A total that went down is a new baseline, counted as nothing.
    static func responses(_ events: [String: [CodexEvent]], horizon: Date) -> [LoggedResponse] {
        var out: [LoggedResponse] = []
        for (_, list) in events {
            var previous: CodexTotals?
            for event in list {
                guard let total = event.total else { continue }
                let base = previous ?? CodexTotals(input: 0, cachedInput: 0, cacheWrite: 0, output: 0)
                previous = total
                guard event.time >= horizon else { continue }
                let dIn = total.input - base.input, dCached = total.cachedInput - base.cachedInput
                let dWrite = total.cacheWrite - base.cacheWrite, dOut = total.output - base.output
                guard dIn >= 0, dCached >= 0, dWrite >= 0, dOut >= 0, dIn + dOut > 0 else { continue }
                // OpenAI counts cached and cache-written tokens inside input_tokens.
                let fresh = max(0, dIn - dCached - dWrite)
                out.append(LoggedResponse(time: event.time, key: nil, model: "codex",
                                          tokens: TokenTotals(messages: 1, inputTokens: fresh, outputTokens: dOut,
                                                              cacheReadTokens: dCached, cacheWriteTokens: dWrite)))
            }
        }
        return out
    }

    /// One event from a `token_count` line, or nil for anything else.
    static func parseLine(_ data: Data) -> CodexEvent? {
        struct Line: Decodable { var timestamp: String?; var type: String?; var payload: Payload? }
        struct Payload: Decodable { var type: String?; var info: Info?; var rate_limits: Limits? }
        struct Info: Decodable { var total_token_usage: Usage? }
        struct Usage: Decodable {
            var input_tokens: Int?
            var cached_input_tokens: Int?
            var cache_write_input_tokens: Int?
            var output_tokens: Int?
        }
        struct Limits: Decodable { var primary: Window?; var secondary: Window?; var plan_type: String? }
        struct Window: Decodable {
            var used_percent: Double?
            var window_minutes: Double?
            var resets_at: Double?
            var resets_in_seconds: Double?
        }
        guard let line = try? JSONDecoder().decode(Line.self, from: data), line.type == "event_msg",
              let payload = line.payload, payload.type == "token_count",
              let time = line.timestamp.flatMap(AITime.parseISO8601) else { return nil }
        let total = payload.info?.total_token_usage.flatMap { u -> CodexTotals? in
            guard let input = u.input_tokens, let output = u.output_tokens else { return nil }
            return CodexTotals(input: input, cachedInput: u.cached_input_tokens ?? 0, cacheWrite: u.cache_write_input_tokens ?? 0,
                               output: output)
        }
        func window(_ w: Window?) -> CodexLimits.Window? {
            guard let w, w.used_percent != nil || w.resets_at != nil else { return nil }
            // Older versions wrote seconds until the reset, relative to the event.
            let reset = w.resets_at.map { Date(timeIntervalSince1970: $0) } ?? w.resets_in_seconds.map { time.addingTimeInterval($0) }
            return CodexLimits.Window(usedPercent: w.used_percent, windowMinutes: w.window_minutes, resetsAt: reset)
        }
        let limits = payload.rate_limits.flatMap { l -> CodexLimits? in
            let p = window(l.primary), s = window(l.secondary)
            guard p != nil || s != nil else { return nil }
            return CodexLimits(primary: p, secondary: s, plan: l.plan_type)
        }
        guard total != nil || limits != nil else { return nil }
        return CodexEvent(time: time, total: total, limits: limits)
    }
}
