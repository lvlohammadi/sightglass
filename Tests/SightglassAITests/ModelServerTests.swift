import Foundation
import SightglassEngine
import Testing
@testable import SightglassAI

@Suite("Model server parsers")
struct ModelServerParserTests {
    let now = utc("2026-11-29T06:30:00Z")

    @Test("Ollama /api/ps: memory, GPU share, unload timer, kept loaded, missing and bad fields")
    func ollamaPs() throws {
        let tags = ModelServerParsers.ollamaTags(try Fixture.data("ollama-tags.json"))
        #expect(tags["llama3.2:3b"] == 2_019_393_189)
        #expect(tags["broken"] == nil)
        let models = try ModelServerParsers.ollamaRunning(Fixture.data("ollama-ps.json"), onDisk: tags, now: now)
        #expect(models.map(\.name) == ["llama3.2:3b", "nomic-embed-text:latest", "qwen3:8b"])
        let llama = models[0]
        #expect(llama.memoryHeldBytes == .measured(3_355_443_200))
        #expect(llama.gpuBytes == .measured(3_355_443_200))
        #expect(llama.sizeBytes == .measured(2_019_393_189))
        #expect(llama.quantization == "Q4_K_M")
        #expect(llama.parameterSize == "3.2B")
        #expect(llama.contextLength == 4096)
        // Expires 10:05:00.123456789 at +03:30 = 06:35:00.123Z: five minutes away.
        #expect(abs((llama.untilUnloadSeconds.value ?? 0) - 300.123456789) < 1e-3)
        let embed = models[1]
        #expect(embed.keptLoaded)
        #expect(embed.unloadsAt == nil)
        #expect(embed.untilUnloadSeconds.value == nil)
        #expect(embed.gpuBytes == .measured(0))
        let qwen = models[2]
        #expect(qwen.memoryHeldBytes.value == nil)              // size -1: unavailable, never 0
        #expect(qwen.sizeBytes.value == nil)
        #expect(qwen.untilUnloadSeconds.reason == "Unloading now")
        #expect(ModelServerParsers.ollamaVersion(try Fixture.data("ollama-version.json")) == "0.13.1")
    }

    @Test("Ollama: a page that is not its JSON is an error, not an empty list")
    func ollamaBad() throws {
        #expect(throws: SourceError.self) { try ModelServerParsers.ollamaRunning(Fixture.data("not-json.html"), now: now) }
        #expect(throws: SourceError.self) { try ModelServerParsers.ollamaRunning(Fixture.data("ollama-ps-wrongtype.json"), now: now) }
        #expect(throws: SourceError.self) { try ModelServerParsers.ollamaRunning(Data("{}".utf8), now: now) }
        #expect(try ModelServerParsers.ollamaRunning(Data(#"{"models":[]}"#.utf8), now: now).isEmpty)
    }

    @Test("LM Studio: loaded state, no sizes, odd states unavailable")
    func lmStudio() throws {
        let models = try ModelServerParsers.lmStudioModels(Fixture.data("lmstudio-models.json"))
        #expect(models.count == 3)
        #expect(models[0].loaded == .measured(true))
        #expect(models[0].contextLength == 8192)
        #expect(models[0].sizeBytes.value == nil)
        #expect(models[0].memoryHeldBytes.value == nil)
        #expect(models[1].loaded == .measured(false))
        #expect(models[1].type == "embeddings")
        #expect(models[2].loaded.value == nil)
        #expect(throws: SourceError.self) { try ModelServerParsers.lmStudioModels(Fixture.data("not-json.html")) }
    }

    @Test("OpenAI-compatible: MLX lists models without saying which are loaded; llama.cpp lists its loaded one")
    func openAI() throws {
        let mlx = try ModelServerParsers.openAIModels(Fixture.data("openai-models-mlx.json"))
        #expect(mlx.serverName == nil)
        #expect(mlx.models.count == 2)
        #expect(mlx.models.allSatisfy { $0.loaded.value == nil })
        let cpp = try ModelServerParsers.openAIModels(Fixture.data("openai-models-llamacpp.json"))
        #expect(cpp.serverName == "llama.cpp")
        #expect(cpp.models[0].loaded == .measured(true))
        #expect(cpp.models[0].sizeBytes == .measured(2_489_757_696))
        #expect(cpp.models[0].parameterSize == "3.9B")
        #expect(throws: SourceError.self) { try ModelServerParsers.openAIModels(Fixture.data("openai-models-nodata.json")) }
        #expect(throws: SourceError.self) { try ModelServerParsers.openAIModels(Fixture.data("not-json.html")) }
    }
}

