import Foundation
import Synchronization
import Testing
@testable import SightglassUI

/// Answers requests from a table, per host, without the network.
final class MockReleases: URLProtocol {
    struct Answer: Sendable { var status: Int; var body: Data }
    static let answers = Mutex<[String: Answer]>([:])
    static let requests = Mutex<[String: [URLRequest]]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let host = request.url?.host ?? ""
        let req = request
        Self.requests.withLock { $0[host, default: []].append(req) }
        guard let answer = Self.answers.withLock({ $0[host] }),
              let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func release(_ tag: String, prerelease: Bool = false, draft: Bool = false, url: String? = nil) -> String {
    #"{"tag_name":"\#(tag)","name":"Sightglass \#(tag)","body":"- **New:** something","html_url":"\#(url ?? "https://github.com/lvlohammadi/sightglass/releases/tag/\(tag)")","draft":\#(draft),"prerelease":\#(prerelease),"published_at":"2026-12-01T10:00:00Z"}"#
}

@MainActor
private final class Harness {
    let host = "mock-\(UUID().uuidString.lowercased()).test"
    var enabled = true
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    let defaults = UserDefaults(suiteName: "sightglass.test.updates.\(UUID().uuidString)")!
    lazy var checker: UpdateChecker = make(current: "0.1.0")

    func make(current: String) -> UpdateChecker {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockReleases.self]
        return UpdateChecker(session: URLSession(configuration: configuration),
                             url: URL(string: "https://\(host)/repos/lvlohammadi/sightglass/releases?per_page=10")!,
                             current: current, defaults: defaults,
                             isEnabled: { [unowned self] in self.enabled }, now: { [unowned self] in self.clock })
    }

    func answer(_ status: Int, _ body: String) {
        let host = host
        MockReleases.answers.withLock { $0[host] = .init(status: status, body: Data(body.utf8)) }
    }

    var requestCount: Int { let host = host; return MockReleases.requests.withLock { $0[host]?.count ?? 0 } }
    var lastRequest: URLRequest? { let host = host; return MockReleases.requests.withLock { $0[host]?.last } }
}

@MainActor @Suite struct UpdateCheckerTests {
    @Test func aNewerReleaseIsOfferedWithItsNotesAndPage() async {
        let h = Harness()
        h.answer(200, "[\(release("v0.2.0")),\(release("v0.1.0"))]")
        await h.checker.check()
        guard case .available(let found) = h.checker.state else { Issue.record("\(h.checker.state)"); return }
        #expect(found.tagName == "v0.2.0")
        #expect(found.body == "- **New:** something")
        #expect(found.htmlURL.absoluteString == "https://github.com/lvlohammadi/sightglass/releases/tag/v0.2.0")
        #expect(h.lastRequest?.value(forHTTPHeaderField: "User-Agent") == "Sightglass")
        #expect(h.lastRequest?.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
    }

    @Test func theSameVersionIsUpToDate() async {
        let h = Harness()
        h.answer(200, "[\(release("v0.1.0"))]")
        await h.checker.check()
        #expect(h.checker.state == .upToDate)
        #expect(h.checker.lastCheck == h.clock)
    }

    @Test func aStableInstallIsNotOfferedPrereleasesOrDrafts() async {
        let h = Harness()
        h.answer(200, "[\(release("v0.3.0-beta.1", prerelease: true)),\(release("v0.4.0", draft: true))]")
        await h.checker.check()
        #expect(h.checker.state == .upToDate)
    }

    @Test func aPrereleaseInstallIsOfferedTheNextPrerelease() async {
        let h = Harness()
        let checker = h.make(current: "0.1.0-beta.1")
        h.answer(200, "[\(release("v0.1.0-beta.2", prerelease: true)),\(release("v0.1.0-beta.1", prerelease: true))]")
        await checker.check()
        guard case .available(let found) = checker.state else { Issue.record("\(checker.state)"); return }
        #expect(found.tagName == "v0.1.0-beta.2")
    }

    /// A beta.2 install sees 1.0.0 as newer, with the beta pre-releases still listed beside it.
    @Test func aBetaInstallIsOffered1_0_0() async {
        let h = Harness()
        let checker = h.make(current: "0.1.0-beta.2")
        h.answer(200, "[\(release("v1.0.0")),\(release("v0.1.0-beta.2", prerelease: true)),\(release("v0.1.0-beta.1", prerelease: true))]")
        await checker.check()
        guard case .available(let found) = checker.state else { Issue.record("\(checker.state)"); return }
        #expect(found.tagName == "v1.0.0")
        let oneOh = h.make(current: "1.0.0")
        await oneOh.check()
        #expect(oneOh.state == .upToDate)
    }

