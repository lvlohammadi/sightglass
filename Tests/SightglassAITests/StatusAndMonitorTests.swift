import Foundation
import SightglassEngine
import Testing
@testable import SightglassAI

@Suite("Provider status")
struct ProviderStatusTests {
    @Test("Summary: indicator, open incidents only, non-group components that are not operational")
    func parse() throws {
        let ok = try StatusPageParser.parse(Fixture.data("status-operational.json"))
        #expect(ok.indicator == .none)
        #expect(ok.incidents.isEmpty)
        #expect(ok.degradedComponents.isEmpty)
        #expect(ok.updatedAt == utc("2026-11-29T06:00:00Z"))
        let bad = try StatusPageParser.parse(Fixture.data("status-incident.json"))
        #expect(bad.indicator == .minor)
        #expect(bad.incidents.map(\.id) == ["inc1"])
        #expect(bad.incidents[0].url?.absoluteString == "https://stspg.io/abc")
        #expect(bad.degradedComponents == ["API": "degraded_performance"])
    }

    @Test("Bad payloads are errors with reasons")
    func badPayloads() throws {
        for name in ["status-unknown-indicator.json", "status-no-indicator.json", "not-json.html"] {
            #expect(throws: SourceError.self) { try StatusPageParser.parse(Fixture.data(name)) }
        }
    }

    func provider(_ server: MockHTTPServer, _ id: String, _ path: String) -> StatusProvider {
        StatusProvider(id: id, name: id.capitalized, summaryURL: server.url(path), pageURL: server.url("/"))
    }

    @Test("Against a local mock server: success, HTTP error, bad JSON and timeout, each per provider")
    func mockServer() async throws {
        let server = try MockHTTPServer()
        defer { server.stop() }
        server.route("/ok", body: try Fixture.data("status-incident.json"))
        server.route("/down", status: 503, body: Data("unavailable".utf8))
        server.route("/garbage", body: try Fixture.data("not-json.html"))
        server.route("/slow", body: try Fixture.data("status-operational.json"), delay: 2)
        let providers = [provider(server, "ok", "/ok"), provider(server, "down", "/down"), provider(server, "garbage", "/garbage"),
                         provider(server, "slow", "/slow")]
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let monitor = ProviderStatusMonitor(configuration: ProviderStatusConfiguration(enabled: providers, timeout: 0.5), clock: clock)
        let result = await monitor.poll()
        #expect(result.map(\.id) == ["ok", "down", "garbage", "slow"])
        #expect(result[0].indicator.current == .measured(.minor))
        #expect(result[0].needsAttention)
        #expect(result[0].incidents.count == 1)
        #expect(result[1].indicator.current.reason?.contains("503") == true, "\(String(describing: result[1].indicator.current.reason))")
        #expect(result[2].indicator.current.reason?.contains("summary") == true)
        #expect(result[3].indicator.current.reason?.contains("No answer") == true, "\(String(describing: result[3].indicator.current.reason))")
        #expect(!result[1].needsAttention)
    }

    @Test("After a good read, a failure is stale since then and old incidents are not shown as current")
    func staleAfterFailure() async throws {
        let server = try MockHTTPServer()
        defer { server.stop() }
        server.route("/s", body: try Fixture.data("status-incident.json"))
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let monitor = ProviderStatusMonitor(configuration: ProviderStatusConfiguration(enabled: [provider(server, "p", "/s")], timeout: 1), clock: clock)
        _ = await monitor.poll()
        server.route("/s", status: 500, body: Data())
        clock.advance(300)
        let r = try #require(await monitor.poll().first)
        #expect(r.indicator.current.value == nil)
        #expect(r.indicator.lastKnown == .measured(.minor))
        #expect(r.indicator.staleSince == utc("2026-11-29T06:30:00Z"))
        #expect(r.incidents.isEmpty)
    }

    @Test("Off by default: nothing is contacted, and a watched stream with nothing enabled never polls")
    func offByDefault() async throws {
        let server = try MockHTTPServer()
        defer { server.stop() }
        #expect(ProviderStatusConfiguration().enabled.isEmpty)
        let monitor = ProviderStatusMonitor()
        #expect(await monitor.poll().isEmpty)
        let stream = await monitor.statuses()
        #expect(await monitor.isPolling == false)
        _ = stream
        #expect(server.hits.isEmpty)
    }