@Suite("Model server discovery")
struct ModelServerMonitorTests {
    static let ollamaPath = "/Applications/Ollama.app/Contents/Resources/ollama"

    func monitor(processes: [ProcessCounters], ports: [ListeningPort], http: FakeHTTP, clock: TestClock,
                 config: ModelServerConfiguration = ModelServerConfiguration()) -> (ModelServerMonitor, FakeProcesses) {
        let p = FakeProcesses(processes)
        return (ModelServerMonitor(configuration: config, processes: p, ports: FakePorts(ports: ports), gpu: FakeGPU(), http: http,
                                   clock: clock, wallClock: clock), p)
    }

    @Test("Nothing installed: no servers, a reason, and default ports probed at most once a minute")
    func nothingInstalled() async {
        let http = FakeHTTP()
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let (m, _) = monitor(processes: [process(pid: 10, path: "/usr/bin/vim")], ports: [], http: http, clock: clock)
        let first = await m.poll()
        #expect(first.servers.isEmpty)
        #expect(first.noneFoundReason?.contains("11434") == true)
        #expect(first.systemGPU == .measured(0.42))
        #expect(Set(http.log) == ["127.0.0.1:11434/api/ps", "127.0.0.1:1234/api/v0/models", "127.0.0.1:8080/v1/models"])
        clock.advance(5)
        _ = await m.poll()
        #expect(http.log.count == 3)
        clock.advance(60)
        _ = await m.poll()
        #expect(http.log.count == 6)
    }

    @Test("Ollama found from its process and port, with the process's footprint, CPU and energy")
    func ollamaFromProcess() async throws {
        let http = FakeHTTP()
        http.set("127.0.0.1:11500/api/ps", body: try Fixture.data("ollama-ps.json"))
        http.set("127.0.0.1:11500/api/tags", body: try Fixture.data("ollama-tags.json"))
        http.set("127.0.0.1:11500/api/version", body: try Fixture.data("ollama-version.json"))
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let server = process(pid: 200, path: Self.ollamaPath, cpuNs: 1_000_000_000, footprint: 100 << 20, energyNj: 1_000_000_000)
        let runner = process(pid: 201, path: Self.ollamaPath, cpuNs: 0, footprint: 3 << 30, energyNj: 0, parent: 200)
        let ports = [ListeningPort(port: 11500, proto: "tcp", addresses: ["127.0.0.1"], pid: 200, processName: "ollama")]
        let (m, procs) = monitor(processes: [server, runner], ports: ports, http: http, clock: clock,
                                 config: ModelServerConfiguration(probeDefaultPorts: false))
        _ = await m.poll()
        var s2 = server, r2 = runner
        s2.cpuTimeNanoseconds += 500_000_000; s2.energyNanojoules += 2_000_000_000
        r2.cpuTimeNanoseconds += 1_500_000_000
        procs.set([s2, r2])
        clock.advance(2)
        let report = await m.poll()
        let ollama = try #require(report.servers.first)
        #expect(report.servers.count == 1)
        #expect(ollama.name == "Ollama")
        #expect(ollama.version == "0.13.1")
        #expect(ollama.reachable)
        #expect(ollama.models.count == 3)
        let cost = try #require(ollama.process)
        #expect(cost.pids == [200, 201])
        #expect(cost.footprintBytes == .measured((100 << 20) + (3 << 30)))
        #expect(cost.cpu == .measured(1.0))                 // 2 s of CPU over 2 s
        #expect(cost.energyWatts == .measured(1.0))         // 2 J over 2 s
    }

    @Test("A model-server process that does not answer is shown, marked unreachable, with its cost")
    func unreachableProcess() async throws {
        let http = FakeHTTP()
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let server = process(pid: 300, path: "/opt/homebrew/bin/llama-server", footprint: 50 << 20)
        let ports = [ListeningPort(port: 9999, proto: "tcp", addresses: ["127.0.0.1"], pid: 300, processName: "llama-server")]
        let (m, _) = monitor(processes: [server], ports: ports, http: http, clock: clock, config: ModelServerConfiguration(probeDefaultPorts: false))
        let report = await m.poll()
        let s = try #require(report.servers.first)
        #expect(!s.reachable)
        #expect(s.name == "llama.cpp")
        #expect(s.unreachableReason?.contains("9999") == true)
        #expect(s.process?.footprintBytes == .measured(50 << 20))
        #expect(s.process?.cpu.value == nil)                // one sample: no rate yet
    }

