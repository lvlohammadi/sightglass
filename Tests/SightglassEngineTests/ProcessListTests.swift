import Foundation
import Testing
@testable import SightglassEngine

/// `Attribution.processes`: one row per process from the same sweep as the owner rows.
@Suite struct ProcessListTests {
    func aggregator(limit: Int) -> OwnerAggregator {
        var a = OwnerAggregator(classifier: OwnerClassifier(bundleNames: FakeBundleNames()),
                                worktrees: WorktreeResolver(files: FakeFiles()))
        a.processLimit = limit
        return a
    }
    func sweep(_ ps: [ProcessCounters], at micros: UInt64) -> ProcessSweep {
        ProcessSweep(processes: ps, totalCount: ps.count, unreadableCount: 0, takenAtMicroseconds: micros)
    }
    let t0 = MonotonicTime(nanoseconds: 10_000_000_000)
    var t2: MonotonicTime { t0.advanced(bySeconds: 2) }
    let foo = "/Applications/Foo.app/Contents/MacOS/Foo"
    let fooHelper = "/Applications/Foo.app/Contents/Frameworks/Foo Helper.app/Contents/MacOS/Foo Helper"
    let bar = "/Applications/Bar.app/Contents/MacOS/Bar"

    /// Two sweeps two seconds apart: Foo with a helper, Bar, a process that started in the window
    /// and one seen for the first time from before the window (no baseline).
    func run(limit: Int) throws -> Attribution {
        var a = aggregator(limit: limit)
        let first = [
            proc(100, name: "Foo", path: foo, cpu: 1_000_000_000, mem: 100, read: 0, energy: 0),
            proc(101, responsible: 100, name: "Foo Helper", path: fooHelper, cpu: 2_000_000_000, mem: 50),
            proc(200, name: "Bar", path: bar, cpu: 0, mem: 900, written: 0),
        ]
        _ = a.aggregate(sweep: sweep(first, at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        let second = [
            proc(100, name: "Foo", path: foo, cpu: 2_000_000_000, mem: 120, read: 4_000, energy: 2_000_000_000),
            proc(101, responsible: 100, name: "Foo Helper", path: fooHelper, cpu: 2_500_000_000, mem: 60, energy: 1_000_000_000),
            proc(102, responsible: 100, start: 6_000_000, name: "Foo Renderer", path: fooHelper, cpu: 300_000_000, mem: 30),
            proc(103, responsible: 100, start: 1_000, name: "Foo Old", path: fooHelper, cpu: 9_000_000_000, mem: 10),
            proc(200, name: "Bar", path: bar, cpu: 200_000_000, mem: 900, written: 8_000),
        ]
        let result = a.aggregate(sweep: sweep(second, at: 7_000_000), at: t2, systemBusyCores: .measured(1))
        return try #require(result)
    }

    @Test func eachOwnersProcessesAddUpToTheOwner() throws {
        let r = try run(limit: 200)
        let processes = try #require(r.processes)
        #expect(processes.count == 5 && r.processesOmitted == 0)
        for owner in r.owners {
            let mine = processes.filter { $0.ownerID == owner.id }
            #expect(mine.count == owner.processCount)
            func sum(_ value: (ProcessUsage) -> Double?) -> Double { mine.compactMap(value).reduce(0, +) }
            #expect(abs(sum { $0.cpu.value } - (owner.cpu.value ?? 0)) < 1e-9)
            #expect(abs(sum { $0.energyWatts.value } - (owner.energyWatts.value ?? 0)) < 1e-9)
            #expect(abs(sum { $0.diskReadBytesPerSecond.value } - (owner.diskReadBytesPerSecond.value ?? 0)) < 1e-9)
            #expect(abs(sum { $0.diskWriteBytesPerSecond.value } - (owner.diskWriteBytesPerSecond.value ?? 0)) < 1e-9)
            #expect(mine.map(\.memoryBytes).reduce(0, +) == owner.memoryBytes)
            #expect(mine.map(\.threadCount).reduce(0, +) == owner.threadCount)
        }
    }

    @Test func unmeasuredFiguresAreUnavailableNotZero() throws {
        let r = try run(limit: 200)
        let old = try #require(r.processes?.first { $0.pid == 103 })
        #expect(old.cpu.value == nil && !old.cpu.isAvailable)
        #expect(old.diskReadBytesPerSecond.value == nil && old.energyWatts.value == nil)
        #expect(old.memoryBytes == 10)
        let renderer = try #require(r.processes?.first { $0.pid == 102 })
        #expect(renderer.cpu == .measured(0.15))
    }

    @Test func theLimitKeepsTheBusiestAndCountsTheRest() throws {
        let r = try run(limit: 2)
        let processes = try #require(r.processes)
        #expect(processes.map(\.pid) == [100, 101])
        #expect(r.processesOmitted == 3)
        #expect(processes.count + r.processesOmitted == r.owners.map(\.processCount).reduce(0, +))
    }

    @Test func noListWhenNoViewAsks() throws {
        let r = try run(limit: 0)
        #expect(r.processes == nil && r.processesOmitted == 0)
    }

    @Test func samplerCountsListViewers() async {
        let sampler = Sampler(sources: EngineSources(machine: testMachine))
        await sampler.setProcessListActive(true)
        await sampler.setProcessListActive(true)
        await sampler.setProcessListActive(false)
        #expect(await sampler.processListActive)
        await sampler.setProcessListActive(false)
        await sampler.setProcessListActive(false)
        #expect(await !sampler.processListActive)
    }
}
