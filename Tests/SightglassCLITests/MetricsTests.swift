import Foundation
@testable import SightglassCLI
import SightglassEngine
import Testing

@Suite struct MetricsTests {
    @Test func unavailableIsLeftOutAndLabelsAreEscaped() {
        var w = MetricsWriter()
        w.gauge("a", "help", .unavailable("x"))
        w.gauge("b", "help", .estimated(0.5))
        w.family("c", "help")
        w.sample("c", ["owner": "A \"quoted\"\\name", "kind": "app"], 2)
        #expect(!w.text.contains("\na ") && !w.text.hasPrefix("# HELP a"))
        #expect(w.text.contains("b{estimated=\"true\"} 0.5\n"))
        #expect(w.text.contains(#"c{kind="app",owner="A \"quoted\"\\name"} 2"#))
    }

    /// Two owners with one kind and name are still two series: a scrape never repeats a label set.
    @Test func ownersThatShareANameStayDistinct() {
        let first = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .process, key: "/usr/bin/python3"), name: "python3"))
        let second = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .process, key: "/opt/tools/bin/python3"), name: "python3"))
        let other = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: "com.example.editor"), name: "Editor"))
        let labels = PrometheusText.labels([first, second, other])
        #expect(Set(labels).count == 3)
        #expect(labels[0] == ["kind": "process", "owner": "python3", "key": "/usr/bin/python3"])
        #expect(labels[1]["key"] == "/opt/tools/bin/python3")
        #expect(labels[2] == ["kind": "app", "owner": "Editor"])
    }

    @Test func serveNeedsMetricsAndAPort() throws {
        #expect(throws: UsageError.self) { try MetricsCLI.parse(["--port", "9464"]) }
        #expect(throws: UsageError.self) { try MetricsCLI.parse(["--metrics"]) }
        #expect(throws: UsageError.self) { try MetricsCLI.parse(["--metrics", "--port", "80"]) }
        #expect(try MetricsCLI.parse(["--metrics", "--port", "9464"]) == .init(port: 9464))
    }

    /// A query string after the path is still the metrics; another path that starts like it is not.
    @Test func aQueryStringStillAsksForMetrics() {
        #expect(MetricsServer.asksForMetrics("GET /metrics HTTP/1.1"))
        #expect(MetricsServer.asksForMetrics("GET /metrics?x=1 HTTP/1.1"))
        #expect(MetricsServer.asksForMetrics("GET /metrics"))
        #expect(!MetricsServer.asksForMetrics("GET /metricsx HTTP/1.1"))
        #expect(!MetricsServer.asksForMetrics("GET /metrics/x HTTP/1.1"))
        #expect(!MetricsServer.asksForMetrics("POST /metrics HTTP/1.1"))
    }

    @Test func servesMetricsOnLoopbackOnly() async throws {
        let server = try MetricsServer(port: 0) { "sightglass_test 1\n" }
        let port = try await server.start()
        defer { server.stop() }
        let (data, response) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/metrics")!)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self) == "sightglass_test 1\n")
        let (_, query) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/metrics?x=1")!)
        #expect((query as? HTTPURLResponse)?.statusCode == 200)
        let (_, other) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/other")!)
        #expect((other as? HTTPURLResponse)?.statusCode == 404)
    }
}