    @Test("A server whose listener the port source cannot see is one row: the answer on the default port, with the process's cost")
    func listenerNotSeen() async throws {
        let http = FakeHTTP()
        http.set("127.0.0.1:11434/api/ps", body: try Fixture.data("ollama-ps.json"))
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let server = process(pid: 200, path: Self.ollamaPath, footprint: 100 << 20)
        let (m, _) = monitor(processes: [server], ports: [], http: http, clock: clock)
        let report = await m.poll()
        #expect(report.servers.count == 1)
        let s = try #require(report.servers.first)
        #expect(s.reachable)
        #expect(s.endpoint.port == 11434)
        #expect(s.process?.pids == [200])
        #expect(s.process?.footprintBytes == .measured(100 << 20))
    }

    @Test("Two servers of one kind with no port seen have different ids")
    func noPortSeenIDs() async throws {
        let http = FakeHTTP()
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let cpp = process(pid: 300, path: "/opt/homebrew/bin/llama-server", footprint: 50 << 20)
        let mlx = process(pid: 310, path: "/opt/homebrew/bin/mlx_lm.server", footprint: 60 << 20)
        let (m, _) = monitor(processes: [cpp, mlx], ports: [], http: http, clock: clock, config: ModelServerConfiguration(probeDefaultPorts: false))
        let report = await m.poll()
        #expect(report.servers.count == 2)
        #expect(report.servers.allSatisfy { !$0.reachable && $0.endpoint.port == 0 })
        #expect(Set(report.servers.map(\.id)).count == 2)
        #expect(report.servers.allSatisfy { $0.unreachableReason?.contains("not listening") == true })
    }

    @Test("A server started from a coding agent is charged its own process tree, not the whole agent")
    func serverInsideAgent() async throws {
        let http = FakeHTTP()
        http.set("127.0.0.1:8080/v1/models", body: try Fixture.data("openai-models-mlx.json"))
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let agent = process(pid: 400, path: "/Users/u/.local/bin/claude", footprint: 400 << 20)
        let shell = process(pid: 401, path: "/bin/zsh", footprint: 5 << 20, parent: 400)
        let python = process(pid: 402, path: "/usr/bin/python3", footprint: 20 << 20, parent: 401)
        let worker = process(pid: 403, path: "/usr/bin/python3", footprint: 30 << 20, parent: 402)
        let ports = [ListeningPort(port: 8080, proto: "tcp", addresses: ["127.0.0.1"], pid: 402, processName: "python3")]
        let (m, _) = monitor(processes: [agent, shell, python, worker], ports: ports, http: http, clock: clock)
        let report = await m.poll()
        let s = try #require(report.servers.first)
        #expect(s.process?.pids == [402, 403])
        #expect(s.process?.footprintBytes == .measured(50 << 20))
        #expect(s.process?.basis.contains("started within Claude Code") == true)
    }

    @Test("A user endpoint that answers with a web page is not a model server")
    func userEndpointWrongShape() async throws {
        let http = FakeHTTP()
        http.set("127.0.0.1:8000/v1/models", body: try Fixture.data("not-json.html"))
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let endpoint = try ModelServerEndpoint(kind: .openAICompatible, port: 8000, userAdded: true)
        let (m, _) = monitor(processes: [], ports: [], http: http, clock: clock,
                             config: ModelServerConfiguration(userEndpoints: [endpoint], probeDefaultPorts: false))
        let report = await m.poll()
        #expect(report.servers.count == 1)
        #expect(report.servers[0].reachable == false)
        #expect(report.servers[0].unreachableReason?.contains("not a model listing") == true)
    }

    @Test("A default port that answers is asked on every poll after that")
    func defaultPortFound() async throws {
        let http = FakeHTTP()
        http.set("127.0.0.1:1234/api/v0/models", body: try Fixture.data("lmstudio-models.json"))
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let (m, _) = monitor(processes: [], ports: [], http: http, clock: clock)
        let first = await m.poll()
        #expect(first.servers.map(\.name) == ["LM Studio"])
        #expect(first.servers[0].process == nil)
        clock.advance(5)
        let second = await m.poll()
        #expect(second.servers.map(\.name) == ["LM Studio"])
        #expect(http.log.filter { $0.contains(":1234") }.count == 2)
        #expect(http.log.filter { $0.contains(":11434") }.count == 1)
    }

