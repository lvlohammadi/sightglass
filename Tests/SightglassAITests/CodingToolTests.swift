import Foundation
import SQLite3
import Synchronization
import SightglassEngine
import Testing
@testable import SightglassAI

@Suite("Claude Code")
struct ClaudeCodeTests {
    @Test("Limits come from cachedUsageUtilization's list, with the account fields ignored")
    func limitsList() throws {
        let parsed = try #require(try ClaudeCodeAdapter.parseLimits(Fixture.data("claude-state.json")))
        #expect(parsed.fetchedAt == utc("2025-11-29T06:00:00Z"))
        #expect(parsed.windows.map(\.id) == ["session", "weekly_all", "weekly_scoped:Fable"])
        #expect(parsed.windows.map(\.label) == ["5-hour", "Weekly", "Weekly (Fable)"])
        #expect(parsed.windows.map(\.percent) == [10, 17, 0])
        #expect(parsed.windows[0].resetsAt == utc("2025-11-29T08:10:00Z").addingTimeInterval(0.969579))
        #expect(parsed.windows[1].isActive == true)
    }

    @Test("Older files without the list use five_hour and seven_day; bad fields become unavailable")
    func limitsLegacy() throws {
        let parsed = try #require(try ClaudeCodeAdapter.parseLimits(Fixture.data("claude-state-legacy.json")))
        #expect(parsed.windows.map(\.id) == ["session", "weekly_all", "weekly_scoped:Opus"])
        #expect(parsed.windows[0].percent == 55.5)
        #expect(parsed.windows[1].percent == nil)
        #expect(parsed.windows[2].resetsAt == nil)
        let now = utc("2025-11-29T06:05:00Z")
        let weekly = parsed.windows[1].judged(now: now, maxAge: 900, asOf: parsed.fetchedAt)
        #expect(weekly.used.current.value == nil)
        let opus = parsed.windows[2].judged(now: now, maxAge: 900, asOf: parsed.fetchedAt)
        #expect(opus.countdownSeconds.value == nil)
    }

    @Test("No cached usage and a truncated file are told apart")
    func limitsMissingAndMalformed() throws {
        #expect(try ClaudeCodeAdapter.parseLimits(Fixture.data("claude-state-none.json")) == nil)
        #expect(throws: (any Error).self) { try ClaudeCodeAdapter.parseLimits(Fixture.data("claude-state-truncated.json")) }
    }

    @Test("Transcript lines: one response per message and request, synthetic and malformed lines dropped")
    func transcriptParsing() throws {
        let lines = try Fixture.text("claude-transcript.jsonl").split(separator: "\n").map { Data($0.utf8) }
        let parsed = lines.compactMap(ClaudeCodeAdapter.parseTranscriptLine)
        // a-1 and a-2 (same response), a-3, a-5 (missing fields → 0). a-4 synthetic, a-6 negative,
        // a-7 no timestamp, a-8 truncated, user and summary lines are not responses.
        #expect(parsed.count == 4)
        let unique = ClaudeCodeAdapter.deduplicated(parsed)
        #expect(unique.count == 3)
        #expect(unique.map(\.key) == ["msg_A:req_A", "msg_B:req_B", "msg_C:req_C"])
        #expect(unique[0].tokens == TokenTotals(messages: 1, inputTokens: 3, outputTokens: 150, cacheReadTokens: 20000, cacheWriteTokens: 1000))
        #expect(unique[2].tokens == TokenTotals(messages: 1, inputTokens: 0, outputTokens: 7, cacheReadTokens: 0, cacheWriteTokens: 0))
    }

    @Test("Adapter: ended windows from an old fetch are dropped; estimates from transcripts, today in the injected zone")
    func adapterEndToEnd() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try home.copy(fixture: "claude-state.json", to: ".claude.json")
        try home.copy(fixture: "claude-transcript.jsonl", to: ".claude/projects/-tmp-p/s-1.jsonl")
        // The transcript file must look recent to be read.
        let adapter = ClaudeCodeAdapter(home: home.path, environment: [:])
        let now = utc("2026-11-28T23:00:00Z")                 // 02:30 on the 29th in Tehran
        let usage = try await adapter.read(now: now, timeZone: zone("Asia/Tehran"))

