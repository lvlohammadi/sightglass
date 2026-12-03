import Foundation
import Synchronization
import Testing
@testable import SightglassEngine

final class ManualClock: EngineClock {
    private let time = Mutex<UInt64>(1_000_000_000_000)
    func now() -> MonotonicTime { MonotonicTime(nanoseconds: time.withLock { $0 }) }
    func advance(_ seconds: Double) { time.withLock { $0 += UInt64(seconds * 1e9) } }
}

/// A source whose next reading is set by the test.
final class Scripted<Value: Sendable>: Sendable {
    private let box: Mutex<Value>
    init(_ value: Value) { box = Mutex(value) }
    var value: Value {
        get { box.withLock { $0 } }
        set { box.withLock { $0 = newValue } }
    }
}

struct StubCPU: CPUSource {
    let ticks: Scripted<[CoreTicks]>
    var coreKinds: [CoreKind] { [.performance, .efficiency] }
    func readCoreTicks() throws -> [CoreTicks] { ticks.value }
    func loadAverage() -> [Double] { [1.5, 1.2, 1.0] }
}

struct StubNetwork: NetworkSource {
    let received: Scripted<UInt64>
    func readInterfaces() throws -> [InterfaceCounters] {
        [InterfaceCounters(name: "en0", displayName: "Wi-Fi", kind: .physical, isPrimary: true, receivedBytes: received.value, sentBytes: 0)]
    }
}

struct StubMemory: MemorySource {
    var swapUsed: UInt64
    func readMemory() throws -> MemoryCounters {
        var c = MemoryCalculatorTests.counters()
        c.swapUsedBytes = swapUsed
        return c
    }
}

struct FailingMemory: MemorySource {
    func readMemory() throws -> MemoryCounters { throw SourceError("host_statistics64 failed") }
}

struct StubProcesses: ProcessSource {
    let processes: Scripted<[ProcessCounters]>
    let wallClock: Scripted<UInt64>
    func sweep(includeThreads: Bool) -> ProcessSweep {
        ProcessSweep(processes: processes.value, totalCount: processes.value.count + 2, unreadableCount: 2, takenAtMicroseconds: wallClock.value)
    }
    func counters(for pid: Int32) -> ProcessCounters? { processes.value.first { $0.pid == pid } }
}

let testMachine = MachineInfo(modelIdentifier: "Test1,1", modelName: "Test Mac", chip: "Apple M3 Pro", osVersion: "27.0",
                              memoryBytes: 8 << 30, performanceCores: 1, efficiencyCores: 1, bootTime: nil)

@Suite struct SamplerTests {
    let clock = ManualClock()
    let ticks = Scripted([CoreTicks(user: 0, system: 0, idle: 0, nice: 0), CoreTicks(user: 0, system: 0, idle: 0, nice: 0)])
    let received = Scripted<UInt64>(10_000)

    func makeSampler(plan: SamplingPlan = .default, processes: StubProcesses? = nil, selfPid: Int32 = 1) -> Sampler {
        var sources = EngineSources(machine: testMachine)
        sources.cpu = StubCPU(ticks: ticks)
        sources.network = StubNetwork(received: received)
        sources.memory = FailingMemory()
        sources.processes = processes
        sources.selfPid = selfPid
        return Sampler(sources: sources, clock: clock, plan: plan)
    }

    func burn(user: UInt64, idle: UInt64) {
        var t = ticks.value
        t[0].user += user; t[0].idle += idle
        t[1].idle += user + idle
        ticks.value = t
    }

