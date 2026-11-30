import Foundation
import Synchronization
import Testing
import SightglassAI
import SightglassEngine
import SightglassInsights
@testable import SightglassUI

/// Replies recorded from qwen3:0.6b on Ollama 0.40.17 (2026-11-30), so CI needs no server.
enum PhrasingFixtures {
    static let leak = "Safari grew steadily from 1.5 GB to 2.3 GB over 1 h 58 m (≈ 390 MB/h), which suggests a leak."
    static let leakWorded = "Safari grew steadily from 1.5 GB to 2.3 GB over 1 hour and 58 minutes (≈ 390 MB/h), which suggests a leak."
    static let pressure = "Memory pressure reached warning at 03:35, for 11 m within 03:35–03:50. No launch or owner growth of 512 MB or more in the 10 m before."
    /// A reply to a looser prompt: every number kept, "warning" lost.
    static let pressureLostWarning = "What happened at 03:35–03:50, for 11 m, was memory pressure reached. No launch or owner growth of 512 MB or more in the 10 m before."

    static func ollamaReply(_ content: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["model": "qwen3:0.6b", "message": ["role": "assistant", "content": content], "done": true])) ?? Data()
    }
}

/// An HTTP client that answers from fixtures and records what was asked.
final class FixtureHTTP: HTTPClient, @unchecked Sendable {
    let requests = Mutex<[HTTPRequest]>([])
    let answer: @Sendable (HTTPRequest) throws -> HTTPResponse
    init(_ answer: @escaping @Sendable (HTTPRequest) throws -> HTTPResponse) { self.answer = answer }
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.withLock { $0.append(request) }
        return try answer(request)
    }
    var count: Int { requests.withLock { $0.count } }
}

struct PhrasingCheckTests {
    @Test func acceptsAWordingThatKeepsEveryNumberAndName() {
        #expect(PhrasingCheck.problem(original: PhrasingFixtures.leak, generated: PhrasingFixtures.leakWorded, names: ["Safari"]) == nil)
    }

    @Test func refusesDroppedAddedOrChangedNumbers() {
        let o = PhrasingFixtures.leak
        #expect(PhrasingCheck.problem(original: o, generated: o.replacingOccurrences(of: "1.5 GB", with: "1 GB")) != nil)
        #expect(PhrasingCheck.problem(original: o, generated: o.replacingOccurrences(of: "1.5 GB", with: "15 GB")) != nil, "1.5 and 15 are different numbers")
        #expect(PhrasingCheck.problem(original: o, generated: o + " About 4 GB is used.") != nil)
        #expect(PhrasingCheck.problem(original: o, generated: o.replacingOccurrences(of: " (≈ 390 MB/h)", with: "")) != nil)
    }

    @Test func refusesLostMeaningWordsAndNames() {
        let problem = PhrasingCheck.problem(original: PhrasingFixtures.pressure, generated: PhrasingFixtures.pressureLostWarning)
        #expect(problem?.contains("warning") == true, "the recorded reply dropped the level")
        #expect(PhrasingCheck.problem(original: PhrasingFixtures.leak, generated: PhrasingFixtures.leakWorded.replacingOccurrences(of: "Safari", with: "The browser"),
                                      names: ["Safari"]) != nil)
        #expect(PhrasingCheck.problem(original: PhrasingFixtures.leak, generated: PhrasingFixtures.leakWorded + " Chrome may help.") != nil)
        #expect(PhrasingCheck.problem(original: "No launch in the 10 m before.", generated: "A launch in the 10 m before.") != nil)
    }

    @Test func refusesEchoesEmptyAndMultiLineReplies() {
        #expect(PhrasingCheck.problem(original: PhrasingFixtures.leak, generated: "  " + PhrasingFixtures.leak + " ") == "The model kept the sentence as it was")
        #expect(PhrasingCheck.problem(original: PhrasingFixtures.leak, generated: "") != nil)
        #expect(PhrasingCheck.problem(original: PhrasingFixtures.leak, generated: PhrasingFixtures.leakWorded + "\nHope this helps!") != nil)
    }

    @Test func numbersKeepTheirDecimalsAndTimes() {
        #expect(PhrasingCheck.numbers(in: "from 1.5 GB at 07:16–07:34, 1,024 files.") == ["1.5", "07:16", "07:34", "1,024"])
    }
}