        #expect(usage.installed)
        // Fetched a year earlier: every window ended long ago, so none is shown (no stale card) and the
        // reason says where live limits come from.
        #expect(usage.source == .usageLogs)
        #expect(usage.limits.isEmpty)
        #expect(usage.limitsUnavailableReason?.contains("status line") == true)
        let today = try #require(usage.estimates.first { $0.window == .today })
        // Tehran midnight is 20:30Z, so msg_A at 20:00Z is yesterday; msg_B and msg_C are today.
        #expect(today.start == utc("2026-11-28T20:30:00Z"))
        #expect(today.totals.isEstimated)
        #expect(today.totals.value?.messages == 2)
        #expect(today.totals.value?.outputTokens == 27)
        #expect(today.byModel["claude-sonnet-5-5"]?.cacheReadTokens == 5000)
        let week = try #require(usage.estimates.first { $0.window == .last7Days })
        #expect(week.totals.value?.messages == 3)
        #expect(week.totals.value?.totalTokens == 21_153 + 5030 + 7)
        let block = try #require(usage.estimates.first { $0.window == .currentBlock })
        #expect(block.start == utc("2026-11-28T20:00:00Z"))
        #expect(block.totals.value?.messages == 3)
    }

    @Test("Adapter: appended lines are read incrementally; a partial line waits; a rewritten file starts over")
    func incremental() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let rel = ".claude/projects/p/s.jsonl"
        func line(_ id: String, _ t: String, out: Int) -> String {
            #"{"type":"assistant","requestId":"r\#(id)","timestamp":"\#(t)","message":{"id":"m\#(id)","model":"m","usage":{"input_tokens":1,"output_tokens":\#(out)}}}"#
        }
        try home.write(rel, line("1", "2026-11-28T10:00:00Z", out: 10) + "\n")
        let adapter = ClaudeCodeAdapter(home: home.path, environment: [:])
        let now = utc("2026-11-28T12:00:00Z")
        func weekOut() async throws -> Int? {
            try await adapter.read(now: now, timeZone: zone("UTC")).estimates.first { $0.window == .last7Days }?.totals.value?.outputTokens
        }
        #expect(try await weekOut() == 10)
        let second = line("2", "2026-11-28T11:00:00Z", out: 5)
        try home.append(rel, String(second.prefix(40)))                 // half a line
        #expect(try await weekOut() == 10)
        try home.append(rel, String(second.dropFirst(40)) + "\n")       // the rest
        #expect(try await weekOut() == 15)
        try home.write(rel, line("3", "2026-11-28T11:30:00Z", out: 1) + "\n")   // replaced, shorter
        #expect(try await weekOut() == 1)
    }

    @Test("Adapter: present with no transcripts and no state file means not installed")
    func notInstalled() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let usage = try await ClaudeCodeAdapter(home: home.path, environment: [:]).read(now: Date(), timeZone: .current)
        #expect(!usage.installed)
        #expect(usage.limits.isEmpty)
        #expect(usage.estimates.isEmpty)
        #expect(usage.limitsUnavailableReason?.contains("not installed") == true)
    }
}

@Suite("Codex")
struct CodexTests {
    @Test("token_count lines: totals, limits, the older relative reset, malformed lines dropped")
    func parsing() throws {
        let events = try Fixture.text("codex-rollout.jsonl").split(separator: "\n").compactMap { CodexAdapter.parseLine(Data($0.utf8)) }
        #expect(events.count == 4)
        #expect(events[0].total == nil)
        #expect(events[0].limits?.primary?.resetsAt == Date(timeIntervalSince1970: 1_764_378_000))
        #expect(events[1].total == CodexAdapter.CodexTotals(input: 10000, cachedInput: 8000, cacheWrite: 0, output: 200))
        #expect(events[2].limits == nil)
        // resets_in_seconds counts from the event's own time.
        #expect(events[3].limits?.primary?.resetsAt == utc("2026-11-28T22:45:00Z").addingTimeInterval(9000))
        #expect(events[3].limits?.plan == "plus")
    }