    @Test("Only localhost: other hosts are refused when the endpoint is made and by the client")
    func localhostOnly() async {
        #expect(throws: SourceError.self) { try ModelServerEndpoint(kind: .ollama, host: "192.168.1.10", port: 11434) }
        #expect(throws: SourceError.self) { try ModelServerEndpoint(kind: .ollama, host: "example.com", port: 11434) }
        #expect((try? ModelServerEndpoint(kind: .ollama, host: "::1", port: 11434))?.url("/api/ps")?.absoluteString == "http://[::1]:11434/api/ps")
        let client = RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts)
        #expect(client.allows(URL(string: "http://127.0.0.1:11434/api/ps")!))
        #expect(!client.allows(URL(string: "http://example.com/api/ps")!))
        #expect(!client.allows(URL(string: "file:///etc/passwd")!))
        await #expect(throws: HTTPClientError.self) { try await client.send(HTTPRequest(url: URL(string: "https://example.com/")!)) }
        #expect(!ModelServerEndpoint.defaults.contains { $0.port == 5000 })
    }
}

@Suite("Speed test")
struct SpeedTestTests {
    struct Power: SystemPowerReading {
        let watts: Double
        func systemWatts() -> Reading<Double> { .measured(watts) }
    }

    @Test("Server-timed speeds are measured; wall-time speeds are estimates")
    func timings() throws {
        let o = try SpeedTest.parseTiming(.ollama, Fixture.data("ollama-generate.json"), wallSeconds: 3)
        #expect(o.tokens == .measured(128))
        #expect(o.tokensPerSecond == .measured(64))
        #expect(abs((o.firstToken.value ?? 0) - 0.2) < 1e-9)
        let l = try SpeedTest.parseTiming(.lmStudio, Fixture.data("lmstudio-chat.json"), wallSeconds: 3)
        #expect(l.tokensPerSecond == .measured(42.5))
        #expect(l.tokens == .measured(100))
        let c = try SpeedTest.parseTiming(.openAICompatible, Fixture.data("llamacpp-chat.json"), wallSeconds: 3)
        #expect(c.tokensPerSecond == .measured(40))
        let p = try SpeedTest.parseTiming(.openAICompatible, Fixture.data("openai-chat-plain.json"), wallSeconds: 2)
        #expect(p.tokensPerSecond == .estimated(25))
        #expect(throws: SourceError.self) { try SpeedTest.parseTiming(.ollama, Fixture.data("not-json.html"), wallSeconds: 1) }
        #expect(throws: SourceError.self) { try SpeedTest.parseTiming(.ollama, Data("{}".utf8), wallSeconds: 1) }
    }

    @Test("A run posts once and turns system power into tokens per watt-hour, marked as estimates")
    func run() async throws {
        let http = FakeHTTP()
        http.slow("127.0.0.1:11434/api/generate", delay: 0.3, body: try Fixture.data("ollama-generate.json"))
        var test = SpeedTest(http: http, power: Power(watts: 20))
        test.idleSampleSeconds = 0.1
        test.powerInterval = 0.05
        let result = try await test.run(try ModelServerEndpoint(kind: .ollama, port: 11434), model: "llama3.2:3b")
        #expect(http.log == ["127.0.0.1:11434/api/generate"])
        #expect(result.tokensPerSecond == .measured(64))
        #expect(result.meanSystemWatts == .measured(20))
        let perWh = try #require(result.tokensPerWattHour.value)
        #expect(result.tokensPerWattHour.isEstimated)
        #expect(abs(perWh - 128 / (20 * result.wallSeconds / 3600)) < 1e-6)
        #expect(result.tokensPerWattHourAboveIdle.value == nil)   // constant power: nothing above idle
    }

    @Test("A power source that reads 0 W gives no tokens per watt-hour, not 0")
    func zeroPower() async throws {
        let http = FakeHTTP()
        http.slow("127.0.0.1:11434/api/generate", delay: 0.2, body: try Fixture.data("ollama-generate.json"))
        var test = SpeedTest(http: http, power: Power(watts: 0))
        test.idleSampleSeconds = 0.1
        test.powerInterval = 0.05
        let result = try await test.run(try ModelServerEndpoint(kind: .ollama, port: 11434), model: "llama3.2:3b")
        #expect(result.tokensPerSecond == .measured(64))
        #expect(result.tokensPerWattHour.value == nil)
        #expect(result.tokensPerWattHour.reason != nil)
        #expect(result.tokensPerWattHourAboveIdle.value == nil)
    }
}
