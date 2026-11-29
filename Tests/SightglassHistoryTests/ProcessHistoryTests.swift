import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

@Suite("Per-process history")
struct ProcessHistoryTests {
    func samples(processes count: Int, ticks: Int, seed: UInt64 = 5, steady: Bool = false) -> [UsageSample] {
        var rng = SplitMix64(seed: seed)
        return (0..<ticks).map { tick in
            let processes = (0..<count).map { i in
                ProcessReading(pid: Int32(1_000 + i), name: "proc\(i)", owner: OwnerID(kind: .app, key: "app\(i % 3)"),
                               values: [.cpuTime: OwnerValue(Int64(count - i) * (steady ? 5_000_000 : Int64.random(in: 1_000_000...9_000_000, using: &rng))),
                                        .memory: OwnerValue(Int64(i + 1) << 20)])
            }
            return UsageSample(time: epoch.addingTimeInterval(Double(tick) * 5 + 4.5), durationNanoseconds: 5_000_000_000,
                               owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(1)])], processes: processes)
        }
    }

    @Test func busiestProcessesAreRecordedExactlyAndBounded() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false, topOwners: 10))
        let memory = InMemoryHistory(topOwners: 10)
        let input = samples(processes: 200, ticks: 120, steady: true)
        for s in input { await store.record(s); await memory.record(s) }
        await store.flush(); await memory.flush()
        #expect(try await store.verify().isEmpty)
        let reader = try await store.makeReader()
        let range = DateInterval(start: epoch, duration: 600)
        let totals = try await reader.processTotals(.cpuTime, in: range, limit: 5)
        #expect(totals == (try await memory.processTotals(.cpuTime, in: range, limit: 5)))
        let raw = input.flatMap(\.processes).reduce(Int64(0)) { $0 + ($1.values[.cpuTime]?.value ?? 0) }
        #expect(totals.total == raw)                                      // listed processes' total is exact
        var perProcess: [String: Int64] = [:]
        for p in input.flatMap(\.processes) { perProcess[p.name, default: 0] += p.values[.cpuTime]?.value ?? 0 }
        let busiest = perProcess.max { $0.value < $1.value }?.key
        #expect(totals.processes.first?.process.name == busiest)          // the busiest over the stretch
        let index = Int32(busiest?.dropFirst(4) ?? "") ?? -1
        #expect(totals.processes.first?.process.pid == 1_000 + index)
        #expect(totals.processes.first?.process.owner == OwnerID(kind: .app, key: "app\(index % 3)"))
        #expect(totals.processes.map(\.sum).reduce(0, +) + totals.other == totals.total)
        let mem = try await reader.processTotals(.memory, in: range, limit: 3)
        #expect(mem.processes.first?.process.name == "proc199")           // the largest footprint
        #expect(mem.processes.first?.peak == Double(200 << 20))
        // Bounded: at most 10 named processes + other + total per interval and measure.
        let counts = try await store.rowCounts()
        #expect(counts.usage[0] <= 120 * (2 * 12) + 120 * 3)              // processes (cpu, memory) + owner rows
        let stacked = try await reader.stackedProcesses(.cpuTime, in: range, step: 60, top: 4)
        #expect(stacked.processes.count == 4)
        #expect(stacked.points.count == 10)
    }

    @Test func processesRollIntoCoarserTiersAndNamesArePrunedWithTheirData() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: true, topOwners: 5))
        for s in samples(processes: 20, ticks: 900) { await store.record(s) }     // 75 minutes
        await store.flush()
        await store.maintain()
        let counts = try await store.rowCounts()
        #expect(counts.usage[1] + counts.usage[2] + counts.usage[3] > 0)
        #expect(try await store.verify().isEmpty)
        // Nothing older than the last tier's hour is kept, so names seen only before it go too.
        let db = try Connection(path: folder.database.path)
        let names = try db.integer("SELECT COUNT(*) FROM owners WHERE kind = 'process-instance'") ?? -1
        #expect(names <= 20)
    }

    @Test func recorderBridgesTheEnginesProcessList() throws {
        var attribution = Attribution(owners: [], worktrees: [], totalProcessCount: 2, unreadableProcessCount: 0, threadCount: 0,
                                      attributedCPUFraction: .measured(1), elapsedSeconds: 2)
        attribution.processes = [ProcessUsage(pid: 42, name: "swift-frontend", ownerID: OwnerID(kind: .app, key: "xcode"), cpu: .measured(1.5),
                                              memoryBytes: 1 << 30, energyWatts: .measured(1), diskReadBytesPerSecond: .measured(0),
                                              diskWriteBytesPerSecond: .measured(0), threadCount: 4)]
        let sample = try #require(SnapshotBridge.usage(attribution, time: epoch))
        #expect(sample.processes == [ProcessReading(pid: 42, name: "swift-frontend", owner: OwnerID(kind: .app, key: "xcode"),
                                                     values: [.cpuTime: OwnerValue(3_000_000_000), .memory: OwnerValue(1 << 30)])])
    }

    /// Recording cost with and without 200 listed processes (run with SIGHTGLASS_MEASURE=1).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SIGHTGLASS_MEASURE"] == "1"))
    func addedRecordingCost() async throws {
        func run(processes: Int) async throws -> (perTick: Duration, bytes: Int64) {
            let folder = try TemporaryFolder()
            let store = try HistoryStore(configuration: configuration(folder, tiers: false, topOwners: 10))
            var input = samples(processes: processes, ticks: 720)       // one hour of 5 s sweeps
            for i in input.indices {
                input[i].owners = (0..<150).map { OwnerReading(owner: owner($0), values: [.cpuTime: OwnerValue(Int64($0) * 1_000), .memory: OwnerValue(1 << 20)]) }
            }
            let start = ContinuousClock.now
            for s in input { await store.record(s) }
            await store.flush()
            await store.maintain()
            let elapsed = ContinuousClock.now - start
            return (elapsed / 720, (try await store.rowCounts()).usage.reduce(0, +) > 0 ? await store.diskBytes() : 0)
        }
        let without = try await run(processes: 0)
        let with = try await run(processes: 200)
        print("PROCESS-HISTORY-COST per 5 s sweep: without \(without.perTick), with 200 processes \(with.perTick); file after an hour: without \(without.bytes) B, with \(with.bytes) B")
    }
}