    @Test("Usage is the growth of each session's total; a repeated total is not a turn")
    func deltas() throws {
        let events = try Fixture.text("codex-rollout.jsonl").split(separator: "\n").compactMap { CodexAdapter.parseLine(Data($0.utf8)) }
        let r = CodexAdapter.responses(["f": events], horizon: utc("2026-11-21T00:00:00Z"))
        #expect(r.count == 2)
        #expect(r[0].tokens == TokenTotals(messages: 1, inputTokens: 2000, outputTokens: 200, cacheReadTokens: 8000, cacheWriteTokens: 0))
        #expect(r[1].tokens == TokenTotals(messages: 1, inputTokens: 3000, outputTokens: 300, cacheReadTokens: 12000, cacheWriteTokens: 0))
        // Only the second turn falls after 21:00, but the first is its baseline.
        let late = CodexAdapter.responses(["f": events], horizon: utc("2026-11-28T21:00:00Z"))
        #expect(late.map(\.tokens.outputTokens) == [300])
        // A total that went down is a new baseline, counted as nothing.
        let reset = [events[1], CodexAdapter.CodexEvent(time: utc("2026-11-28T23:00:00Z"), total: .init(input: 5, cachedInput: 0, cacheWrite: 0, output: 1), limits: nil)]
        #expect(CodexAdapter.responses(["f": reset], horizon: utc("2026-11-21T00:00:00Z")).count == 1)
    }

    @Test("Compacting keeps the last total before the horizon as the baseline, not a limits-only event")
    func compactBaseline() {
        func event(_ time: String, total: Int?, limits: Bool = false) -> CodexAdapter.CodexEvent {
            let window = CodexAdapter.CodexLimits.Window(usedPercent: 5, windowMinutes: 300, resetsAt: nil)
            return CodexAdapter.CodexEvent(
                time: utc(time), total: total.map { CodexAdapter.CodexTotals(input: $0, cachedInput: 0, cacheWrite: 0, output: $0 / 10) },
                limits: limits ? CodexAdapter.CodexLimits(primary: window, secondary: nil, plan: nil) : nil)
        }
        // A session that began before the horizon: its last event before it has limits and no total.
        let old = [event("2026-11-10T10:00:00Z", total: 1_000_000), event("2026-11-10T10:00:05Z", total: nil, limits: true)]
        let recent = [event("2026-11-28T20:00:00Z", total: 1_010_000)]
        let horizon = utc("2026-11-21T00:00:00Z")
        let kept = CodexAdapter.compact(old + recent, horizon: horizon)
        #expect(kept.count == 3)
        #expect(kept.contains { $0.limits != nil })
        #expect(CodexAdapter.responses(["f": kept], horizon: horizon).map(\.tokens.inputTokens) == [10_000])
        // The same when the old session is compacted first and resumed later.
        let resumed = CodexAdapter.compact(CodexAdapter.compact(old, horizon: horizon) + recent, horizon: horizon)
        #expect(CodexAdapter.responses(["f": resumed], horizon: horizon).map(\.tokens.inputTokens) == [10_000])
    }

    @Test("Adapter: limits measured while fresh, with a countdown; stale after the allowed age")
    func adapterLimits() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try home.copy(fixture: "codex-rollout.jsonl", to: ".codex/sessions/2026/11/28/rollout-a.jsonl")
        let adapter = CodexAdapter(home: home.path, maxAge: 900, environment: [:])
        let fresh = try await adapter.read(now: utc("2026-11-28T22:50:00Z"), timeZone: zone("UTC"))
        #expect(fresh.plan == "plus")
        let five = try #require(fresh.limits.first { $0.id == "five-hour" })
        #expect(five.used.current == .measured(0.03))
        #expect(five.used.asOf == utc("2026-11-28T22:45:00Z"))
        #expect(abs((five.countdownSeconds.value ?? 0) - (9000 - 300)) < 1e-6)
        #expect(five.lengthSeconds == 18_000)
        let weekly = try #require(fresh.limits.first { $0.id == "weekly" })
        #expect(weekly.used.current == .measured(0.42))

        let later = try await adapter.read(now: utc("2026-11-28T23:30:00Z"), timeZone: zone("UTC"))
        let staleFive = try #require(later.limits.first { $0.id == "five-hour" })
        #expect(staleFive.used.current.value == nil)
        #expect(staleFive.used.lastKnown == .measured(0.03))
        #expect(staleFive.used.staleSince == utc("2026-11-28T22:45:00Z"))
        // The reset time is still the tool's own, so the countdown stays measured.
        #expect(abs((staleFive.countdownSeconds.value ?? 0) - (9000 - 2700)) < 1e-6)

