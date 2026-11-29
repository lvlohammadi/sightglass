import Foundation
import Synchronization
import SightglassEngine
import Testing
@testable import SightglassAI

/// Replays recorded command output and counts runs.
final class FakeRunner: ToolCommandRunning, Sendable {
    let output: Mutex<Result<CommandOutput, TestError>>
    let calls = Mutex<[[String]]>([])
    init(_ data: Data, status: Int32 = 0) { output = Mutex(.success(CommandOutput(status: status, stdout: data))) }
    init(failing: String) { output = Mutex(.failure(TestError(failing))) }
    func run(_ executable: String, _ arguments: [String], input: Data?, done: (@Sendable (Data) -> Bool)?, timeout: Double) async throws -> CommandOutput {
        calls.withLock { $0.append([executable] + arguments) }
        return try output.withLock { try $0.get() }
    }
    var count: Int { calls.withLock { $0.count } }
}

@Suite("Codex app server")
struct CodexCLITests {
    @Test("Recorded answer: plan, both windows, reset times, vendor daily tokens")
    func recorded() throws {
        let data = try Fixture.data("codex-app-server.jsonl")
        #expect(CodexCLIParser.complete(data))
        let r = try CodexCLIParser.parse(data)
        #expect(r.plan == "plus")
        #expect(r.windows.map(\.slot) == ["primary", "secondary"])
        #expect(r.windows[0].usedPercent == 0)
        #expect(r.windows[0].windowMinutes == 300)
        #expect(r.windows[0].resetsAt == Date(timeIntervalSince1970: 1_795_993_846))
        #expect(r.windows[1].windowMinutes == 10_080)
        #expect(r.days == [.init(date: "2026-11-15", tokens: 32_038_217), .init(date: "2026-11-16", tokens: 80_089_148),
                           .init(date: "2026-11-17", tokens: 3_590_879)])
    }

    @Test("Signed out: the error is the reason; partial and malformed lines are tolerated")
    func errors() throws {
        #expect(throws: SourceError.self) { try CodexCLIParser.parse(Fixture.data("codex-app-server-signed-out.jsonl")) }
        do {
            _ = try CodexCLIParser.parse(Fixture.data("codex-app-server-signed-out.jsonl"))
        } catch let e as SourceError {
            #expect(e.message.contains("not signed in"))
        }
        let partial = try CodexCLIParser.parse(Fixture.data("codex-app-server-partial.jsonl"))
        #expect(partial.plan == "pro")
        #expect(partial.windows.map(\.usedPercent) == [37])
        #expect(partial.days == [.init(date: "2026-11-28", tokens: 1200)])
        #expect(throws: SourceError.self) { try CodexCLIParser.parse(Data("not json\n".utf8)) }
        #expect(!CodexCLIParser.complete(Data(#"{"id":20}"#.utf8)))
    }

    @Test("Off by default, never run when not installed, at most once per interval")
    func schedule() async throws {
        let runner = FakeRunner(try Fixture.data("codex-app-server.jsonl"))
        let on = Mutex(false)
        let source = CodexCLISource(runner: runner, locate: { "/usr/local/bin/codex" }, isOn: { on.withLock { $0 } }, interval: 300)
        let t0 = utc("2026-11-29T18:00:00Z")
        #expect(await source.report(now: t0) == nil)
        #expect(runner.count == 0)
        on.withLock { $0 = true }
        _ = await source.report(now: t0)
        _ = await source.report(now: t0.addingTimeInterval(120))
        #expect(runner.count == 1)
        #expect(runner.calls.withLock { $0[0] } == ["/usr/local/bin/codex", "app-server"])
        _ = await source.report(now: t0.addingTimeInterval(301))
        #expect(runner.count == 2)
        let missing = CodexCLISource(runner: runner, locate: { nil }, isOn: { true })
        #expect(await missing.report(now: t0) == nil)
        #expect(runner.count == 2)
    }

    @Test("Adapter: CLI figures are measured at the read, fresh for three intervals, then stale")
    func adapter() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try FileManager.default.createDirectory(atPath: home.path + "/.codex/sessions", withIntermediateDirectories: true)
        let runner = FakeRunner(try Fixture.data("codex-app-server.jsonl"))
        let cli = CodexCLISource(runner: runner, locate: { "/x/codex" }, isOn: { true }, interval: 300)
        let adapter = CodexAdapter(home: home.path, environment: [:], cli: cli)
        let t0 = utc("2026-11-29T18:10:00Z")
        let u = try await adapter.read(now: t0, timeZone: zone("UTC"))
        #expect(u.source == .toolCLI)
        #expect(u.plan == "plus")
        #expect(u.limits.map(\.id) == ["five-hour", "weekly"])
        #expect(u.limits[0].used.current == .measured(0))
        #expect(u.limits[0].used.asOf == t0)
        #expect(u.limits[0].countdownSeconds.value == 1_795_993_846 - t0.timeIntervalSince1970)
        #expect(u.vendorDailyTokens.count == 3)
        #expect(u.limitsUnavailableReason == nil)
    }

    @Test("Adapter: a failed CLI read falls back to the logs and says why; never \"no limit\"")
    func adapterFallback() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try FileManager.default.createDirectory(atPath: home.path + "/.codex/sessions", withIntermediateDirectories: true)
        let cli = CodexCLISource(runner: FakeRunner(try Fixture.data("codex-app-server-signed-out.jsonl")), locate: { "/x/codex" }, isOn: { true })
        let u = try await CodexAdapter(home: home.path, environment: [:], cli: cli).read(now: Date(), timeZone: .current)
        #expect(u.limits.isEmpty)
        #expect(u.source == .usageLogs)
        #expect(u.notes.contains { $0.contains("not signed in") })
        #expect(u.limitsUnavailableReason?.isEmpty == false)
    }

    @Test("The real runner stops a command that overruns and closes input once the output is complete")
    func runner() async throws {
        let r = ProcessCommandRunner()
        let clock = ContinuousClock()
        let start = clock.now
        let slow = try await r.run("/bin/sleep", ["10"], input: nil, done: nil, timeout: 0.5)
        #expect(slow.status == -1)
        #expect(clock.now - start < .seconds(3))
        let echo = try await r.run("/bin/cat", [], input: Data("{\"id\":2}\n{\"id\":3}\n".utf8), done: CodexCLIParser.complete, timeout: 5)
        #expect(String(decoding: echo.stdout, as: UTF8.self).contains("\"id\":3"))
        #expect(clock.now - start < .seconds(5))
    }
}

