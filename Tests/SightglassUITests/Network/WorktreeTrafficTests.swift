import Foundation
import SightglassHistory
@testable import SightglassEngine
@testable import SightglassNetwork
@testable import SightglassUI
import Testing

@MainActor @Suite struct WorktreeTrafficTests {
    private let browser = OwnerID(kind: .app, key: "browser")
    private let chat = OwnerID(kind: .app, key: "chat")

    private func slice(_ path: String?, _ ids: [OwnerID]) -> WorktreeUsage {
        WorktreeUsage(path: path, repository: path == nil ? nil : "repo", branch: path == nil ? nil : "feat", processCount: ids.count,
                      cpu: .measured(0), memoryBytes: 0, energyWatts: .measured(0), ownerNames: [], ownerIDs: ids)
    }

    private func placements() -> NetworkHistoryRecorder.Placements {
        var p = NetworkHistoryRecorder.Placements()
        // Browser runs only in the worktree; Chat also outside it, so its traffic is not charged there.
        p.record(Attribution(owners: [], worktrees: [slice("/repo/feat", [browser, chat]), slice(nil, [chat])], totalProcessCount: 3,
                             unreadableProcessCount: 0, threadCount: 3, attributedCPUFraction: .measured(1), elapsedSeconds: 2))
        return p
    }

    @Test func trafficGoesToTheOnlyWorktreeItsOwnerRanIn() throws {
        let sample = try #require(NetworkHistoryRecorder.usage(FakeNetworkSource.report(window: nil), minuteEnd: Date(timeIntervalSince1970: 60),
                                                               placements: placements()))
        let feat = sample.worktrees.first { $0.path == "/repo/feat" }
        let rest = sample.worktrees.first { $0.path == nil }
        #expect(feat?.values[.networkIn]?.value == 4_000_000 && feat?.branch == "feat")
        #expect(rest?.values[.networkIn]?.value == 1_000_000)
        // Without placements no worktree is charged.
        #expect(NetworkHistoryRecorder.usage(FakeNetworkSource.report(window: nil), minuteEnd: Date(timeIntervalSince1970: 60))?.worktrees.isEmpty == true)
    }

    @Test func aggregatorNamesTheOwnersOfEachSlice() {
        #expect(placements().onlyWorktree(of: browser) == "/repo/feat")
        #expect(placements().onlyWorktree(of: chat) == nil)
    }

    @Test func worktreeReceiptShowsTransferred() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sightglass-\(UUID().uuidString)-wt.sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try HistoryStore(configuration: HistoryConfiguration(fileURL: url))
        let end = Date(timeIntervalSince1970: 1_800_000_060)
        let sample = try #require(NetworkHistoryRecorder.usage(FakeNetworkSource.report(window: nil), minuteEnd: end, placements: placements()))
        await store.record(sample)
        await store.record(UsageSample(time: end.addingTimeInterval(120), durationNanoseconds: 60_000_000_000, owners: [], worktrees: [], processes: []))
        await store.flush()
        let reader = try HistoryReader(configuration: HistoryConfiguration(fileURL: url))
        let receipt = try await reader.receipt(.worktree("/repo/feat"), in: DateInterval(start: end.addingTimeInterval(-120), end: end.addingTimeInterval(60)))
        #expect(receipt.networkIn.available && receipt.networkIn.sum == 4_000_000)
        let figures = HistoryReceiptSource.figures(receipt, span: DateInterval(start: end.addingTimeInterval(-60), end: end))
        #expect(figures.transferredBytes.value == 4_000_000)
        await store.close()
    }
}