    /// Audit D2: the VPN flag is the tunnel source's answer, whatever the traffic.
    @Test func tunnelComesFromTheTunnelSourceNotTraffic() async {
        struct QuietTunnel: TunnelSource {
            func readTunnel() -> Reading<TunnelStatus> { .estimated(TunnelStatus(active: true, interface: "utun7", fullTunnel: true)) }
        }
        var sources = EngineSources(machine: testMachine)
        sources.network = StubNetwork(received: received)
        sources.tunnel = QuietTunnel()
        let sampler = Sampler(sources: sources, clock: clock, plan: .default)
        _ = await sampler.sampleOnce()
        clock.advance(1)
        let s = await sampler.sampleOnce()   // no bytes moved at all
        #expect(s.network.tunnelActive)
        #expect(s.network.tunnel.value?.interface == "utun7")

        // Without a tunnel source the answer is unavailable, never a guessed "off".
        let plain = makeSampler()
        let p = await plain.sampleOnce()
        #expect(!p.network.tunnel.isAvailable)
        #expect(!p.network.tunnelActive)
    }

    @Test func firstSnapshotHasNoRatesAndNoZeros() async {
        let sampler = makeSampler()
        let s = await sampler.sampleOnce()
        #expect(!s.cpu.total.isAvailable)
        #expect(!s.network.downBytesPerSecond.isAvailable)
        #expect(s.attribution == nil)
        #expect(s.sequence == 1)
    }

    @Test func secondSnapshotIsMeasured() async {
        let sampler = makeSampler()
        _ = await sampler.sampleOnce()
        clock.advance(1)
        burn(user: 50, idle: 50)
        let s = await sampler.sampleOnce()
        #expect(s.cpu.total == .measured(0.25))          // core 0 at 50%, core 1 idle
        #expect(s.cpu.cores[0].usage == .measured(0.5))
        #expect(s.cpu.loadAverage == [1.5, 1.2, 1.0])
        #expect(s.sequence == 2)
    }

    @Test func ratesUseTheClockNotTheNominalInterval() async {
        let sampler = makeSampler()       // nominal interval is 1 s
        _ = await sampler.sampleOnce()
        clock.advance(2)
        received.value += 2_000
        let s = await sampler.sampleOnce()
        #expect(s.network.downBytesPerSecond == .measured(1_000))
    }

    @Test func aLongGapDropsTheBaselineForOneTick() async {
        let sampler = makeSampler()
        _ = await sampler.sampleOnce()
        clock.advance(60)
        burn(user: 100, idle: 100)
        received.value += 60_000
        let afterGap = await sampler.sampleOnce()
        #expect(!afterGap.cpu.total.isAvailable)
        #expect(!afterGap.network.downBytesPerSecond.isAvailable)
        clock.advance(1)
        burn(user: 10, idle: 30)
        received.value += 500
        let next = await sampler.sampleOnce()
        #expect(next.cpu.total == .measured(0.125))
        #expect(next.network.downBytesPerSecond == .measured(500))
    }

    @Test func aFailingSourceIsUnavailableWithItsReason() async {
        let sampler = makeSampler()
        let s = await sampler.sampleOnce()
        #expect(s.memory.usedBytes.reason == "host_statistics64 failed")
        #expect(s.memory.totalBytes == testMachine.memoryBytes)
        #expect(!s.gpu.utilization.isAvailable)
        #expect(!s.battery.chargeFraction.isAvailable)
        #expect(!s.thermal.cpuTemperatureCelsius.isAvailable)
        #expect(s.disk.volumes.isEmpty)
    }

    @Test func historyIsBoundedAndEndsAtTheLatestValue() async {
        let sampler = makeSampler()
        var last: Snapshot?
        for _ in 0..<(VitalsHistory.capacity + 20) {
            clock.advance(1)
            burn(user: 20, idle: 80)
            last = await sampler.sampleOnce()
        }
        let h = await sampler.history()
        #expect(h.cpuTotal.count == VitalsHistory.capacity)
        #expect(h.cores.count == 2)
        #expect(h.cores[0].count == VitalsHistory.capacity)
        #expect(h.cpuTotal.last == .some(last?.cpu.total.value))
        #expect(h.cpuTotal.last == .some(0.1))
    }

