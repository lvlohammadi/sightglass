import Foundation
import Testing
@testable import SightglassEngine

/// Long runs with simulated time and heavy process churn: nothing the engine keeps
/// between samples may grow with the length of the run.
@Suite struct SoakTests {
    /// Three simulated hours of process sweeps every 5 s, with a fifth of the processes
    /// replaced on every sweep (new pids, new working directories, new apps).
    @Test func aggregatorCachesStayBounded() {
        var aggregator = OwnerAggregator(classifier: OwnerClassifier(bundleNames: FakeBundleNames()),
                                         worktrees: WorktreeResolver(files: FakeFiles()))
        var live: [ProcessCounters] = (0..<400).map { i in
            proc(Int32(1_000 + i), start: 1, name: "p\(i)", path: "/Applications/App\(i % 60).app/Contents/MacOS/x",
                 cwd: "/Users/me/code/r\(i % 30)/src", cpu: 0, mem: 1 << 20)
        }
        var nextPid: Int32 = 10_000
        var clock = MonotonicTime(nanoseconds: 1_000_000_000)
        var wall: UInt64 = 1_000_000
        var peak = (baseline: 0, direct: 0, apps: 0, bundles: 0, worktrees: 0)
        for sweep in 0..<(3 * 3_600 / 5) {
            for i in live.indices where (i + sweep) % 5 == 0 {
                nextPid += 1
                live[i] = proc(nextPid, start: wall, name: "p\(nextPid)",
                               path: "/Applications/App\(Int(nextPid) % 500).app/Contents/MacOS/x",
                               cwd: "/Users/me/code/r\(Int(nextPid) % 3_000)/src/\(nextPid)", cpu: 0, mem: 1 << 20)
            }
            for i in live.indices { live[i].cpuTimeNanoseconds += 1_000_000 }
            _ = aggregator.aggregate(sweep: ProcessSweep(processes: live, totalCount: live.count, unreadableCount: 0,
                                                         takenAtMicroseconds: wall),
                                     at: clock, systemBusyCores: .measured(1))
            if sweep % 60 == 0 { aggregator.invalidateWorktrees() }
            clock = clock.advanced(bySeconds: 5)
            wall += 5_000_000
            let r = aggregator.retained
            peak = (max(peak.baseline, r.baseline), max(peak.direct, r.direct), max(peak.apps, r.apps),
                    max(peak.bundles, r.bundles), max(peak.worktrees, r.worktrees))
        }
        // 400 live processes: every per-process cache stays within a small multiple of that.
        #expect(peak.baseline <= 400)
        #expect(peak.direct <= 2 * 400 + 64)
        #expect(peak.apps <= 2 * 400 + 64)
        #expect(peak.bundles <= 500)                 // one per app bundle ever seen
        #expect(peak.worktrees <= 4_001)             // the resolver's own cap
    }

    /// Six simulated hours of one-second ticks: history stays at its fixed capacity.
    @Test func historyStaysAtItsCapacity() async {
        let clock = ManualClock()
        let ticks = Scripted([CoreTicks(user: 0, system: 0, idle: 0, nice: 0)])
        var sources = EngineSources(machine: testMachine)
        sources.cpu = StubCPU(ticks: ticks)
        let sampler = Sampler(sources: sources, clock: clock)
        for _ in 0..<(6 * 3_600) {
            clock.advance(1)
            var t = ticks.value
            t[0].user += 10; t[0].idle += 90
            ticks.value = t
            await sampler.sampleOnce([.vitals])
        }
        let h = await sampler.history()
        #expect(h.cpuTotal.count == VitalsHistory.capacity)
        #expect(h.cores.allSatisfy { $0.count == VitalsHistory.capacity })
        #expect(h.networkDown.count == VitalsHistory.capacity)
    }
}
