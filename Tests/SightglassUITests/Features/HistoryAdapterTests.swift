import Foundation
import SightglassEngine
import SightglassHistory
@testable import SightglassUI
import Testing

/// The adapters over a real in-memory history: figures trace to the stored integer sums.
@MainActor
@Suite struct HistoryAdapterTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    func history() async -> InMemoryHistory {
        let history = InMemoryHistory()
        for second in 0..<600 {
            let time = Self.start.addingTimeInterval(Double(second) + 0.5)
            await history.record(VitalsSample(time: time, durationNanoseconds: 1_000_000_000, values: [
                SeriesValue(.cpuTotal, 2_750_000_000), SeriesValue(.memoryUsed, 8 << 30), SeriesValue(.systemEnergy, 12_000_000_000),
            ]))
            if second % 5 == 4 {
                let owner = Owner(id: OwnerID(kind: .app, key: "com.example.build"), name: "Builder")
                await history.record(UsageSample(time: time, durationNanoseconds: 5_000_000_000,
                    owners: [OwnerReading(owner: owner, values: [.cpuTime: OwnerValue(5_000_000_000), .memory: OwnerValue(1 << 30),
                                                                  .energy: OwnerValue(20_000_000_000), .diskWrite: OwnerValue(1_000_000)])],
                    worktrees: [WorktreeReading(path: "/w/api", repository: "api", branch: "main",
                                                values: [.cpuTime: OwnerValue(5_000_000_000), .memory: OwnerValue(1 << 30)])]))
            }
        }
        await history.flush()
        return history
    }

    @Test func receiptAdapterSumsStoredIntegers() async throws {
        let source = HistoryReceiptSource(reader: await history())
        let span = DateInterval(start: Self.start, duration: 600)
        let owners = try await source.figures(for: .owners([OwnerID(kind: .app, key: "com.example.build")], title: "Builder"), in: span)
        #expect(owners.coreSeconds == .measured(600))            // 120 sweeps × 5 core-seconds
        #expect(owners.energyWattHours == .measured(120 * 20.0 / 3_600))
        #expect(owners.writtenBytes == .measured(120_000_000))
        #expect(owners.peakMemoryBytes == .measured(1 << 30))
        #expect(owners.transferredBytes.value == nil)            // never zero when unknown
        let worktree = try await source.figures(for: .worktree(path: "/w/api", title: "api"), in: span)
        #expect(worktree.coreSeconds == .measured(600))
        #expect(worktree.writtenBytes.value == nil)              // the engine gives no disk per worktree
    }

    @Test func rewindAdapterTurnsReplayFramesIntoFrames() async throws {
        let history = await history()
        let source = HistoryRewindSource(reader: history, cores: 11)
        let range = DateInterval(start: Self.start, duration: 300)
        #expect(try await source.hasHistory(in: range))
        #expect(try await source.hasHistory(in: DateInterval(start: Self.start.addingTimeInterval(-7_200), duration: 600)) == false)
        let frames = try await source.frames(in: range)
        #expect(frames.count == 300)
        let frame = try #require(frames.dropFirst(10).first)
        #expect(frame.cpu == .measured(0.25))                    // 2.75 cores of 11
        #expect(frame.memoryUsedBytes == .measured(8 << 30))
        #expect(frame.powerWatts == .measured(12))
        #expect(frame.owners.first?.name == "Builder")
        #expect(frame.owners.first?.cores == 1)
    }
}