    /// The swap series once held Double(bitPattern:) of the byte count (1.7e-314 for 3.5 GB).
    @Test func swapHistoryHoldsBytes() async throws {
        var sources = EngineSources(machine: testMachine)
        sources.memory = StubMemory(swapUsed: 3_488_677_888)
        let sampler = Sampler(sources: sources, clock: clock)
        await sampler.sampleOnce([.vitals])
        let h = await sampler.history()
        #expect(h.swapUsedBytes.last == .some(3_488_677_888))
    }

    @Test func attributionAndSelfCostNeedTwoSweeps() async throws {
        let me: Int32 = 4_242
        let procs = Scripted([proc(me, name: "sightglass", path: "/opt/sightglass", cpu: 1_000_000_000, mem: 40 << 20)])
        let wall = Scripted<UInt64>(50_000_000)
        let sampler = makeSampler(processes: StubProcesses(processes: procs, wallClock: wall), selfPid: me)
        let first = await sampler.sampleOnce()
        #expect(first.attribution == nil)
        #expect(!first.selfCost.cpu.isAvailable)
        #expect(first.selfCost.footprintBytes == .measured(40 << 20))

        clock.advance(2)
        wall.value += 2_000_000
        burn(user: 100, idle: 100)
        var p = procs.value
        p[0].cpuTimeNanoseconds += 20_000_000      // 20 ms over 2 s = 1% of one core
        procs.value = p
        let second = await sampler.sampleOnce()
        let attribution = try #require(second.attribution)
        #expect(attribution.owners.count == 1)
        #expect(attribution.owners[0].cpu == .measured(0.01))
        #expect(attribution.unreadableProcessCount == 2)
        #expect(second.selfCost.cpu == .measured(0.01))
        // One of two cores was 50% busy for the window: 0.5 busy cores. 0.01 / 0.5 = 2% attributed.
        #expect(attribution.attributedCPUFraction == .measured(0.02))
        // The busy cores of the same window are carried with the rows, and rows plus the
        // remainder add up to them (audit D1).
        #expect(attribution.busyCores == .measured(0.5))
        let remainder = try #require(attribution.remainder?.cpu.value)
        let rows = attribution.owners.compactMap(\.cpu.value).reduce(0, +)
        #expect(abs(rows + remainder - 0.5) < 1e-12)
        // The window is placed in wall-clock time, so a reader can line it up with its own reads.
        let start = try #require(attribution.windowStart), end = try #require(attribution.windowEnd)
        #expect(end >= start)
        #expect(first.attribution?.windowStart == nil)
    }

    /// A tick read that fails once drops the baseline: the sweep after it has no busy cores
    /// rather than the busy cores of two windows next to rows of one.
    @Test func aFailedTickReadStartsANewBusyCoresWindow() async {
        struct FlakyCPU: CPUSource {
            let ticks: Scripted<[CoreTicks]>
            let failing: Scripted<Bool>
            var coreKinds: [CoreKind] { [.performance, .efficiency] }
            func readCoreTicks() throws -> [CoreTicks] {
                if failing.value { throw SourceError("host_processor_info failed") }
                return ticks.value
            }
            func loadAverage() -> [Double] { [1.5, 1.2, 1.0] }
        }
        let failing = Scripted(false)
        let procs = Scripted([proc(4_242, name: "sightglass", path: "/opt/sightglass", cpu: 1_000_000_000, mem: 40 << 20)])
        let wall = Scripted<UInt64>(50_000_000)
        var sources = EngineSources(machine: testMachine)
        sources.cpu = FlakyCPU(ticks: ticks, failing: failing)
        sources.processes = StubProcesses(processes: procs, wallClock: wall)
        let sampler = Sampler(sources: sources, clock: clock, plan: .default)
        func sweep(user: UInt64, idle: UInt64) async -> Attribution? {
            clock.advance(2)
            wall.value += 2_000_000
            burn(user: user, idle: idle)
            return await sampler.sampleOnce(feeds: [.processes]).attribution
        }
        _ = await sampler.sampleOnce(feeds: [.processes])
        let steady = await sweep(user: 100, idle: 100)
        #expect(steady?.busyCores == .measured(0.5))

        failing.value = true
        let failed = await sweep(user: 100, idle: 100)
        #expect(failed != nil && failed?.busyCores.isAvailable == false)

        failing.value = false
        // With the old baseline kept, this read 0.375: 150 busy ticks of 400 over two windows.
        let after = await sweep(user: 50, idle: 150)
        #expect(after != nil && after?.busyCores.isAvailable == false)
        #expect(after?.windowStart == nil)
        let next = await sweep(user: 100, idle: 100)
        #expect(next?.busyCores == .measured(0.5))
    }

