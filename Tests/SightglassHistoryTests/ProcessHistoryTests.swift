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

@Suite("Process instances stay bounded")
struct ProcessInstanceBoundTests {
    /// Every tick brings 20 new processes (new pids), as a build or test run does.
    func churn(ticks: Range<Int>) -> [UsageSample] {
        ticks.map { tick in
            let processes = (0..<20).map { i in
                ProcessReading(pid: Int32(10_000 + tick * 20 + i), name: "job\(i)", owner: OwnerID(kind: .app, key: "app\(i % 3)"),
                               values: [.cpuTime: OwnerValue(Int64(i + 1) * 1_000_000), .memory: OwnerValue(Int64(i + 1) << 20)])
            }
            return UsageSample(time: epoch.addingTimeInterval(Double(tick) * 5 + 4.5), durationNanoseconds: 5_000_000_000,
                               owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(1)])], processes: processes)
        }
    }

    @Test func aLongRunKeepsRowsAndMemoryBoundedAndTotalsExact() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: true, topOwners: 5))
        var raw: Int64 = 0
        var peakHeld = 0
        for hour in 0..<3 {                                                       // 3 hours, 43,200 instances
            for chunk in 0..<12 {
                let start = hour * 720 + chunk * 60
                for s in churn(ticks: start..<(start + 60)) {
                    raw += s.processes.reduce(0) { $0 + ($1.values[.cpuTime]?.value ?? 0) }
                    await store.record(s)
                }
                await store.flush()
                await store.maintain()
                peakHeld = max(peakHeld, await store.heldInstanceCount)
            }
        }
        // In memory: only instances recorded in the last ten minutes (120 ticks × 20) and a minute's margin.
        #expect(peakHeld <= 140 * 20, "held \(peakHeld)")
        // In the file: the finest tier's instances plus the top few per coarser bucket, not all 43,200.
        let stored = try await store.storedInstanceCount()
        #expect(stored < 6_000, "stored \(stored)")
        #expect(try await store.verify().isEmpty)
        // History survives: the busiest processes and the total over the last tier are exact.
        let reader = try await store.makeReader()
        let lastHour = DateInterval(start: epoch.addingTimeInterval(2 * 3_600), duration: 3_600)
        let totals = try await reader.processTotals(.cpuTime, in: lastHour, limit: 5)
        let expected = churn(ticks: 1_440..<2_160).flatMap(\.processes).reduce(Int64(0)) { $0 + ($1.values[.cpuTime]?.value ?? 0) }
        #expect(totals.total == expected)
        #expect(raw > expected)
    }

    @Test func aFileWithManyOldInstancesOpensLightAndIsCompacted() async throws {
        let folder = try TemporaryFolder()
        let config = configuration(folder, tiers: true, topOwners: 5)
        do {
            let first = try HistoryStore(configuration: config)
            for s in churn(ticks: 0..<720) { await first.record(s) }             // an hour, 14,400 instances, never maintained
            await first.flush()
            await first.close()
        }
        let second = try HistoryStore(configuration: config)
        #expect(await second.heldInstanceCount == 0)                              // launch reads none of them
        let before = try await second.storedInstanceCount()
        #expect(before == 14_400)
        let reader = try await second.makeReader()
        let hour = DateInterval(start: epoch, duration: 3_600)
        let totalBefore = try await reader.processTotals(.cpuTime, in: hour, limit: 5).total
        for s in churn(ticks: 720..<721) { await second.record(s) }
        await second.flush()
        await second.maintain()                                                   // the first maintenance compacts
        let after = try await second.storedInstanceCount()
        #expect(after < before / 2, "after \(after)")
        #expect(try await second.verify().isEmpty)
        let totalAfter = try await second.makeReader().processTotals(.cpuTime, in: hour, limit: 5).total
        #expect(totalAfter == totalBefore)                                        // compaction keeps the history
        // A process seen again after eviction keeps its slot (looked up in the file).
    }
}

@Suite("Short-lived children keep their core-seconds")
struct ShortLivedChildrenTests {
    /// A burst of four busy children (one core each for 40 s, then gone) among 20 short-lived
    /// processes per tick, followed by 15 minutes of churn with maintenance every minute: the
    /// children's instances are evicted from memory, other instances are pruned and the file is
    /// compacted, and the burst still reads back with every child's full core-seconds.
    @Test func aBurstSurvivesEvictionPruningAndCompaction() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: true, topOwners: 5))
        func tick(_ t: Int, children: Bool) -> UsageSample {
            var processes = (0..<20).map { i in
                ProcessReading(pid: Int32(50_000 + t * 20 + i), name: "noise", owner: OwnerID(kind: .app, key: "noise"),
                               values: [.cpuTime: OwnerValue(1_000_000), .memory: OwnerValue(1 << 20)])
            }
            if children {
                processes += (0..<4).map { c in
                    ProcessReading(pid: Int32(9_000 + c), name: "child", owner: OwnerID(kind: .app, key: "verify"),
                                   values: [.cpuTime: OwnerValue(5_000_000_000), .memory: OwnerValue(64 << 20)])
                }
            }
            return UsageSample(time: epoch.addingTimeInterval(Double(t) * 5 + 4.5), durationNanoseconds: 5_000_000_000,
                               owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(1)])], processes: processes)
        }
        for t in 0..<200 {                                               // 1000 s; children busy for ticks 20..<28 (40 s)
            await store.record(tick(t, children: (20..<28).contains(t)))
            if t % 12 == 11 { await store.flush(); await store.maintain() }
        }
        await store.flush()
        await store.maintain()
        #expect(await store.heldInstanceCount < 20 * 130)                 // the children were let go from memory
        let reader = try await store.makeReader()
        let burst = DateInterval(start: epoch, duration: 300)   // one bucket of the tier the burst has rolled into
        let totals = try await reader.processTotals(.cpuTime, in: burst, limit: 10)
        let children = totals.processes.filter { $0.process.name == "child" }
        #expect(children.count == 4, "total \(totals.total) other \(totals.other) rows \(totals.processes.map { "\($0.process.pid) \($0.process.name) \($0.sum)" })")
        for c in children { #expect(c.sum == 40_000_000_000, "pid \(c.process.pid): \(c.sum)") }
        #expect(try await store.verify().isEmpty)
        #expect(try await store.orphanUsageRows() == 0)
    }
}