struct FindingPhraserTests {
    let ollama = try! ModelServerEndpoint(kind: .ollama, port: 11434)

    @Test func asksOllamaOnLoopbackWithoutThinking() async throws {
        let http = FixtureHTTP { _ in HTTPResponse(status: 200, body: PhrasingFixtures.ollamaReply(PhrasingFixtures.leakWorded)) }
        let result = await FindingPhraser(endpoint: ollama, model: "qwen3:0.6b", http: http).phrase(PhrasingFixtures.leak, names: ["Safari"])
        #expect(result == .generated(PhrasingFixtures.leakWorded, model: "qwen3:0.6b"))
        let request = try #require(http.requests.withLock { $0.first })
        #expect(request.url.absoluteString == "http://127.0.0.1:11434/api/chat")
        #expect(request.timeout <= 10)
        let body = try #require(try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any])
        #expect(body["think"] as? Bool == false)
        #expect(body["stream"] as? Bool == false)
    }

    @Test func stripsAReasoningBlockAndQuotes() {
        let data = PhrasingFixtures.ollamaReply("<think>\nok\n</think>\n\n\"\(PhrasingFixtures.leakWorded)\"")
        #expect(FindingPhraser.reply(.ollama, data) == PhrasingFixtures.leakWorded)
        let openAI = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": PhrasingFixtures.leakWorded]]]])
        #expect(FindingPhraser.reply(.openAICompatible, openAI) == PhrasingFixtures.leakWorded)
    }

    @Test func neverContactsAnotherMachine() async throws {
        // A decoded endpoint skips the initialiser's loopback check; the phraser checks again.
        let json = #"{"kind":"ollama","host":"example.com","port":11434,"userAdded":true}"#
        let remote = try JSONDecoder().decode(ModelServerEndpoint.self, from: Data(json.utf8))
        let http = FixtureHTTP { _ in HTTPResponse(status: 200, body: PhrasingFixtures.ollamaReply(PhrasingFixtures.leakWorded)) }
        let result = await FindingPhraser(endpoint: remote, model: "m", http: http).phrase(PhrasingFixtures.leak)
        #expect(result.generatedText == nil)
        #expect(http.count == 0, "nothing was sent")
        #expect(throws: (any Error).self) { try ModelServerEndpoint(kind: .ollama, host: "192.168.1.20", port: 11434) }
        // The default client refuses any other host before connecting.
        let client = RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts)
        #expect(!client.allows(URL(string: "http://example.com:11434/api/chat")!))
        #expect(client.allows(URL(string: "http://127.0.0.1:11434/api/chat")!))
    }

    @Test func failuresLeaveTheRuleSentence() async {
        let timeout = FixtureHTTP { _ in throw HTTPClientError("No answer within 8 s") }
        if case .ruleBased(let reason) = await FindingPhraser(endpoint: ollama, model: "m", http: timeout).phrase(PhrasingFixtures.leak) {
            #expect(FindingPhrasing.isTransport(reason))
        } else { Issue.record("a timeout must leave the rule sentence") }
        let error = FixtureHTTP { _ in HTTPResponse(status: 500, body: Data()) }
        #expect(await FindingPhraser(endpoint: ollama, model: "m", http: error).phrase(PhrasingFixtures.leak).generatedText == nil)
        let echo = FixtureHTTP { _ in HTTPResponse(status: 200, body: PhrasingFixtures.ollamaReply(PhrasingFixtures.leak)) }
        #expect(await FindingPhraser(endpoint: ollama, model: "m", http: echo).phrase(PhrasingFixtures.leak).generatedText == nil)
    }

    @Test func picksThePreferredOrSmallestChatModel() {
        let models: [(name: String, size: Double?)] = [("llama3.2:3b", 2e9), ("nomic-embed-text", 2.7e8), ("qwen3:0.6b", 5.2e8)]
        #expect(PhrasingModelFinder.choose(models, preferred: nil) == "qwen3:0.6b")
        #expect(PhrasingModelFinder.choose(models, preferred: "llama3.2:3b") == "llama3.2:3b")
        #expect(PhrasingModelFinder.choose(models, preferred: "absent") == "qwen3:0.6b")
        let tags = try! JSONSerialization.data(withJSONObject: ["models": [["name": "qwen3:0.6b", "size": 522_653_767]]])
        #expect(PhrasingModelFinder.models(.ollama, tags).map(\.name) == ["qwen3:0.6b"])
    }
}