    @Test func streamDeliversIncreasingSnapshots() async {
        var plan = SamplingPlan.default
        plan.vitalsInterval = 0.02
        var sources = EngineSources(machine: testMachine)
        sources.cpu = StubCPU(ticks: ticks)
        let sampler = Sampler(sources: sources, clock: SystemClock(), plan: plan)
        let stream = await sampler.snapshots()
        await sampler.start()
        var sequences: [UInt64] = []
        for await snapshot in stream {
            sequences.append(snapshot.sequence)
            if sequences.count == 3 { break }
        }
        await sampler.stop()
        #expect(sequences.count == 3)
        #expect(sequences == sequences.sorted())
        #expect(Set(sequences).count == 3)
    }
}

@Suite struct SamplingPlanTests {
    let plan = SamplingPlan.default
    let t0 = MonotonicTime(nanoseconds: 5_000_000_000)
    var all: [Feed: MonotonicTime] { Dictionary(uniqueKeysWithValues: Feed.allCases.map { ($0, t0) }) }

    @Test func everythingIsDueAtTheStart() {
        #expect(plan.due(now: t0, lastRead: [:]) == Set(Feed.allCases))
    }

    @Test func feedsComeDueAtTheirOwnIntervals() {
        #expect(plan.due(now: t0.advanced(bySeconds: 0.5), lastRead: all) == [])
        #expect(plan.due(now: t0.advanced(bySeconds: 1), lastRead: all) == Feed.vitals)
        #expect(plan.due(now: t0.advanced(bySeconds: 5), lastRead: all) == Feed.vitals.union([.processes, .sensors, .battery]))
        #expect(plan.due(now: t0.advanced(bySeconds: 30), lastRead: all) == Set(Feed.allCases))
    }

    /// Timers fire late, never early: the fastest feed is not read ahead of time.
    @Test func theFastestFeedIsNeverReadEarly() {
        #expect(plan.due(now: t0.advanced(bySeconds: 0.97), lastRead: all) == [])
        #expect(plan.due(now: t0.advanced(bySeconds: 0.985), lastRead: all) == Feed.vitals)
    }

    /// A slow feed due before the next wake-up is read on this one.
    @Test func slowFeedsRideOnTheFastWakeUps() {
        let p = SamplingPlan(intervals: [.cpu: 2, .gpu: 10], timerTolerance: 0.25)
        let last: [Feed: MonotonicTime] = [.cpu: t0.advanced(bySeconds: 8), .gpu: t0.advanced(bySeconds: 0.5)]
        // At 10 s the GPU is 0.5 s short of its 10 s; the next wake-up would be 2 s away.
        #expect(p.due(now: t0.advanced(bySeconds: 10), lastRead: last) == [.cpu, .gpu])
    }

    @Test func nextDeadlineIsTheEarliestFeed() {
        var last = all
        for feed in Feed.vitals { last[feed] = t0.advanced(bySeconds: 4) }
        #expect(plan.nextDeadline(lastRead: last) == t0.advanced(bySeconds: 5))
        #expect(SamplingPlan(intervals: [:]).nextDeadline(lastRead: [:]) == nil)
    }
}
