import Foundation
import SightglassEngine
import SightglassHistory
@testable import SightglassNetwork
@testable import SightglassUI
import Synchronization
import Testing

@MainActor @Suite struct NetworkHistoryRecorderTests {
    func temporaryFile(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("sightglass-\(UUID().uuidString)-\(name)")
    }

    @Test func writesEachClosedMinuteWithNetworkMeasuresOnly() async {
        let source = FakeNetworkSource()
        let open = Mutex(false)
        let recorder = NetworkHistoryRecorder(source: source, isViewOpen: { open.withLock { $0 } }, privacy: { PrivacySettings() },
                                              inBackground: { true }, archiveURL: nil)
        let written = Mutex<[UsageSample]>([])
        let writer: NetworkHistoryRecorder.Writer = { sample in written.withLock { $0.append(sample) } }
        let t0 = Date(timeIntervalSince1970: 1_800_000_030)
        await recorder.tick(now: t0, writer: writer)               // first tick: no closed minute yet
        #expect(written.withLock { $0 }.isEmpty)
        let callsWhileClosed = source.calls.withLock { $0 }
        #expect(callsWhileClosed == 1)                              // no view open: the recorder sampled
        open.withLock { $0 = true }
        await recorder.tick(now: t0.addingTimeInterval(130), writer: writer)  // two minutes closed
        #expect(source.calls.withLock { $0 } == callsWhileClosed)   // a view samples; the recorder does not
        let samples = written.withLock { $0 }
        #expect(samples.count == 2)
        let browser = samples[0].owners.first { $0.owner.name == "Browser" }
        #expect(browser?.values[.networkIn]?.value == 4_000_000)
        #expect(browser?.values[.cpuTime] == nil)
        #expect(samples[0].durationNanoseconds == 60_000_000_000)
        #expect(browser?.owner.id == OwnerID(kind: .app, key: "browser"))
    }

    /// The menu-bar-only guard: with no Network view open and background recording off (the
    /// default), the recorder never polls the per-connection feed.
    @Test func menuBarOnlyPollsNothingByDefault() async {
        let source = FakeNetworkSource()
        let recorder = NetworkHistoryRecorder(source: source, isViewOpen: { false }, privacy: { PrivacySettings() }, archiveURL: nil)
        let writer: NetworkHistoryRecorder.Writer = { _ in }
        let t0 = Date(timeIntervalSince1970: 1_800_000_030)
        for i in 0..<30 { await recorder.tick(now: t0.addingTimeInterval(Double(i) * 10), writer: writer) }
        #expect(source.calls.withLock { $0 } == 0)
        #expect(HistorySettings(defaults: UserDefaults(suiteName: "sightglass.test.\(UUID().uuidString)")!).recordNetworkInBackground == false)
    }

    /// Only the menu bar shown: the saved per-site history is neither loaded nor overwritten.
    @Test func menuBarOnlyLeavesTheSavedHistoryOnDisk() async throws {
        let url = temporaryFile("network.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = Data("saved".utf8)
        try saved.write(to: url)
        let recorder = NetworkHistoryRecorder(source: FakeNetworkSource(), isViewOpen: { false }, privacy: { PrivacySettings() }, archiveURL: url)
        let writer: NetworkHistoryRecorder.Writer = { _ in }
        let t0 = Date(timeIntervalSince1970: 1_800_000_030)
        for i in 0..<40 { await recorder.tick(now: t0.addingTimeInterval(Double(i) * 10), writer: writer) }   // past a save interval
        await recorder.stop()
        #expect(!recorder.hasRestored)
        #expect(try Data(contentsOf: url) == saved)
    }

    @Test func savesAndRestoresTheSiteHistory() async throws {
        let url = temporaryFile("network.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = FakeNetworkSource()
        let privacy = PrivacySettings(siteHistory: .hours(48), excludedApps: ["app:chat"])
        let recorder = NetworkHistoryRecorder(source: source, isViewOpen: { true }, privacy: { privacy }, archiveURL: url)
        await recorder.restoreIfNeeded()                            // a view read the network: the history is loaded (none saved yet)
        await recorder.save(now: Date())
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(source.privacySet.withLock { $0 }.last == privacy) // retention applied before saving
        await recorder.restore()
        #expect(source.restored.withLock { $0 }.count == 1)
    }

    @Test func receiptsShowTransferredOnceRecorded() async throws {
        let url = temporaryFile("history.sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try HistoryStore(configuration: HistoryConfiguration(fileURL: url))
        let end = Date(timeIntervalSince1970: 1_800_000_060)
        let sample = try #require(NetworkHistoryRecorder.usage(FakeNetworkSource.report(window: nil), minuteEnd: end))
        await store.record(sample)
        await store.record(UsageSample(time: end.addingTimeInterval(120), durationNanoseconds: 60_000_000_000,
                                       owners: [], worktrees: [], processes: []))
        await store.flush()
        let reader = try HistoryReader(configuration: HistoryConfiguration(fileURL: url))
        let receipt = try await reader.receipt(.owners([OwnerID(kind: .app, key: "browser")]), in: DateInterval(start: end.addingTimeInterval(-120), end: end.addingTimeInterval(60)))
        #expect(receipt.networkIn.available)
        #expect(receipt.networkIn.sum == 4_000_000)
        await store.close()
    }
}

@MainActor @Suite struct NetworkRecordedRangeTests {
    @Test func longRangesComeFromRecordedHistory() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sightglass-\(UUID().uuidString)-range.sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let configuration = HistoryConfiguration(fileURL: url)
        let store = try HistoryStore(configuration: configuration)
        let now = Date()
        for minutes in stride(from: 200, through: 10, by: -10) {
            await store.record(VitalsSample(time: now.addingTimeInterval(-Double(minutes) * 60), durationNanoseconds: 1_000_000_000,
                                            values: [SeriesValue(.networkIn, 50_000, estimated: false), SeriesValue(.networkOut, 5_000, estimated: false)]))
        }
        await store.flush()
        await store.close()
        let history = RecordedHistoryStore()
        history.open(configuration: configuration)
        let recorded = RecordedSeries()
        recorded.load([.networkIn, .networkOut], range: .sixHours, store: history, now: now)
        for _ in 0..<300 where recorded.state == .loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(recorded.state == .ready)
        #expect(recorded.values(.networkIn).compactMap { $0 }.contains { $0 > 0 })
        #expect(recorded.values(.networkOut).compactMap { $0 }.contains { $0 > 0 })
    }
}
