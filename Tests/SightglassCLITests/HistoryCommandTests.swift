import Foundation
import SightglassEngine
import SightglassHistory
@testable import SightglassCLI
import Testing

@Suite struct HistoryCommandTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func parsesRangesAndSubjects() throws {
        let last = try HistoryCLI.parse(["--last", "2h", "--count", "3"], now: now)
        #expect(last.range == DateInterval(start: now.addingTimeInterval(-7_200), end: now))
        #expect(last.count == 3)
        let explicit = try HistoryCLI.parse(["--from", "2027-01-15T07:00:00Z", "--to", "2027-01-15T08:00:00Z", "--worktree", "/w/api"], now: now)
        #expect(explicit.range.duration == 3_600)
        #expect(explicit.worktree == .some("/w/api"))
        #expect(try HistoryCLI.parse(["--owner", "Xcode", "--owner", "swift"], now: now).owners == ["Xcode", "swift"])
        #expect(throws: UsageError.self) { try HistoryCLI.parse(["--last", "soon"], now: now) }
        #expect(throws: UsageError.self) { try HistoryCLI.parse(["--from", "2027-01-15T08:00:00Z", "--to", "2027-01-15T07:00:00Z"], now: now) }
        #expect(HistoryCLI.duration("90s") == 90 && HistoryCLI.duration("7d") == 604_800)
        #expect(try Arguments.parse(["vitals", "--sample"]).sample)
    }

    @Test func helpPrintsAndSucceeds() async {
        #expect(await HistoryCLI.run(["history", "--help"]) == 0)
        #expect(await HistoryCLI.run(["receipt", "-h"]) == 0)
        #expect(await HistoryCLI.run(["receipt", "--bogus", "x"]) == 64)
    }

    @Test func readsTheStoreOnlyWhileTheAppIsRecording() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cli-history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("history.sqlite")
        #expect(await HistoryCLI.recentStore(url, now: now) == nil)          // no file: sample here
        let store = try HistoryStore(configuration: HistoryConfiguration(fileURL: url))
        for second in 0..<30 {
            await store.record(VitalsSample(time: now.addingTimeInterval(Double(second) - 30), durationNanoseconds: 1_000_000_000,
                                            values: [SeriesValue(.cpuTotal, 1_100_000_000)]))
        }
        await store.flush()
        #expect(await HistoryCLI.recentStore(url, now: now) != nil)          // recorded in the last 15 s
        #expect(await HistoryCLI.recentStore(url, now: now.addingTimeInterval(60)) == nil)   // the app stopped
    }
}