    @Test("Polls only while enabled and watched; stops when the stream ends")
    func pollsWhileWatched() async throws {
        let server = try MockHTTPServer()
        defer { server.stop() }
        server.route("/s", body: try Fixture.data("status-operational.json"))
        let monitor = ProviderStatusMonitor(configuration: ProviderStatusConfiguration(enabled: [provider(server, "p", "/s")],
                                                                                      interval: .milliseconds(50), timeout: 1))
        #expect(await monitor.isPolling == false)
        let task = Task {
            var seen = 0
            for await _ in await monitor.statuses() {
                seen += 1
                if seen == 2 { break }
            }
            return seen
        }
        #expect(await task.value == 2)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await monitor.isPolling == false)
        let hits = server.hits.count
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.hits.count == hits)
        await monitor.setEnabled([])
        #expect(await monitor.poll().isEmpty)
    }

    @Test("Turning a provider off drops its status at once, without contacting anything")
    func disabledProviderIsDropped() async throws {
        let server = try MockHTTPServer()
        defer { server.stop() }
        server.route("/a", body: try Fixture.data("status-operational.json"))
        server.route("/b", body: try Fixture.data("status-incident.json"))
        let a = provider(server, "a", "/a")
        let monitor = ProviderStatusMonitor(configuration: ProviderStatusConfiguration(enabled: [a, provider(server, "b", "/b")], timeout: 1))
        #expect(await monitor.poll().map(\.id) == ["a", "b"])
        let hits = server.hits.count
        await monitor.setEnabled([a])
        #expect(server.hits.count == hits)
        var first: [ProviderStatus] = []
        for await statuses in await monitor.statuses() {
            first = statuses
            break
        }
        #expect(first.map(\.id) == ["a"])
        await monitor.setEnabled([])
    }

    @Test("The client may only reach the enabled pages' hosts")
    func hostLimit() {
        let client = RestrictedHTTPClient(allowedHosts: ["status.claude.com"])
        #expect(client.allows(URL(string: "https://status.claude.com/api/v2/summary.json")!))
        #expect(!client.allows(URL(string: "https://status.openai.com/api/v2/summary.json")!))
        #expect(StatusProvider.known.map(\.id) == ["anthropic", "openai", "cursor", "github"])
    }
}

@Suite("AI monitor")
struct AIMonitorTests {
    @Test("Nothing runs until watched, and the readers stop when the last stream ends")
    func lifecycle() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let http = FakeHTTP()
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let models = ModelServerMonitor(processes: FakeProcesses([]), ports: FakePorts(ports: []), gpu: FakeGPU(), http: http,
                                        clock: clock, wallClock: clock)
        let usage = CodingToolUsageReader(adapters: [ClaudeCodeAdapter(home: home.path, environment: [:]),
                                                     CodexAdapter(home: home.path, environment: [:]),
                                                     CursorAdapter(home: home.path, appPath: home.path + "/Cursor.app")], consent: { _ in true })
        let monitor = AIMonitor(configuration: AIConfiguration(modelsInterval: .milliseconds(50)), models: models, usage: usage, clock: clock)
        #expect(await monitor.isPolling == false)
        #expect(http.log.isEmpty)
        let task = Task { () -> AISnapshot? in
            for await s in await monitor.snapshots() { return s }
            return nil
        }
        let snapshot = try #require(await task.value)
        #expect(snapshot.usage.map(\.tool) == [.claudeCode, .codex, .cursor])
        #expect(snapshot.usage.allSatisfy { !$0.installed })
        #expect(snapshot.models?.servers.isEmpty == true)
        #expect(snapshot.providers.isEmpty)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await monitor.isPolling == false)
    }

    @Test("Coding-tool files are read on their own slower interval")
    func usageInterval() async throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let clock = TestClock(utc("2026-11-29T06:30:00Z"))
        let models = ModelServerMonitor(configuration: ModelServerConfiguration(probeDefaultPorts: false), processes: FakeProcesses([]),
                                        ports: FakePorts(ports: []), gpu: nil, http: FakeHTTP(), clock: clock, wallClock: clock)
        let monitor = AIMonitor(models: models, usage: CodingToolUsageReader(adapters: CodingToolUsageReader.defaultAdapters(home: home.path), consent: { _ in true }),
                                clock: clock)
        let a = await monitor.poll()
        clock.advance(10)
        let b = await monitor.poll()
        #expect(b.usage.first?.readAt == a.usage.first?.readAt)
        clock.advance(60)
        let c = await monitor.poll()
        #expect(c.usage.first?.readAt == clock.now())
        #expect(b.models?.systemGPU.value == nil)
    }
}