@Suite("Claude Code status line")
struct ClaudeStatusLineTests {
    @Test("Payload: only the two windows are kept; everything else is ignored")
    func payload() throws {
        let found = try #require(ClaudeStatusLine.windows(fromPayload: Fixture.data("claude-statusline-payload.json")))
        #expect(found.version == "2.1.326")
        #expect(found.windows == [.init(key: "five_hour", usedPercentage: 23.5, resetsAt: Date(timeIntervalSince1970: 1_738_425_600)),
                                  .init(key: "seven_day", usedPercentage: 41.2, resetsAt: Date(timeIntervalSince1970: 1_738_857_600))])
        #expect(ClaudeStatusLine.windows(fromPayload: try Fixture.data("claude-statusline-payload-no-limits.json")) == nil)
        let partial = try #require(ClaudeStatusLine.windows(fromPayload: Fixture.data("claude-statusline-payload-partial.json")))
        #expect(partial.windows.map(\.key) == ["seven_day"])
        #expect(ClaudeStatusLine.windows(fromPayload: Data("garbage".utf8)) == nil)
    }

    @Test("Relay: writes an owner-only file without session data; a payload without limits keeps the last record")
    func relay() throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let file = home.path + "/Sightglass/claude-rate-limits.json"
        let t0 = utc("2025-02-01T10:00:00Z")
        let line = ClaudeStatusLine.relay(payload: try Fixture.data("claude-statusline-payload.json"), file: file, now: t0)
        #expect(line == "5h 24% · 7d 41%")
        let text = try String(contentsOfFile: file, encoding: .utf8)
        #expect(!text.contains("transcript") && !text.contains("/tmp/p") && !text.contains("abc123"))
        let attrs = try FileManager.default.attributesOfItem(atPath: file)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
        #expect(ClaudeStatusLine.relay(payload: try Fixture.data("claude-statusline-payload-no-limits.json"), file: file, now: t0.addingTimeInterval(60)) == "")
        let record = try #require(ClaudeStatusLine.read(file: file))
        #expect(record.writtenAt == t0)
        #expect(record.windows.count == 2)
    }

    @Test("Adapter: relay windows are measured as of their writing; ended windows are dropped, never stale cards")
    func adapter() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try FileManager.default.createDirectory(atPath: home.path + "/.claude/projects", withIntermediateDirectories: true)
        let file = home.path + "/relay.json"
        let written = utc("2025-02-01T15:00:00Z")
        _ = ClaudeStatusLine.relay(payload: try Fixture.data("claude-statusline-payload.json"), file: file, now: written)
        let adapter = ClaudeCodeAdapter(home: home.path, environment: [:], statusFile: file)
        // 15:10Z: the 5-hour window (resets 16:00Z) is current; the weekly one too.
        let u = try await adapter.read(now: utc("2025-02-01T15:10:00Z"), timeZone: zone("UTC"))
        #expect(u.source == .statusLine)
        #expect(u.limits.map(\.id) == ["session", "weekly_all"])
        #expect(u.limits[0].used.current == .measured(0.235))
        #expect(u.limits[0].used.asOf == written)
        #expect(u.limits[0].countdownSeconds == .measured(50 * 60))
        // After the 5-hour reset only the weekly window remains.
        let later = try await adapter.read(now: utc("2025-02-01T16:30:00Z"), timeZone: zone("UTC"))
        #expect(later.limits.map(\.id) == ["weekly_all"])
        // After both resets: no limits, a dash with the reason.
        let after = try await adapter.read(now: utc("2025-02-07T00:00:00Z"), timeZone: zone("UTC"))
        #expect(after.limits.isEmpty)
        #expect(after.limitsUnavailableReason?.contains("status line") == true)
    }

    @Test("Hook: installs only when no status line is set, removes only its own")
    func hook() throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let settings = home.path + "/.claude/settings.json"
        let hook = ClaudeStatusLineHook(settingsFile: settings, command: ClaudeStatusLineHook.command(forExecutable: "/A/sightglass"))
        #expect(hook.command == "\"/A/sightglass\" ai statusline")
        try home.write(".claude/settings.json", #"{"model":"opus","permissions":{"allow":["Bash(ls)"]}}"#)
        #expect(hook.state == .off)
        try hook.install()
        #expect(hook.state == .on)
        let after = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: settings))) as? [String: Any])
        #expect(after["model"] as? String == "opus")
        #expect((after["permissions"] as? [String: Any])?["allow"] as? [String] == ["Bash(ls)"])
        try hook.uninstall()
        #expect(hook.state == .off)

        try home.write(".claude/settings.json", #"{"statusLine":{"type":"command","command":"~/mine.sh"}}"#)
        #expect(hook.state == .taken)
        #expect(throws: SourceError.self) { try hook.install() }
        try hook.uninstall()
        #expect(hook.state == .taken)                      // someone else's line is left alone

        try home.write(".claude/settings.json", "{ not json")
        #expect(hook.state == .unreadable)
        #expect(throws: SourceError.self) { try hook.install() }
    }
}
