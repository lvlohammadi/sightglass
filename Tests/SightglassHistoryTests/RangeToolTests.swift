import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

@Suite("Range tools: history check, worktree stacks, export")
struct RangeToolTests {
    func fill(_ store: some HistoryWriting) async {
        for second in 0..<600 {
            await store.record(VitalsSample(time: epoch.addingTimeInterval(Double(second) + 0.5), durationNanoseconds: 1_000_000_000,
                                            values: [SeriesValue(.cpuTotal, 2_000_000_000)]))
            if second % 5 == 4 {
                await store.record(UsageSample(time: epoch.addingTimeInterval(Double(second) + 0.5), durationNanoseconds: 5_000_000_000,
                    owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(4_000_000_000)])],
                    worktrees: [WorktreeReading(path: "/w/api", repository: "api", branch: "main", values: [.cpuTime: OwnerValue(3_000_000_000)]),
                                WorktreeReading(path: nil, values: [.cpuTime: OwnerValue(1_000_000_000)])]))
            }
        }
        await store.flush()
    }

    @Test func hasHistoryIsTheSameFromBothStoresAndCheap() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false))
        let memory = InMemoryHistory()
        await fill(store)
        await fill(memory)
        let reader = try await store.makeReader()
        let inside = DateInterval(start: epoch.addingTimeInterval(100), duration: 10)
        let before = DateInterval(start: epoch.addingTimeInterval(-3_600), duration: 3_000)
        #expect(try await reader.hasHistory(in: inside))
        #expect(try await memory.hasHistory(in: inside))
        #expect(try await reader.hasHistory(in: before) == false)
        #expect(try await memory.hasHistory(in: before) == false)
        let start = ContinuousClock.now
        for _ in 0..<100 { _ = try await reader.hasHistory(in: before) }
        let each = (ContinuousClock.now - start) / 100
        #expect(each < .milliseconds(5))
        print("HAS-HISTORY-COST \(each) per check (empty range)")
    }

    @Test func worktreesStackLikeOwners() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false))
        await fill(store)
        let reader = try await store.makeReader()
        let stacked = try await reader.stackedWorktrees(.cpuTime, in: DateInterval(start: epoch, duration: 600), step: 60, top: 3)
        #expect(stacked.worktrees.map(\.title) == ["api / main", "Not in a worktree"])
        #expect(stacked.worktrees.first?.path == "/w/api")
        #expect(stacked.points.count == 10)
        // 3 core-seconds per 5 s sweep is 0.6 cores; the remainder 0.2.
        #expect(stacked.points.allSatisfy { abs($0.values[0] - 0.6) < 1e-12 && abs($0.values[1] - 0.2) < 1e-12 })
    }

    @Test func exportCarriesSeriesOwnersAndCanHideNames() async throws {
        let memory = InMemoryHistory()
        await fill(memory)
        let range = DateInterval(start: epoch, duration: 600)
        let export = try await memory.export(range, series: [.cpuTotal], step: 60)
        #expect(export.series.first?.points.count == 10)
        #expect(export.series.first?.points.first?.average == 2)
        #expect(export.cpuOwners.first?.name == "Owner 1")
        #expect(export.cpuOwners.first?.sum == Int64(480_000_000_000))
        let hidden = try await memory.export(range, series: [.cpuTotal], step: 60, hideNames: true)
        #expect(hidden.cpuOwners.allSatisfy { $0.name == nil })
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(export)
        #expect(try JSONDecoder.isoDates.decode(HistoryExport.self, from: data) == export)
    }
}

extension JSONDecoder {
    static var isoDates: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
