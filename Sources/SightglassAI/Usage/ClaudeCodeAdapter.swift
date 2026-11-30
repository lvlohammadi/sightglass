import Foundation
import SightglassEngine

/// One model response counted from Claude Code's transcripts.
struct LoggedResponse: Sendable, Equatable {
    var time: Date
    /// `message.id` + `requestId`: Claude Code writes one line per content block of a
    /// response, each repeating the same usage, so this key counts each response once.
    var key: String?
    var model: String
    var tokens: TokenTotals
}

/// Claude Code: limits from `~/.claude.json`, usage from the transcripts under `projects/`.
///
/// Read, and nothing else:
/// - `~/.claude.json`, key `cachedUsageUtilization` only: the 5-hour and weekly windows with
///   their reset times, as Claude Code last fetched them, and `fetchedAtMs`. Other keys in the
///   file (account, projects) are skipped by the decoder and never kept.
/// - `~/.claude/projects/**/*.jsonl` (and `~/.config/claude/projects`, and `$CLAUDE_CONFIG_DIR`):
///   assistant lines, `message.usage` with `message.id`, `requestId`, `model` and `timestamp`.
/// The sign-in lives in the keychain and is never read here.
public actor ClaudeCodeAdapter: CodingToolAdapter {
    public nonisolated let tool = CodingTool.claudeCode
    private let stateFile: String
    private let projectRoots: [String]
    private let maxAge: TimeInterval
    private let statusFile: String
    /// The relay is written after each response, so it is older only while Claude Code is idle.
    static let statusLineMaxAge: TimeInterval = 3600

    private var lines = LineFiles()
    private var trees: [String: TreeIndex] = [:]
    private var responses: [String: [LoggedResponse]] = [:]
    /// Every response once, sorted by time; rebuilt only when a transcript changed.
    private var merged: [LoggedResponse] = []
    private var mergedKeys = Set<String>()
    private var mergedValid = false
    /// Responses appended since the last merge; folded in without rebuilding.
    private var appended: [LoggedResponse] = []
    private var stateStamp: (modified: Date, size: UInt64)?
    private var cachedLimits: ParsedLimits?

    /// Reads under `home`. `CLAUDE_CONFIG_DIR`, when set, is also read.
    public init(home: String = NSHomeDirectory(), maxAge: TimeInterval = 15 * 60,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                statusFile: String? = nil) {
        self.statusFile = statusFile ?? ClaudeStatusLine.defaultFile(home: home)
        var roots = [home + "/.claude/projects", home + "/.config/claude/projects"]
        var state = home + "/.claude.json"
        if let custom = environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            roots.insert(custom + "/projects", at: 0)
            if FileManager.default.fileExists(atPath: custom + "/.claude.json") { state = custom + "/.claude.json" }
        }
        self.stateFile = state
        self.projectRoots = roots
        self.maxAge = maxAge
    }

    /// Whether Claude Code's folders exist; reads no file.
    public nonisolated func isInstalled() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: stateFile) || projectRoots.contains { fm.fileExists(atPath: $0) }
    }

    public func read(now: Date, timeZone: TimeZone) async throws -> ToolUsage {
        let fm = FileManager.default
        let roots = projectRoots.filter { fm.fileExists(atPath: $0) }
        let hasState = fm.fileExists(atPath: stateFile)
        guard hasState || !roots.isEmpty else {
            return .notInstalled(tool, looked: [stateFile] + projectRoots, at: now)
        }

        // Limits: the status-line relay first (Claude Code's own figures, written after each response),
        // then the cache in ~/.claude.json for windows that are still open. A window that has ended is
        // not shown: its percentage describes a window that no longer exists.
        var limits: [LimitWindow] = []
        var limitsReason: String?
        var source = UsageSource.usageLogs
        var notes: [String] = []
        if let record = ClaudeStatusLine.read(file: statusFile) {
            limits = record.windows.compactMap { w in
                guard w.resetsAt.map({ $0 > now }) ?? true else { return nil }
                let raw = RawWindow(id: w.key == "five_hour" ? "session" : "weekly_all", label: w.key == "five_hour" ? "5-hour" : "Weekly",
                                    length: w.key == "five_hour" ? 5 * 3600 : 7 * 86_400, percent: w.usedPercentage,
                                    resetsAt: w.resetsAt, isActive: nil)
                return raw.judged(now: now, maxAge: Self.statusLineMaxAge, asOf: record.writtenAt)
            }
            if !limits.isEmpty { source = .statusLine }
        }
        if limits.isEmpty, hasState, case .success(let parsed?) = readLimits() {
            limits = parsed.windows.filter { $0.resetsAt.map { $0 > now } ?? false }
                .map { $0.judged(now: now, maxAge: maxAge, asOf: parsed.fetchedAt) }
            if !limits.isEmpty { source = .localLimitFile }
        }
        if limits.isEmpty {
            limitsReason = "Claude Code reports its limits only to a status line; turn on Live limits"
        }

        // Usage from transcripts: only files touched in the last 7 days can hold entries in any window.
        let horizon = now.addingTimeInterval(-7 * 86_400)
        var listed = Set<String>()
        for root in roots {
            var tree = trees[root] ?? TreeIndex()
            let found = tree.find(under: root, maxDepth: 4, modifiedSince: horizon, now: now)
            trees[root] = tree
            for file in found {
                listed.insert(file.path)
                var fresh: [LoggedResponse] = []
                let restarted = lines.readNewLines(file, containing: Self.needle) { data in
                    if let r = Self.parseTranscriptLine(data) { fresh.append(r) }
                }
                if restarted { responses[file.path] = fresh; mergedValid = false }
                else if !fresh.isEmpty { responses[file.path, default: []] += fresh; appended += fresh }
            }
        }
        lines.retain(only: listed)
        let before = responses.count
        responses = responses.filter { listed.contains($0.key) }
        if responses.count != before { mergedValid = false }
        // Entries that aged out of the 7-day horizon are dropped (each list is in file order, oldest first).
        for (path, list) in responses {
            if let first = list.first, first.time < horizon {
                responses[path] = list.filter { $0.time >= horizon }
                mergedValid = false
            }
        }

        if !mergedValid {
            merged = Self.deduplicated(responses.values.flatMap { $0 }).sorted { $0.time < $1.time }
            mergedKeys = Set(merged.compactMap(\.key))
            mergedValid = true
        } else if !appended.isEmpty {
            // The common case: a running session appended a few lines.
            var needsSort = false
            for r in appended {
                if let key = r.key, !mergedKeys.insert(key).inserted { continue }
                if let last = merged.last, r.time < last.time { needsSort = true }
                merged.append(r)
            }
            if needsSort { merged.sort { $0.time < $1.time } }
        }
        appended = []
        let all = merged
        let estimates = UsageEstimator.estimates(all, now: now, timeZone: timeZone)
        if roots.isEmpty { notes.append("No transcripts folder was found") }

        return ToolUsage(tool: tool, installed: true, source: source, limits: limits,
                         limitsUnavailableReason: limitsReason, estimates: roots.isEmpty ? [] : estimates,
                         estimatesUnavailableReason: roots.isEmpty ? "No transcripts folder was found" : nil, plan: nil,
                         agentSessionIDs: [], readAt: now, files: [statusFile] + (hasState ? [stateFile] : []) + roots.map { $0 + "/**/*.jsonl" },
                         notes: notes)
    }

    static let needle = Array("\"assistant\"".utf8)

    // MARK: Limits

    struct ParsedLimits: Sendable {
        var fetchedAt: Date?
        var windows: [RawWindow]
    }

    struct RawWindow: Sendable, Equatable {
        var id: String
        var label: String
        var length: Double?
        var percent: Double?
        var resetsAt: Date?
        var isActive: Bool?

        func judged(now: Date, maxAge: TimeInterval, asOf: Date?) -> LimitWindow {
            let reading: Reading<Double> = percent.map { .measured($0 / 100) } ?? .unavailable(String(localized: "Claude Code wrote no percentage", bundle: .sightglass))
            return LimitWindow(id: id, label: label, lengthSeconds: length,
                               used: .judge(reading, asOf: asOf, now: now, maxAge: maxAge, validUntil: resetsAt),
                               resetsAt: resetsAt, countdownSeconds: LimitArithmetic.countdown(to: resetsAt, now: now),
                               isActive: isActive)
        }
    }

    private func readLimits() -> Result<ParsedLimits?, SourceError> {
        var st = stat()
        guard lstat(stateFile, &st) == 0 else { return .failure(SourceError("it could not be opened")) }
        let modified = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
        let size = UInt64(max(0, st.st_size))
        if let stamp = stateStamp, stamp.modified == modified, stamp.size == size { return .success(cachedLimits) }
        guard size < 64 << 20, let data = FileManager.default.contents(atPath: stateFile) else {
            return .failure(SourceError("it could not be read"))
        }
        let parsed: ParsedLimits?
        do { parsed = try Self.parseLimits(data) } catch {
            return .failure(SourceError("it is not valid JSON"))
        }
        stateStamp = (modified, size)
        cachedLimits = parsed
        return .success(parsed)
    }

    // The shape of `cachedUsageUtilization`.
    struct Cached: Decodable { var fetchedAtMs: Double?; var utilization: Utilization? }
    struct Utilization: Decodable {
        var five_hour: Window?
        var seven_day: Window?
        var seven_day_opus: Window?
        var seven_day_sonnet: Window?
        var limits: [Limit]?
    }
    struct Window: Decodable { var utilization: Double?; var resets_at: String? }
    struct Limit: Decodable {
        var kind: String?
        var percent: Double?
        var resets_at: String?
        var is_active: Bool?
        var scope: Scope?
    }
    struct Scope: Decodable { var model: Model? }
    struct Model: Decodable { var display_name: String?; var id: String? }

    /// Decodes only `cachedUsageUtilization`; nil when the key is absent or empty.
    static func parseLimits(_ data: Data) throws -> ParsedLimits? {
        // The file is a few hundred kilobytes of other state; decode only the one object when it can be cut out.
        if let slice = JSONSlice.object(after: "\"cachedUsageUtilization\"", in: data),
           let parsed = try? parseCached(slice) {
            return parsed
        }
        struct File: Decodable { var cachedUsageUtilization: Cached? }
        let file = try JSONDecoder().decode(File.self, from: data)
        return file.cachedUsageUtilization.flatMap(convert)
    }

    /// Decodes the `cachedUsageUtilization` object on its own.
    static func parseCached(_ data: Data) throws -> ParsedLimits? {
        convert(try JSONDecoder().decode(Cached.self, from: data))
    }

    static func convert(_ cached: Cached) -> ParsedLimits? {
        guard let u = cached.utilization else { return nil }
        let fetchedAt = cached.fetchedAtMs.map { Date(timeIntervalSince1970: $0 / 1000) }
        var windows: [RawWindow] = []
        if let list = u.limits, !list.isEmpty {
            // The newer list names every window, including per-model weekly ones.
            for (index, limit) in list.enumerated() {
                let kind = limit.kind ?? "limit-\(index)"
                let model = limit.scope?.model?.display_name ?? limit.scope?.model?.id
                let (label, length): (String, Double?) = switch kind {
                case "session": ("5-hour", 5 * 3600)
                case "weekly_all": ("Weekly", 7 * 86_400)
                case "weekly_scoped": (model.map { "Weekly (\($0))" } ?? "Weekly (scoped)", 7 * 86_400)
                default: (kind, nil)
                }
                windows.append(RawWindow(id: model.map { "\(kind):\($0)" } ?? kind, label: label, length: length,
                                         percent: limit.percent, resetsAt: limit.resets_at.flatMap(AITime.parseISO8601),
                                         isActive: limit.is_active))
            }
        } else {
            let named: [(String, String, Double, Window?)] = [
                ("session", "5-hour", 5 * 3600, u.five_hour), ("weekly_all", "Weekly", 7 * 86_400, u.seven_day),
                ("weekly_scoped:Opus", "Weekly (Opus)", 7 * 86_400, u.seven_day_opus),
                ("weekly_scoped:Sonnet", "Weekly (Sonnet)", 7 * 86_400, u.seven_day_sonnet),
            ]
            for (id, label, length, window) in named {
                guard let window else { continue }
                windows.append(RawWindow(id: id, label: label, length: length, percent: window.utilization,
                                         resetsAt: window.resets_at.flatMap(AITime.parseISO8601), isActive: nil))
            }
        }
        return ParsedLimits(fetchedAt: fetchedAt, windows: windows)
    }

    // MARK: Transcripts

    /// One response from an assistant line, or nil for any other line or a malformed one.
    static func parseTranscriptLine(_ data: Data) -> LoggedResponse? {
        struct Line: Decodable {
            var type: String?
            var timestamp: String?
            var requestId: String?
            var message: Message?
        }
        struct Message: Decodable { var id: String?; var model: String?; var usage: Usage? }
        struct Usage: Decodable {
            var input_tokens: Int?
            var output_tokens: Int?
            var cache_creation_input_tokens: Int?
            var cache_read_input_tokens: Int?
        }
        guard let line = try? JSONDecoder().decode(Line.self, from: data), line.type == "assistant",
              let message = line.message, let usage = message.usage,
              let time = line.timestamp.flatMap(AITime.parseISO8601) else { return nil }
        let model = message.model ?? "unknown"
        if model == "<synthetic>" { return nil }           // written by Claude Code itself, not an API response
        let input = usage.input_tokens ?? 0, output = usage.output_tokens ?? 0
        let write = usage.cache_creation_input_tokens ?? 0, read = usage.cache_read_input_tokens ?? 0
        guard input >= 0, output >= 0, write >= 0, read >= 0 else { return nil }
        let key: String? = switch (message.id, line.requestId) {
        case let (id?, request?): id + ":" + request
        case let (id?, nil): id
        default: nil
        }
        return LoggedResponse(time: time, key: key, model: model,
                              tokens: TokenTotals(messages: 1, inputTokens: input, outputTokens: output,
                                                  cacheReadTokens: read, cacheWriteTokens: write))
    }

    /// Each response once, by its key; entries without a key are all kept.
    static func deduplicated(_ list: [LoggedResponse]) -> [LoggedResponse] {
        var seen = Set<String>()
        seen.reserveCapacity(list.count)
        return list.filter { r in
            guard let key = r.key else { return true }
            return seen.insert(key).inserted
        }
    }
}

/// Turns logged responses into the three estimate windows.
enum UsageEstimator {
    static func estimates(_ sorted: [LoggedResponse], now: Date, timeZone: TimeZone) -> [UsageEstimate] {
        let times = sorted.map(\.time)
        return UsageWindowKind.allCases.compactMap { kind in
            guard let interval = LimitArithmetic.window(kind, now: now, timeZone: timeZone, entryTimes: times) else {
                return UsageEstimate(window: kind, start: now, end: now,
                                     totals: .unavailable(String(localized: "No message in the last five hours, so no window is open", bundle: .sightglass)),
                                     byModel: [:], newestEntry: nil)
            }
            var totals = TokenTotals.zero
            var byModel: [String: TokenTotals] = [:]
            var newest: Date?
            for r in sorted where r.time >= interval.start && r.time <= now {
                totals = totals + r.tokens
                byModel[r.model] = (byModel[r.model] ?? .zero) + r.tokens
                newest = r.time
            }
            return UsageEstimate(window: kind, start: interval.start, end: now, totals: .estimated(totals), byModel: byModel,
                                 newestEntry: newest)
        }
    }
}