        let today = try #require(later.estimates.first { $0.window == .today })
        #expect(today.totals.value?.messages == 2)
        #expect(today.totals.value?.totalTokens == 25_500)
    }

    @Test("Adapter: no Codex folder means not installed; an empty one has no limits yet")
    func missing() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let none = try await CodexAdapter(home: home.path, environment: [:]).read(now: Date(), timeZone: .current)
        #expect(!none.installed)
        try FileManager.default.createDirectory(atPath: home.path + "/.codex/sessions", withIntermediateDirectories: true)
        let empty = try await CodexAdapter(home: home.path, environment: [:]).read(now: Date(), timeZone: .current)
        #expect(empty.installed)
        #expect(empty.limits.isEmpty)
        #expect(empty.limitsUnavailableReason != nil)
    }
}

@Suite("Cursor")
struct CursorTests {
    static func makeDatabase(_ path: String, _ sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let db else { throw TestError("open") }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw TestError(String(cString: sqlite3_errmsg(db))) }
    }

    @Test("Plan from its own key only; requests that wrote code per window; no tokens, no limits")
    func adapter() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let state = home.path + "/Library/Application Support/Cursor/User/globalStorage"
        try FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true)
        try Self.makeDatabase(state + "/state.vscdb", """
            CREATE TABLE ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB);
            INSERT INTO ItemTable VALUES ('cursorAuth/stripeMembershipType', 'pro');
            INSERT INTO ItemTable VALUES ('cursorAuth/accessToken', 'secret-token-never-read');
            """)
        try FileManager.default.createDirectory(atPath: home.path + "/.cursor/ai-tracking", withIntermediateDirectories: true)
        let now = utc("2026-11-28T12:00:00Z")
        let ms = { (d: Date) in Int64(d.timeIntervalSince1970 * 1000) }
        try Self.makeDatabase(home.path + "/.cursor/ai-tracking/ai-code-tracking.db", """
            CREATE TABLE ai_code_hashes (hash TEXT PRIMARY KEY, source TEXT NOT NULL, fileExtension TEXT, fileName TEXT,
              requestId TEXT, conversationId TEXT, timestamp INTEGER, createdAt INTEGER NOT NULL, model TEXT);
            INSERT INTO ai_code_hashes VALUES ('h1','composer','swift','a.swift','r1','c1',0,\(ms(utc("2026-11-28T10:00:00Z"))),'composer-2.5');
            INSERT INTO ai_code_hashes VALUES ('h2','composer','swift','b.swift','r1','c1',0,\(ms(utc("2026-11-28T10:00:01Z"))),'composer-2.5');
            INSERT INTO ai_code_hashes VALUES ('h3','cli','swift','c.swift','r2','c2',0,\(ms(utc("2026-11-25T10:00:00Z"))),NULL);
            INSERT INTO ai_code_hashes VALUES ('h4','cli','swift','d.swift',NULL,'c2',0,\(ms(utc("2026-11-28T11:00:00Z"))),'x');
            INSERT INTO ai_code_hashes VALUES ('h5','cli','swift','e.swift','r9','c9',0,\(ms(utc("2026-11-01T10:00:00Z"))),'old');
            """)
        let usage = try await CursorAdapter(home: home.path, appPath: home.path + "/NoApp.app").read(now: now, timeZone: zone("UTC"))
        #expect(usage.installed)
        #expect(usage.plan == "pro")
        #expect(usage.limits.isEmpty)
        #expect(usage.limitsUnavailableReason?.contains("server") == true)
        let today = try #require(usage.estimates.first { $0.window == .today })
        #expect(today.codeRequests == .estimated(1))
        #expect(today.codeRequestsByModel == ["composer-2.5": 1])
        #expect(today.totals.value == nil)                       // tokens unknown: a dash, never 0
        let week = try #require(usage.estimates.first { $0.window == .last7Days })
        #expect(week.codeRequests == .estimated(2))
        #expect(week.codeRequestsByModel?["unknown"] == 1)
        #expect(!usage.estimates.contains { $0.window == .currentBlock })
    }

    @Test("A plan stored as a JSON string is unquoted")
    func unquote() {
        #expect(CursorAdapter.unquoted("\"pro\"") == "pro")
        #expect(CursorAdapter.unquoted("pro") == "pro")
    }

    @Test("A broken database is a reason, not a crash or a zero")
    func broken() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try home.write(".cursor/ai-tracking/ai-code-tracking.db", "this is not sqlite")
        let usage = try await CursorAdapter(home: home.path, appPath: "/nonexistent").read(now: Date(), timeZone: .current)
        #expect(usage.installed)
        #expect(usage.estimates.isEmpty)
        #expect(usage.estimatesUnavailableReason != nil)
        #expect(usage.plan == nil)
    }
}