    @Test func aReleasePageOffGitHubIsIgnored() async {
        let h = Harness()
        h.answer(200, "[\(release("v9.0.0", url: "https://example.com/evil"))]")
        await h.checker.check()
        #expect(h.checker.state == .upToDate)
    }

    @Test func noPublicReleasesAndBadAnswersSaySoAndKeepTheLastCheck() async {
        let h = Harness()
        h.answer(404, #"{"message":"Not Found"}"#)
        await h.checker.check()
        #expect(h.checker.state == .failed("No public releases yet"))
        #expect(h.checker.lastCheck == nil)
        h.answer(200, "not json")
        await h.checker.check()
        #expect(h.checker.state == .failed("GitHub's answer could not be read"))
        h.answer(503, "")
        await h.checker.check()
        #expect(h.checker.state == .failed("GitHub answered HTTP 503"))
    }

    @Test func offMeansNoRequestAtAll() async {
        let h = Harness()
        h.enabled = false
        h.answer(200, "[\(release("v0.2.0"))]")
        #expect(!h.checker.isDue)
        await h.checker.check()
        #expect(h.requestCount == 0)
        #expect(h.checker.state == .idle)
    }

    @Test func dueOnceADay() async {
        let h = Harness()
        h.answer(200, "[\(release("v0.1.0"))]")
        #expect(h.checker.isDue)
        await h.checker.check()
        #expect(!h.checker.isDue)
        h.clock += 23 * 3600
        #expect(!h.checker.isDue)
        h.clock += 3600
        #expect(h.checker.isDue)
        // The last check survives a restart.
        let restarted = h.make(current: "0.1.0")
        #expect(restarted.lastCheck == h.checker.lastCheck)
        #expect(restarted.isDue)
        h.clock -= 3600
        #expect(!restarted.isDue)
    }
}

@Suite struct ReleaseVersionTests {
    @Test func ordersAsSemanticVersioningDoes() {
        let ordered = ["0.1.0-alpha", "0.1.0-alpha.1", "0.1.0-beta", "0.1.0-beta.2", "0.1.0-beta.11", "0.1.0-rc.1", "0.1.0", "0.1.1", "0.10.0", "1.0.0"]
        let versions = ordered.compactMap(ReleaseVersion.init)
        #expect(versions.count == ordered.count)
        #expect(versions == versions.sorted())
        #expect(ReleaseVersion("v1.2.3") == ReleaseVersion("1.2.3"))
        #expect(ReleaseVersion("0.1.0-dev")! < ReleaseVersion("0.1.0")!)
    }

    @Test func rejectsWhatIsNotAVersion() {
        #expect(ReleaseVersion("nightly") == nil)
        #expect(ReleaseVersion("1.2") == nil)
        #expect(ReleaseVersion("1.x.3") == nil)
    }
}

/// The cases 1.0 needs, with the answer shaped exactly as GitHub's API answers.
@MainActor @Suite struct UpdateCheckerReleaseTests {
    @Test func aBetaInstallIsOfferedTheStableRelease() async {
        let harness = Harness()
        harness.answer(200, "[\(release("v1.0.0")),\(release("v0.1.0-beta.2", prerelease: true)),\(release("v0.1.0-beta.1", prerelease: true))]")
        let checker = harness.make(current: "0.1.0-beta.2")
        await checker.check()
        guard case .available(let offered) = checker.state else { Issue.record("expected available, got \(checker.state)"); return }
        #expect(offered.tagName == "v1.0.0")
        // One GET to the releases list, nothing else: no download.
        #expect(harness.requestCount == 1)
        #expect(harness.lastRequest?.httpMethod ?? "GET" == "GET")
        #expect(harness.lastRequest?.url?.path == "/repos/lvlohammadi/sightglass/releases")
    }

    @Test func aStableInstallIgnoresALaterBetaButTakesALaterRelease() async {
        let harness = Harness()
        harness.answer(200, "[\(release("v1.1.0-beta.1", prerelease: true)),\(release("v1.0.0"))]")
        let checker = harness.make(current: "1.0.0")
        await checker.check()
        #expect(checker.state == .upToDate)
        harness.answer(200, "[\(release("v1.0.1")),\(release("v1.1.0-beta.1", prerelease: true))]")
        await checker.check()
        if case .available(let r) = checker.state { #expect(r.tagName == "v1.0.1") } else { Issue.record("\(checker.state)") }
    }

    /// Against the real GitHub API, only with `SG_LIVE_UPDATES=1` (no network in CI).
    @Test func liveAgainstGitHub() async throws {
        guard ProcessInfo.processInfo.environment["SG_LIVE_UPDATES"] != nil else { return }
        let defaults = UserDefaults(suiteName: "sightglass.test.updates.live.\(UUID().uuidString)")!
        let old = UpdateChecker(current: "0.1.0-beta.1", defaults: defaults, isEnabled: { true })
        await old.check()
        guard case .available(let offered) = old.state else { Issue.record("beta.1 build: \(old.state)"); return }
        print("live: 0.1.0-beta.1 is offered \(offered.tagName)")
        #expect(ReleaseVersion(offered.tagName)! > ReleaseVersion("0.1.0-beta.1")!)
        let latest = UpdateChecker(current: String(offered.tagName.dropFirst()), defaults: defaults, isEnabled: { true })
        await latest.check()
        print("live: \(offered.tagName) is \(latest.state)")
        #expect(latest.state == .upToDate)
    }
}
