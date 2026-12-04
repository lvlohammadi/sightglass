import Foundation
@testable import SightglassEngine
import Testing

@Suite struct LiveSnapshotExchangeTests {
    func exchange(_ bundle: String = "io.github.lvlohammadi.sightglass") -> LiveSnapshotExchange {
        LiveSnapshotExchange(bundleIdentifier: bundle,
                             directory: FileManager.default.temporaryDirectory.appendingPathComponent("sg-live-\(UUID().uuidString)"))
    }

    func snapshot() async -> Snapshot {
        await Sampler(sources: EngineSources(machine: testMachine), clock: ManualClock()).sampleOnce(feeds: [.cpu])
    }

    @Test func answerRoundTripsAndIsPrivate() async throws {
        let x = exchange()
        let s = await snapshot()
        let at = Date(timeIntervalSince1970: 2_000_000_000)
        try x.write(.init(writtenAt: at, appPid: 42, appVersion: "1.0", snapshot: s))
        let read = try #require(x.read(notBefore: at.addingTimeInterval(-1)))
        #expect(read.appPid == 42 && read.snapshot.sequence == s.sequence && read.snapshot.cpu == s.cpu && read.snapshot.timestamp == s.timestamp)
        let mode = try FileManager.default.attributesOfItem(atPath: x.fileURL.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        // A second answer replaces the first and leaves nothing else in the folder.
        try x.write(.init(writtenAt: at, appPid: 43, appVersion: "1.0", snapshot: s))
        #expect(x.read(notBefore: at)?.appPid == 43)
        let files = try FileManager.default.contentsOfDirectory(atPath: x.directory.path)
        #expect(files == [x.fileURL.lastPathComponent])
        // An answer written before the request is not this request's answer.
        #expect(x.read(notBefore: at.addingTimeInterval(1)) == nil)
    }

    @Test func responderAnswersAtMostTwiceASecondAndOnlyWithASample() async {
        let x = exchange()
        let s = await snapshot()
        let responder = LiveSnapshotResponder(exchange: x, version: "1.0") { s }
        let t0 = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(responder.answer(now: t0))
        #expect(!responder.answer(now: t0.addingTimeInterval(0.2)))
        #expect(responder.answer(now: t0.addingTimeInterval(0.6)))
        let empty = LiveSnapshotResponder(exchange: exchange(), version: "1.0") { nil }
        #expect(!empty.answer(now: t0))
    }

    /// A request that could not be answered does not use up the limit: the one right after
    /// the first sample is answered.
    @Test func anUnansweredRequestDoesNotSpendTheLimit() async {
        let s = await snapshot()
        let shown = Scripted<Snapshot?>(nil)
        let responder = LiveSnapshotResponder(exchange: exchange(), version: "1.0") { shown.value }
        let t0 = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(!responder.answer(now: t0))
        shown.value = s
        #expect(responder.answer(now: t0.addingTimeInterval(0.1)))
        #expect(!responder.answer(now: t0.addingTimeInterval(0.2)))
    }

    @Test func eachBundleHasItsOwnExchange() {
        let app = LiveSnapshotExchange(bundleIdentifier: "io.github.lvlohammadi.sightglass")
        let copy = LiveSnapshotExchange(bundleIdentifier: "io.github.lvlohammadi.sightglass.perf")
        #expect(app.requestName != copy.requestName && app.fileURL != copy.fileURL)
    }
}