@Suite("Usage reader")
struct UsageReaderTests {
    struct Throwing: CodingToolAdapter {
        let tool: CodingTool
        func read(now: Date, timeZone: TimeZone) async throws -> ToolUsage { throw TestError("format changed") }
    }

    struct Hanging: CodingToolAdapter {
        let tool: CodingTool
        func read(now: Date, timeZone: TimeZone) async throws -> ToolUsage {
            try? await Task.sleep(for: .seconds(30))
            return .notInstalled(tool, looked: [], at: now)
        }
    }

    /// Succeeds once with a fresh limit, then fails.
    final class Flaky: CodingToolAdapter, Sendable {
        let tool = CodingTool.codex
        let calls = Mutex(0)
        func read(now: Date, timeZone: TimeZone) async throws -> ToolUsage {
            let n = calls.withLock { $0 += 1; return $0 }
            guard n == 1 else { throw TestError("disk gone") }
            let w = LimitWindow(id: "five-hour", label: "5-hour", lengthSeconds: 18000,
                                used: .judge(.measured(0.5), asOf: now, now: now, maxAge: 900), resetsAt: now.addingTimeInterval(3600),
                                countdownSeconds: .measured(3600))
            var u = ToolUsage.notInstalled(tool, looked: [], at: now)
            u.installed = true; u.source = .localLimitFile; u.limits = [w]; u.limitsUnavailableReason = nil
            return u
        }
    }

    @Test("One adapter throwing or hanging does not affect the others")
    func isolation() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try home.copy(fixture: "codex-rollout.jsonl", to: ".codex/sessions/2026/11/28/r.jsonl")
        let reader = CodingToolUsageReader(
            adapters: [Throwing(tool: .claudeCode), CodexAdapter(home: home.path, environment: [:]), Hanging(tool: .cursor)],
            policy: UsagePolicy(adapterTimeout: .milliseconds(300)), consent: { _ in true })
        let clock = ContinuousClock()
        let start = clock.now
        let result = await reader.read(now: utc("2026-11-28T22:50:00Z"))
        #expect(clock.now - start < .seconds(5))
        #expect(result.map(\.tool) == [.claudeCode, .codex, .cursor])
        #expect(result[0].limitsUnavailableReason?.contains("format changed") == true)
        #expect(result[1].limits.count == 2)
        #expect(result[2].limitsUnavailableReason?.contains("longer than") == true)
    }

    @Test("After a failed read the last figures are stale, never current")
    func staleAfterFailure() async {
        let reader = CodingToolUsageReader(adapters: [Flaky()], consent: { _ in true })
        let t0 = utc("2026-11-28T10:00:00Z")
        let first = await reader.read(now: t0)
        #expect(first[0].limits[0].used.current == .measured(0.5))
        let second = await reader.read(now: t0.addingTimeInterval(60))
        let w = second[0].limits[0]
        #expect(w.used.current.value == nil)
        #expect(w.used.lastKnown == .measured(0.5))
        #expect(w.used.staleSince == t0)
        #expect(w.countdownSeconds == .measured(3540))
    }

    @Test("Nothing installed: every tool unavailable with a reason, no zeros")
    func nothingInstalled() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let reader = CodingToolUsageReader(adapters: [ClaudeCodeAdapter(home: home.path, environment: [:]),
                                                      CodexAdapter(home: home.path, environment: [:]),
                                                      CursorAdapter(home: home.path, appPath: home.path + "/Cursor.app")],
                                           consent: { _ in true })
        let result = await reader.read(now: Date())
        #expect(result.count == 3)
        for u in result {
            #expect(!u.installed)
            #expect(u.source == .none)
            #expect(u.limits.isEmpty && u.estimates.isEmpty)
            #expect(u.limitsUnavailableReason != nil && u.estimatesUnavailableReason != nil)
        }
        let json = String(decoding: try JSONOutput.encoder().encode(result), as: UTF8.self)
        #expect(!json.contains("\"value\" : 0"))
    }
}

@Suite("Sign-in opt-in")
struct SignInTests {
    final class Spy: SignInLimitSource, Sendable {
        let tool: CodingTool
        let calls = Mutex(0)
        init(_ tool: CodingTool) { self.tool = tool }
        func exactLimits(now: Date) async throws -> [LimitWindow] {
            calls.withLock { $0 += 1 }
            return [LimitWindow(id: "x", label: "X", lengthSeconds: nil, used: .judge(.measured(0.1), asOf: now, now: now, maxAge: 60),
                                resetsAt: nil, countdownSeconds: .unavailable("n/a"))]
        }
    }

