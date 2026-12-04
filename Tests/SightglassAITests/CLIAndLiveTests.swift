import Foundation
import SightglassEngine
import Testing
@testable import SightglassAI

@Suite("ai command")
struct AICLITests {
    @Test("Options: subcommands, endpoints on localhost only, providers by id")
    func options() throws {
        let o = try AICLI.Options.parse(["models", "--endpoint", "ollama@11500", "--endpoint", "openai-compatible@localhost:8000", "--json"])
        #expect(o.sub == "models")
        #expect(o.json)
        #expect(o.endpoints.map(\.id) == ["ollama@127.0.0.1:11500", "openai-compatible@localhost:8000"])
        #expect(o.endpoints.allSatisfy { $0.userAdded })
        #expect(throws: AICLI.Options.Problem.self) { try AICLI.Options.parse(["--endpoint", "ollama@10.0.0.2:11434"]) }
        #expect(throws: AICLI.Options.Problem.self) { try AICLI.Options.parse(["--endpoint", "bogus@1"]) }
        #expect(throws: AICLI.Options.Problem.self) { try AICLI.Options.parse(["usage", "--speed-test", "m"]) }
        #expect(throws: AICLI.Options.Problem.self) { try AICLI.Options.parse(["status", "--provider", "nope"]) }
        #expect(throws: AICLI.Options.Problem.self) { try AICLI.Options.parse(["wat"]) }
        // Provider status is an off-by-default connection: naming a provider is not enough.
        #expect(throws: AICLI.Options.Problem.self) { try AICLI.Options.parse(["status", "--provider", "anthropic"]) }
        let status = try AICLI.Options.parse(["status", "--provider", "anthropic", "--online"])
        #expect(status.providers.map(\.id) == ["anthropic"] && status.online)
        #expect(AICLI.help.contains("[models|usage|status|statusline]"))
        let bare = try AICLI.Options.parse([])
        #expect(bare.providers.isEmpty)
    }

    @Test("An option the subcommand would not read is a usage error, not passed over", arguments: [
        ["usage", "--endpoint", "ollama@11500"], ["status", "--endpoint", "ollama@11500"],
        ["usage", "--interval", "2"], ["status", "--interval", "2"],
        ["models", "--now", "2026-11-29T12:00:00Z"], ["status", "--now", "2026-11-29T12:00:00Z"], ["--now", "2026-11-29T12:00:00Z"],
        ["models", "--time-zone", "UTC"], ["--codex-cli"],
        ["models", "--provider", "anthropic", "--online"], ["usage", "--provider", "anthropic", "--online"],
        ["usage", "--online"],
    ])
    func misplacedOptions(argv: [String]) {
        #expect(throws: AICLI.Options.Problem.self) { try AICLI.Options.parse(argv) }
    }

    @Test("Each option is taken where it is read")
    func placedOptions() throws {
        #expect(try AICLI.Options.parse(["--endpoint", "ollama@11500", "--interval", "2"]).interval == 2)
        #expect(try AICLI.Options.parse(["models", "--interval", "0.5", "--speed-test", "m"]).speedTestModel == "m")
        let usage = try AICLI.Options.parse(["usage", "--now", "2026-11-29T12:00:00Z", "--time-zone", "UTC", "--codex-cli", "--json"])
        #expect(usage.now == utc("2026-11-29T12:00:00Z") && usage.codexCLI && usage.json)
        #expect(try AICLI.Options.parse(["--provider", "anthropic", "--online"]).providers.map(\.id) == ["anthropic"])
        #expect(try AICLI.Options.parse(["status", "--online"]).online)
        do {
            _ = try AICLI.Options.parse(["usage", "--endpoint", "ollama@11500"])
            Issue.record("--endpoint was taken by ai usage")
        } catch let problem as AICLI.Options.Problem {
            #expect(problem.message == "--endpoint goes with ai and ai models")
        }
    }

