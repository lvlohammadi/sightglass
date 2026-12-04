import Foundation
import Synchronization
import SightglassEngine
import Testing
@testable import SightglassAI

@Suite("OpenCode")
struct OpenCodeTests {
    @Test("stats JSON: steps, input, output with reasoning, both cache kinds; an empty day is zeros, not missing")
    func parser() throws {
        let busy = try #require(OpenCodeStatsParser.totals(Fixture.data("opencode-stats.json")))
        #expect(busy.totals == TokenTotals(messages: 118, inputTokens: 214_500, outputTokens: 47_300, cacheReadTokens: 1_830_000, cacheWriteTokens: 96_000))
        #expect(busy.sessions == 4)
        let empty = try #require(OpenCodeStatsParser.totals(Fixture.data("opencode-stats-empty.json")))   // recorded on this Mac
        #expect(empty.totals.messages == 0 && empty.totals.inputTokens == 0)
        #expect(OpenCodeStatsParser.totals(Data("not json".utf8)) == nil)
    }

    @Test("Adapter: today and 7 days as OpenCode counts them (measured), no plan limit, once per interval, standalone")
    func adapter() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try FileManager.default.createDirectory(atPath: home.path + "/.local/share/opencode", withIntermediateDirectories: true)
        let runner = FakeRunner(try Fixture.data("opencode-stats.json"))
        let adapter = OpenCodeAdapter(home: home.path, runner: runner, locate: { "/x/opencode" }, interval: 300)
        #expect(adapter.isInstalled())
        let t0 = utc("2026-11-30T12:00:00Z")
        let u = try await adapter.read(now: t0, timeZone: zone("UTC"))
        #expect(u.source == .toolCLI && u.limits.isEmpty)
        #expect(u.limitsUnavailableReason?.contains("no plan limit") == true)
        #expect(u.estimates.map(\.window) == [.today, .last7Days])
        #expect(u.estimates[0].totals == .measured(TokenTotals(messages: 118, inputTokens: 214_500, outputTokens: 47_300,
                                                               cacheReadTokens: 1_830_000, cacheWriteTokens: 96_000)))
        #expect(runner.calls.withLock { $0[0] } == ["/x/opencode", "stats", "--standalone", "--days", "0", "--json"])
        _ = try await adapter.read(now: t0.addingTimeInterval(60), timeZone: zone("UTC"))
        #expect(runner.count == 2)                                   // cached within the interval
        let missing = OpenCodeAdapter(home: home.path, runner: runner, locate: { nil })
        #expect(try await !missing.read(now: t0, timeZone: zone("UTC")).installed)
    }

    @Test("A count OpenCode did not print is unknown: no totals, never 0")
    func missingFields() throws {
        let noCache = Data(#"{"sessions":2,"steps":9,"tokens":{"input":100,"output":20,"reasoning":5}}"#.utf8)
        #expect(OpenCodeStatsParser.totals(noCache) == nil)
        let noOutput = Data(#"{"sessions":2,"steps":9,"tokens":{"input":100,"reasoning":5,"cache":{"read":1,"write":2}}}"#.utf8)
        #expect(OpenCodeStatsParser.totals(noOutput) == nil)
        let noSteps = Data(#"{"sessions":2,"tokens":{"input":100,"output":20,"reasoning":5,"cache":{"read":1,"write":2}}}"#.utf8)
        #expect(OpenCodeStatsParser.totals(noSteps) == nil)
        #expect(OpenCodeStatsParser.totals(Data(#"{"sessions":2,"steps":9}"#.utf8)) == nil)
    }

    @Test("A run that ends with an error gives no figures and is asked again on the next read")
    func failedRun() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        // The output would parse; the status says it is not to be trusted.
        let runner = FakeRunner(try Fixture.data("opencode-stats.json"), status: 1)
        let adapter = OpenCodeAdapter(home: home.path, runner: runner, locate: { "/x/opencode" }, interval: 300)
        let t0 = utc("2026-11-30T12:00:00Z")
        let u = try await adapter.read(now: t0, timeZone: zone("UTC"))
        #expect(u.estimates.isEmpty)
        #expect(u.estimatesUnavailableReason?.contains("status 1") == true)
        #expect(runner.count == 2)
        _ = try await adapter.read(now: t0.addingTimeInterval(60), timeZone: zone("UTC"))
        #expect(runner.count == 4)                                   // not cached
    }
}

@Suite("Model server metrics")
struct ServerMetricsTests {
    @Test("llama.cpp: generation speed and context use as stated")
    func llamaCpp() throws {
        let m = try #require(ServerMetrics.parse(String(decoding: try Fixture.data("llamacpp-metrics.txt"), as: UTF8.self)))
        #expect(m.tokensPerSecond == 41.7)
        #expect(m.contextInUse == 0.3125)
    }

    @Test("vLLM: labelled series and a timestamp column; speed needs two reads of the counter")
    func vllm() throws {
        let m = try #require(ServerMetrics.parse(String(decoding: try Fixture.data("vllm-metrics.txt"), as: UTF8.self)))
        #expect(m.contextInUse == 0.42)
        #expect(m.generatedTokens == 12_000)
        #expect(m.tokensPerSecond == nil)
        let rates = CounterRates()
        let t0 = Date(timeIntervalSince1970: 1_796_000_000)
        #expect(rates.rate("e", value: 12_000, at: t0) == nil)
        #expect(rates.rate("e", value: 12_500, at: t0.addingTimeInterval(10)) == 50)
        #expect(rates.rate("e", value: 100, at: t0.addingTimeInterval(20)) == nil)      // server restarted
        #expect(ServerMetrics.parse("# nothing\nprocess_cpu_seconds_total 3\n") == nil)
    }

    @Test("Probe: a one-model OpenAI-compatible server with /metrics gets speed and context on its model")
    func probe() async throws {
        let http = FakeHTTP()
        http.set("127.0.0.1:8080/v1/models", body: Data(#"{"object":"list","data":[{"id":"qwen","object":"model","owned_by":"llamacpp"}]}"#.utf8))
        http.set("127.0.0.1:8080/metrics", body: try Fixture.data("llamacpp-metrics.txt"))
        let endpoint = try ModelServerEndpoint(kind: .openAICompatible, port: 8080)
        let result = try await ModelServerProbe(http: http).probe(endpoint, now: Date()).get()
        #expect(result.models.first?.tokensPerSecond == .measured(41.7))
        #expect(result.models.first?.contextInUse == .measured(0.3125))
        // Without a /metrics page the model is listed as before, figures unavailable.
        let plain = FakeHTTP()
        plain.set("127.0.0.1:8080/v1/models", body: Data(#"{"object":"list","data":[{"id":"qwen","object":"model"}]}"#.utf8))
        let bare = try await ModelServerProbe(http: plain).probe(endpoint, now: Date()).get()
        #expect(bare.models.first?.tokensPerSecond.value == nil)
    }
}

@Suite("Model server actions")
struct ModelServerActionTests {
    @Test("Unload asks Ollama's /api/generate; other servers are refused; an error status is reported")
    func unload() async throws {
        let http = FakeHTTP()
        http.set("127.0.0.1:11434/api/generate", body: Data("{}".utf8))
        let ollama = try ModelServerEndpoint(kind: .ollama, port: 11434)
        #expect(await ModelServerActions.unload(ollama, model: "llama3", http: http) == nil)
        #expect(http.log == ["127.0.0.1:11434/api/generate"])
        http.set("127.0.0.1:11434/api/generate", status: 404, body: Data())
        #expect(await ModelServerActions.unload(ollama, model: "gone", http: http) == "The server answered 404")
        let lm = try ModelServerEndpoint(kind: .lmStudio, port: 1234)
        #expect(await ModelServerActions.unload(lm, model: "x", http: http) == "This server has no unload request")
    }
}