    @Test("Off by default: a registered source is never called")
    func offByDefault() async {
        let spy = Spy(.claudeCode)
        let gate = SignInGate(sources: [.claudeCode: spy])
        #expect(SignInOptIn.none.allowed.isEmpty)
        guard case .notAllowed = await gate.limits(for: .claudeCode, now: Date()) else { Issue.record("called without opt-in"); return }
        #expect(spy.calls.withLock { $0 } == 0)
    }

    @Test("Allowed for one tool only calls that tool's source")
    func perTool() async {
        let claude = Spy(.claudeCode), codex = Spy(.codex)
        let gate = SignInGate(optIn: SignInOptIn(allowed: [.codex]), sources: [.claudeCode: claude, .codex: codex])
        _ = await gate.limits(for: .claudeCode, now: Date())
        guard case .limits(let l) = await gate.limits(for: .codex, now: Date()) else { Issue.record("not called"); return }
        #expect(l.count == 1)
        #expect(claude.calls.withLock { $0 } == 0)
        #expect(codex.calls.withLock { $0 } == 1)
        guard case .notAllowed = await gate.limits(for: .cursor, now: Date()) else { Issue.record("not allowed expected"); return }
        let cursorAllowed = SignInGate(optIn: SignInOptIn(allowed: [.cursor]), sources: [.codex: codex])
        guard case .noSource = await cursorAllowed.limits(for: .cursor, now: Date()) else { Issue.record("no source expected"); return }
    }

    @Test("The reader goes through the gate and labels sign-in figures")
    func readerUsesGate() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let spy = Spy(.codex)
        let off = CodingToolUsageReader(adapters: [CodexAdapter(home: home.path, environment: [:])], gate: SignInGate(sources: [.codex: spy]), consent: { _ in true })
        _ = await off.read(now: Date())
        #expect(spy.calls.withLock { $0 } == 0)
        let on = CodingToolUsageReader(adapters: [CodexAdapter(home: home.path, environment: [:])],
                                       gate: SignInGate(optIn: SignInOptIn(allowed: [.codex]), sources: [.codex: spy]), consent: { _ in true })
        let r = await on.read(now: Date())
        #expect(spy.calls.withLock { $0 } == 1)
        #expect(r[0].source == .signIn)
    }
}

@Suite("Local file consent")
struct LocalFileConsentTests {
    @Test("Without consent no file is read: the tool shows why, and allowing it reads on the next poll")
    func gate() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try home.copy(fixture: "codex-rollout.jsonl", to: ".codex/sessions/2026/11/28/r.jsonl")
        let allowed = Mutex(Set<CodingTool>())
        let reader = CodingToolUsageReader(adapters: [CodexAdapter(home: home.path, environment: [:]),
                                                      CursorAdapter(home: home.path, appPath: home.path + "/Cursor.app")],
                                           consent: { tool in allowed.withLock { $0.contains(tool) } })
        let before = await reader.read(now: utc("2026-11-28T22:50:00Z"))
        #expect(before[0].installed)                       // the folder exists; nothing was opened
        #expect(before[0].limits.isEmpty && before[0].estimates.isEmpty && before[0].files.isEmpty)
        #expect(before[0].limitsUnavailableReason?.contains("not allowed") == true)
        #expect(!before[1].installed)                      // Cursor is absent
        #expect(await !reader.consentChanged())
        allowed.withLock { _ = $0.insert(.codex) }
        #expect(await reader.consentChanged())
        let after = await reader.read(now: utc("2026-11-28T22:50:00Z"))
        #expect(after[0].limits.count == 2)
        #expect(!after[0].files.isEmpty)
    }

    @Test("The stored answer: absent means not allowed")
    func stored() throws {
        let defaults = try #require(TestDefaults.suite("sightglass.test.consent-\(UUID().uuidString)"))
        #expect(!AIUsageSettings.localFilesAllowed(.claudeCode, defaults: defaults))
        defaults.set(true, forKey: AIUsageSettings.localFilesKey(.claudeCode))
        #expect(AIUsageSettings.localFilesAllowed(.claudeCode, defaults: defaults))
        #expect(!AIUsageSettings.localFilesAllowed(.codex, defaults: defaults))
    }
}