@MainActor
struct FindingPhrasingCacheTests {
    func finding(_ id: String, _ summary: String) -> Finding {
        let range = TimeRange(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60))
        var f = Finding(rule: .leakSuspect, severity: .warning, entity: .machine, summary: summary, facts: [],
                        episode: range, evidence: Evidence(range: range), ongoing: true)
        f.id = id
        return f
    }

    func make(enabled: Bool, http: FixtureHTTP) -> FindingPhrasing {
        let suite = "sightglass.test.phrasing.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(enabled, forKey: FindingPhrasing.enabledKey)
        let endpoint = try! ModelServerEndpoint(kind: .ollama, port: 11434)
        return FindingPhrasing(defaults: defaults, find: { _ in (endpoint, "qwen3:0.6b") },
                               makePhraser: { FindingPhraser(endpoint: $0, model: $1, http: http) })
    }

    @Test func offByDefaultAndSilentWhileOff() async {
        #expect(UserDefaults(suiteName: "sightglass.test.phrasing.empty")!.object(forKey: FindingPhrasing.enabledKey) == nil)
        #expect(!OutboundConnections.Connection.findingPhrasing.defaultOn)
        #expect(OutboundConnections.key(.findingPhrasing) == FindingPhrasing.enabledKey)
        let http = FixtureHTTP { _ in HTTPResponse(status: 200, body: PhrasingFixtures.ollamaReply(PhrasingFixtures.leakWorded)) }
        let phrasing = make(enabled: false, http: http)
        phrasing.update([finding("a", PhrasingFixtures.leak)])
        await phrasing.settle()
        #expect(http.count == 0)
        #expect(phrasing.generated(for: finding("a", PhrasingFixtures.leak)) == nil)
    }

    @Test func wordsEachSentenceOnce() async {
        let http = FixtureHTTP { _ in HTTPResponse(status: 200, body: PhrasingFixtures.ollamaReply(PhrasingFixtures.leakWorded)) }
        let phrasing = make(enabled: true, http: http)
        let f = finding("a", PhrasingFixtures.leak)
        phrasing.update([f]); await phrasing.settle()
        #expect(phrasing.generated(for: f)?.text == PhrasingFixtures.leakWorded)
        for _ in 0..<5 { phrasing.update([f]); await phrasing.settle() }
        #expect(http.count == 1, "the same sentence is not asked again")
        // A new sentence for the same finding: the old wording is never shown for it.
        let changed = finding("a", PhrasingFixtures.leak.replacingOccurrences(of: "2.3 GB", with: "2.4 GB"))
        #expect(phrasing.generated(for: changed) == nil)
        phrasing.update([changed]); await phrasing.settle()
        #expect(http.count == 2)
    }

    @Test func aServerThatIsGoneIsNotCached() async {
        let http = FixtureHTTP { _ in throw HTTPClientError("Nothing is listening") }
        let phrasing = make(enabled: true, http: http)
        let f = finding("a", PhrasingFixtures.leak)
        phrasing.update([f]); await phrasing.settle()
        #expect(phrasing.entries["a"] == nil)
        #expect(phrasing.generated(for: f) == nil)
    }
}
