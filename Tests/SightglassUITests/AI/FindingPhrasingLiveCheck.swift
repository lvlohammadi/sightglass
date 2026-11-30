import Foundation
import Testing
import SightglassAI
import SightglassInsights
@testable import SightglassUI

/// Finding sentences from the demo fixtures: every distinct sentence the insights engine writes
/// over the demo week, evaluated at moments three hours apart, and over the preview hour.
@MainActor
enum PhrasingCorpus {
    static func sentences(minimum: Int = 20) async -> [(sentence: String, names: [String])] {
        let end = Date(timeIntervalSince1970: 1_796_000_000)
        var out: [(String, [String])] = []
        var seen = Set<String>()
        func add(_ report: InsightsReport?) {
            for f in report?.findings ?? [] where seen.insert(f.summary).inserted { out.append((f.summary, FindingPhrasing.names(f))) }
        }
        add(try? await InsightsEngine(history: PreviewHistory.hour(ending: end)).evaluate(.allFindings, at: end))
        let week = DemoHistory.week(ending: end)
        let engine = InsightsEngine(history: week)
        for k in 0..<56 {
            add(try? await engine.evaluate(.allFindings, at: end.addingTimeInterval(-Double(k) * 3 * 3_600)))
            if out.count >= minimum * 2 { break }
        }
        return out
    }
}

/// Words the fixture findings with a real model server on this Mac. Runs only with
/// SIGHTGLASS_PHRASING_LIVE=1 (and optionally SIGHTGLASS_PHRASING_MODEL); CI has no server.
/// Writes one JSON line per sentence to SIGHTGLASS_PHRASING_REPORT when set.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SIGHTGLASS_PHRASING_LIVE"] == "1"))
@MainActor
struct FindingPhrasingLiveCheck {
    @Test func wordsFixtureFindings() async throws {
        let env = ProcessInfo.processInfo.environment
        let found = await PhrasingModelFinder.find(preferred: env["SIGHTGLASS_PHRASING_MODEL"])
        let target = try #require(found, "no model server on this Mac")
        let corpus = await PhrasingCorpus.sentences()
        #expect(corpus.count >= 20, "need at least twenty fixture sentences, got \(corpus.count)")
        let phraser = FindingPhraser(endpoint: target.endpoint, model: target.model, timeout: 30)
        _ = await phraser.phrase("Warm up.")   // loads the model; not counted
        var lines: [String] = []
        var passed = 0
        for item in corpus {
            let clock = ContinuousClock(), start = clock.now
            let result = await phraser.phrase(item.sentence, names: item.names)
            let ms = Int(((clock.now - start) / .milliseconds(1)).rounded())
            let row: [String: Any]
            switch result {
            case .generated(let text, _):
                passed += 1
                row = ["ok": true, "ms": ms, "original": item.sentence, "generated": text]
            case .ruleBased(let reason):
                row = ["ok": false, "ms": ms, "original": item.sentence, "reason": reason]
            }
            if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) { lines.append(String(decoding: data, as: UTF8.self)) }
        }
        if let path = env["SIGHTGLASS_PHRASING_REPORT"] {
            try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        print("phrasing: \(passed)/\(corpus.count) passed with \(target.model)")
    }

    /// The AI module's Test speed and Unload against the running server, checked with the
    /// server's own `/api/ps`.
    @Test func speedTestAndUnload() async throws {
        let env = ProcessInfo.processInfo.environment
        let target = try #require(await PhrasingModelFinder.find(preferred: env["SIGHTGLASS_PHRASING_MODEL"]))
        let http = RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts)
        let result = try await SpeedTest(http: http).run(target.endpoint, model: target.model)
        let speed = try #require(result.tokensPerSecond.value)
        #expect(speed > 0)
        print("speed: \(target.model) \(Int(speed.rounded())) tok/s, \(result.generatedTokens.value ?? 0) tokens, wall \(String(format: "%.2f", result.wallSeconds)) s")
        func loaded() async throws -> [String] {
            let response = try await http.send(HTTPRequest(url: try #require(target.endpoint.url("/api/ps"))))
            let object = try JSONSerialization.jsonObject(with: response.body) as? [String: Any]
            return (object?["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        }
        #expect(try await loaded().contains(target.model), "loaded after the speed test")
        #expect(await ModelServerActions.unload(target.endpoint, model: target.model, http: http) == nil)
        #expect(try await !loaded().contains(target.model), "gone from /api/ps after Unload")
    }
}