@Suite("A second writer")
struct SecondWriterTests {
    /// A copy from before the recorder lock writes the same file: this store stops pruning and
    /// numbers new owners after the other's, so neither overwrites nor orphans the other's rows.
    @Test func ownersNumberedElsewhereStopPruningAndAreNotReused() async throws {
        let folder = try TemporaryFolder()
        let config = configuration(folder, tiers: true, topOwners: 5)
        let store = try HistoryStore(configuration: config)
        await store.record(UsageSample(time: epoch.addingTimeInterval(4.5), durationNanoseconds: 5_000_000_000,
                                       owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(1)])]))
        await store.flush()
        await store.maintain()
        #expect(await store.otherWriterSeen == false)
        let other = try Connection(path: config.fileURL.path)
        try other.execute("INSERT INTO owners(id, kind, key, name, bundle_path, first_seen, last_seen) VALUES (500, 'process-instance', '1 other', 'other', NULL, 1800000005000, 1800000005000)")
        await store.record(UsageSample(time: epoch.addingTimeInterval(9.5), durationNanoseconds: 5_000_000_000,
                                       owners: [OwnerReading(owner: owner(2), values: [.cpuTime: OwnerValue(1)])]))
        await store.flush()
        await store.maintain()
        #expect(await store.otherWriterSeen)
        #expect(try other.integer("SELECT count(*) FROM owners WHERE id = 500") == 1)   // not pruned
        await store.record(UsageSample(time: epoch.addingTimeInterval(14.5), durationNanoseconds: 5_000_000_000,
                                       owners: [OwnerReading(owner: owner(3), values: [.cpuTime: OwnerValue(1)])]))
        await store.flush()
        #expect(try other.text("SELECT key FROM owners WHERE id = 500") == "1 other")    // not overwritten
        #expect((try other.integer("SELECT max(id) FROM owners") ?? 0) > 500)
    }
}

@Suite("Orphan repair")
struct OrphanRepairTests {
    /// Rows a second writer left without an owner cannot be read or restored: the one-time
    /// repair removes them, records how many, and changes nothing the second time.
    @Test func orphansAreRemovedOnceAndCounted() async throws {
        let folder = try TemporaryFolder()
        let config = configuration(folder, tiers: true, topOwners: 5)
        let store = try HistoryStore(configuration: config)
        await store.record(UsageSample(time: epoch.addingTimeInterval(4.5), durationNanoseconds: 5_000_000_000,
                                       owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(7)])]))
        await store.flush()
        let other = try Connection(path: config.fileURL.path)
        try other.execute("INSERT INTO usage(measure, level, t, owner, sum, dur, n, n_est, hi, hi_t) VALUES (\(UsageKey.processes(.cpuTime).code), 0, 1800000000000, 777, 5, 5, 1, 0, 5, 1800000000000)")
        #expect(try await store.orphanUsageRows() == 1)
        #expect(try await store.repairOrphans() == 1)
        #expect(try await store.orphanUsageRows() == 0)
        #expect(try await store.repairOrphans() == 1)                          // recorded, not repeated
        let reader = try await store.makeReader()
        #expect(try await reader.ownerTotals(.cpuTime, in: DateInterval(start: epoch, duration: 60), limit: 5).total == 7)
    }
}

@Suite("History file per copy")
struct HistoryFilePerCopyTests {
    @Test func onlyTheReleasedAppAndTheToolShareTheOwnersFile() {
        let base = URL(fileURLWithPath: "/tmp/support")
        let owners = HistoryConfiguration.fileURL(bundleIdentifier: "io.github.lvlohammadi.sightglass", base: base)
        #expect(owners.path == "/tmp/support/Sightglass/history.sqlite")
        #expect(HistoryConfiguration.fileURL(bundleIdentifier: nil, base: base) == owners)
        let perf = HistoryConfiguration.fileURL(bundleIdentifier: "io.github.lvlohammadi.sightglass.perf", base: base)
        #expect(perf.path == "/tmp/support/Sightglass/history-io.github.lvlohammadi.sightglass.perf.sqlite")
    }
}