    @Test("Text: not installed shows the reason; stale shows the time and the last value; estimates carry ≈")
    func text() throws {
        let now = utc("2026-11-29T12:00:00Z")
        let missing = ToolUsage.notInstalled(.cursor, looked: ["/Applications/Cursor.app"], at: now)
        let written = now.addingTimeInterval(-7200)
        let stale = LimitWindow(id: "five-hour", label: "5-hour", lengthSeconds: 18000,
                                used: .judge(.measured(0.25), asOf: written, now: now, maxAge: 900),
                                resetsAt: now.addingTimeInterval(600), countdownSeconds: .measured(600))
        var codex = ToolUsage.notInstalled(.codex, looked: [], at: now)
        codex.installed = true; codex.source = .localLimitFile; codex.limits = [stale]; codex.limitsUnavailableReason = nil
        codex.estimates = [UsageEstimate(window: .today, start: now, end: now, totals: .estimated(TokenTotals(messages: 2, inputTokens: 1,
                                         outputTokens: 2, cacheReadTokens: 3, cacheWriteTokens: 4)), byModel: [:], newestEntry: nil)]
        let out = AICLI.renderUsage([missing, codex], now: now)
        #expect(out.contains("Cursor is not installed"))
        #expect(out.contains("stale since"))
        #expect(out.contains("(last 25%)"))
        #expect(out.contains("resets in 10 m"))
        #expect(out.contains("written 2 h 0 m ago"))
        #expect(out.contains("≈2 msgs  in 1  out 2  cache write 4  cache read 3"))
        #expect(!out.contains("10 tokens"))           // never one summed "tokens used"
        #expect(!out.contains("25% used"))
    }

    @Test("Models text with nothing found says what was looked for")
    func modelsText() {
        let r = ModelServersReport(servers: [], systemGPU: .unavailable("x"), systemGPUNote: "", noneFoundReason: "No model server is running", takenAt: Date())
        let out = AICLI.renderModels(r)
        #expect(out.contains("No model server is running"))
        #expect(out.contains("system GPU —"))
    }
}

/// Read-only checks against this Mac's real files. `SIGHTGLASS_LIVE=1 swift test -c release --filter LiveAI`.
@Suite("LiveAI", .tags(.live), .enabled(if: liveEnabled))
struct LiveAITests {
    @Test("Cost of a usage read: the first, and one with nothing changed")
    func usageCost() async throws {
        let reader = CodingToolUsageReader(consent: { _ in true })
        let clock = ContinuousClock()
        let t0 = clock.now
        let first = await reader.read(now: Date())
        let t1 = clock.now
        let second = await reader.read(now: Date())
        let t2 = clock.now
        var r = rusage()
        getrusage(RUSAGE_SELF, &r)
        print("LIVE usage first read: \((t1 - t0).formatted(.units(allowed: [.milliseconds]))), second: \((t2 - t1).formatted(.units(allowed: [.microseconds, .milliseconds])))")
        for u in second {
            print("LIVE \(u.tool.rawValue) installed=\(u.installed) source=\(u.source.rawValue) limits=\(u.limits.count) estimates=\(u.estimates.count)")
        }
        #expect(first.count == 3)
    }

    @Test("Cost per adapter, steady state (second and later reads)")
    func perAdapterCost() async throws {
        let clock = ContinuousClock()
        for adapter in CodingToolUsageReader.defaultAdapters() {
            _ = try await adapter.read(now: Date(), timeZone: .current)
            var samples: [Duration] = []
            for _ in 0..<5 {
                let t0 = clock.now
                _ = try await adapter.read(now: Date(), timeZone: .current)
                samples.append(clock.now - t0)
            }
            let sorted = samples.sorted()
            print("LIVE \(adapter.tool.rawValue) steady read: median \(sorted[2].formatted(.units(allowed: [.microseconds, .milliseconds]))), max \(sorted[4].formatted(.units(allowed: [.microseconds, .milliseconds])))")
        }
        let t0 = clock.now
        let files = LineFiles.find(under: NSHomeDirectory() + "/.claude/projects", maxDepth: 4, modifiedSince: Date().addingTimeInterval(-7 * 86_400))
        print("LIVE find claude transcripts: \((clock.now - t0).formatted(.units(allowed: [.microseconds, .milliseconds]))) for \(files.count) recent files")
    }

    @Test("Cost of a model-server poll with nothing installed")
    func modelCost() async {
        let monitor = ModelServerMonitor()
        let clock = ContinuousClock()
        _ = await monitor.poll()                          // includes the default-port probe
        let t0 = clock.now
        let report = await monitor.poll()                 // the steady state: sweep, no probe
        let t1 = clock.now
        print("LIVE model poll (steady): \((t1 - t0).formatted(.units(allowed: [.microseconds, .milliseconds]))) servers=\(report.servers.count)")
    }
}

@Suite struct UsageAdapterListTests {
    @Test func theCommandReadsEveryToolTheAppReads() {
        let app = CodingToolUsageReader.defaultAdapters().map(\.tool)
        #expect(AICLI.usageAdapters(codexCLI: false).map(\.tool) == app)
        #expect(Set(app) == Set(CodingTool.allCases))
        #expect(app.contains(.openCode))
    }
}
