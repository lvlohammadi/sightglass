import MachO
import Foundation
import Synchronization
import Testing
@testable import SightglassEngine

/// M2P: the policy is a pure function of mode, power state and what is on screen.
@Suite struct PerformancePolicyTests {
    let menuBar = Demand(menuBar: [.cpu, .memory, .network], menuBarRefresh: 2)

    @Test func efficientReadsOnlyTheMenuBarQuickly() {
        let plan = PerformancePolicy.plan(mode: .efficient, power: .normal, demand: menuBar)
        #expect(plan.interval(.cpu) == 2 && plan.interval(.memory) == 2 && plan.interval(.network) == 2)
        #expect(plan.interval(.gpu) == 10 && plan.interval(.diskIO) == 10)
        #expect(plan.interval(.sensors) == 30 && plan.interval(.battery) == 30)
        #expect(plan.interval(.processes) == 30)
        #expect(plan.interval(.diskSpace) == 120)
        #expect(!plan.includeThreads)
        #expect(plan.fastest == 2)
    }

    @Test func anOpenPanelGetsFullRateForItsFeedsOnly() {
        var demand = menuBar
        demand.visible = [.cpu, .processes]
        demand.showsThreads = true
        let plan = PerformancePolicy.plan(mode: .efficient, power: .normal, demand: demand)
        #expect(plan.interval(.cpu) == 1)
        #expect(plan.interval(.processes) == 2)
        #expect(plan.includeThreads)
        #expect(plan.interval(.gpu) == 10)       // not shown: still quiet
        #expect(plan.interval(.sensors) == 30)
    }

    @Test func constrainedPowerStepsOneModeTowardEfficient() {
        let battery = PowerConditions(onBattery: true)
        #expect(PerformancePolicy.effectiveMode(.detailed, power: battery) == .balanced)
        #expect(PerformancePolicy.effectiveMode(.balanced, power: PowerConditions(lowPowerMode: true)) == .efficient)
        #expect(PerformancePolicy.effectiveMode(.efficient, power: PowerConditions(thermalPressure: true)) == .efficient)
        #expect(PerformancePolicy.effectiveMode(.detailed, power: .normal) == .detailed)
        // Several conditions together still move one step.
        let all = PowerConditions(onBattery: true, lowPowerMode: true, thermalPressure: true)
        #expect(PerformancePolicy.effectiveMode(.detailed, power: all) == .balanced)
        #expect(PerformancePolicy.plan(mode: .detailed, power: battery, demand: menuBar)
                == PerformancePolicy.plan(mode: .balanced, power: .normal, demand: menuBar))
    }

    @Test func slowReadingsInTheMenuBarAreCapped() {
        let demand = Demand(menuBar: [.sensors, .battery, .diskSpace], menuBarRefresh: 1)
        let plan = PerformancePolicy.plan(mode: .efficient, power: .normal, demand: demand)
        #expect(plan.interval(.sensors) == 5)
        #expect(plan.interval(.battery) == 5)
        #expect(plan.interval(.diskSpace) == 30)
    }

    /// Over every mode, power state and on-screen combination: the more detailed mode is never
    /// slower, a visible feed is never slower than live, and a menu bar feed never slower than
    /// its refresh or the quiet rate.
    @Test func invariantsHoldForEveryInput() {
        var rng = SplitMix64(seed: 0x2A5)
        let feeds = Feed.allCases
        for _ in 0..<500 {
            let pick = { (rng: inout SplitMix64) -> Set<Feed> in Set(feeds.filter { _ in rng.next() % 3 == 0 }) }
            let demand = Demand(menuBar: pick(&rng), menuBarRefresh: [1.0, 2, 5][Int(rng.next() % 3)],
                                visible: pick(&rng), showsThreads: rng.next() % 2 == 0)
            let power = PowerConditions(onBattery: rng.next() % 4 == 0, lowPowerMode: rng.next() % 4 == 0,
                                        thermalPressure: rng.next() % 8 == 0)
            let plans = PerformanceMode.allCases.map { PerformancePolicy.plan(mode: $0, power: power, demand: demand) }
            for feed in feeds {
                let e = plans[0].interval(feed)!, b = plans[1].interval(feed)!, d = plans[2].interval(feed)!
                #expect(d <= b && b <= e)
                if demand.visible.contains(feed) { #expect(e <= PerformancePolicy.live[feed]!) }
                if demand.menuBar.contains(feed) {
                    #expect(e <= max(PerformancePolicy.menuBarInterval(feed, refresh: demand.menuBarRefresh), 1))
                }
            }
            #expect(plans.allSatisfy { $0.includeThreads == demand.showsThreads })
        }
    }
}

/// A source of each kind that counts its reads.
final class CountingSources: Sendable {
    let counts = Mutex<[String: Int]>([:])
    func hit(_ name: String) { counts.withLock { $0[name, default: 0] += 1 } }
    func count(_ name: String) -> Int { counts.withLock { $0[name] ?? 0 } }

    struct CPU: CPUSource {
        let c: CountingSources
        var coreKinds: [CoreKind] { [.performance] }
        func readCoreTicks() throws -> [CoreTicks] { c.hit("cpu"); return [CoreTicks(user: 1, system: 1, idle: 1, nice: 0)] }
        func loadAverage() -> [Double] { [] }
    }
    struct Memory: MemorySource { let c: CountingSources; func readMemory() throws -> MemoryCounters { c.hit("memory"); return MemoryCalculatorTests.counters() } }
    struct Network: NetworkSource { let c: CountingSources; func readInterfaces() throws -> [InterfaceCounters] { c.hit("network"); return [] } }
    struct GPU: GPUSource { let c: CountingSources; func readGPU() -> GPUVitals { c.hit("gpu"); return .unavailable("stub") } }
    struct DiskIO: DiskIOSource { let c: CountingSources; func readDiskIO() throws -> DiskIOSnapshot { c.hit("diskIO"); return [:] } }
    struct Space: DiskSpaceSource { let c: CountingSources; func readVolumes() -> [VolumeSpace] { c.hit("diskSpace"); return [] } }
    struct Battery: BatterySource { let c: CountingSources; func readBattery() -> BatteryVitals { c.hit("battery"); return .unavailable("stub") } }
    struct Thermal: ThermalSource { let c: CountingSources; func readThermal() -> ThermalVitals { c.hit("sensors"); return .unavailable("stub") } }

    func engineSources() -> EngineSources {
        var s = EngineSources(machine: testMachine)
        s.cpu = CPU(c: self); s.memory = Memory(c: self); s.network = Network(c: self); s.gpu = GPU(c: self)
        s.diskIO = DiskIO(c: self); s.diskSpace = Space(c: self); s.battery = Battery(c: self); s.thermal = Thermal(c: self)
        return s
    }
}

/// M2P: no feed is read more often than the plan needs, and nothing the plan leaves out is
/// read at all; the engine wakes only as often as its fastest feed.
@Suite struct SamplerReadsOnlyWhatIsNeededTests {
    /// Runs the sampler's own scheduling for `seconds` of simulated time.
    func run(_ plan: SamplingPlan, seconds: Double) async -> (CountingSources, Sampler) {
        let counting = CountingSources()
        let clock = ManualClock()
        let sampler = Sampler(sources: counting.engineSources(), clock: clock, plan: plan)
        var elapsed = 0.0
        while elapsed < seconds {
            let (delay, _) = await sampler.tick()
            clock.advance(delay); elapsed += delay
        }
        return (counting, sampler)
    }

    @Test func efficientMenuBarOnly() async {
        let plan = PerformancePolicy.plan(mode: .efficient, power: .normal,
                                          demand: Demand(menuBar: [.cpu, .memory, .network], menuBarRefresh: 2))
        let (c, sampler) = await run(plan, seconds: 120)
        // 120 s: every 2 s for the menu bar, every 10 s, 30 s and 120 s for the rest (+1 for the first read).
        #expect((60...61).contains(c.count("cpu")))
        #expect((60...61).contains(c.count("memory")))
        #expect((12...13).contains(c.count("gpu")))
        #expect((12...13).contains(c.count("diskIO")))
        #expect((4...5).contains(c.count("sensors")))
        #expect((4...5).contains(c.count("battery")))
        #expect((1...2).contains(c.count("diskSpace")))
        // Slow feeds ride on the menu bar's wake-ups: no extra wake-ups for them.
        #expect(await sampler.wakeUps <= 61)
    }

    @Test func aFeedLeftOutOfThePlanIsNeverRead() async {
        var plan = PerformancePolicy.plan(mode: .efficient, power: .normal, demand: Demand(menuBar: [.cpu], menuBarRefresh: 2))
        plan.intervals[.gpu] = nil
        plan.intervals[.sensors] = nil
        let (c, _) = await run(plan, seconds: 60)
        #expect(c.count("gpu") == 0)
        #expect(c.count("sensors") == 0)
        #expect(c.count("cpu") >= 30)
    }

    /// Each feed's window is stated in wall-clock time: rates run from the previous read to this one.
    @Test func snapshotsStateEachFeedsWindow() async throws {
        let counting = CountingSources()
        let sampler = Sampler(sources: counting.engineSources(), clock: ManualClock(), plan: SamplingPlan(intervals: [.cpu: 1, .gpu: 1]))
        let first = await sampler.sampleOnce(feeds: [.cpu, .gpu])
        let a = try #require(first.windows[.cpu])
        #expect(a.start == nil)
        #expect(first.windows[.network] == nil)            // not read: not stated
        let second = await sampler.sampleOnce(feeds: [.cpu])
        let b = try #require(second.windows[.cpu])
        #expect(b.start == a.end)
        #expect(b.end >= a.end)
        #expect(second.windows[.gpu] == first.windows[.gpu])   // GPU not read again: its window stands
        // In JSON the windows are keyed by feed name, with microsecond dates.
        let json = String(decoding: try JSONOutput.encoder().encode(second), as: UTF8.self)
        #expect(json.contains("\"windows\" : {"))
        #expect(json.contains("\"cpu\" : {"))
    }

    /// A rate divides by the time between its own two reads, not between two wake-ups: what was
    /// read before it in a wake-up must not shift its window. (At 47 MB/s a few milliseconds
    /// of difference were 1 to 4% of the figure.)
    @Test func ratesUseTheTimeOfTheirOwnReads() async {
        /// Each reading of the clock is 100 ms after the previous one.
        final class TickingClock: EngineClock, @unchecked Sendable {
            private let time = Mutex<UInt64>(1_000_000_000)
            func now() -> MonotonicTime { MonotonicTime(nanoseconds: time.withLock { $0 += 100_000_000; return $0 }) }
        }
        let received = Scripted<UInt64>(0)
        var sources = EngineSources(machine: testMachine)
        sources.cpu = StubCPU(ticks: Scripted([CoreTicks(user: 0, system: 0, idle: 0, nice: 0), CoreTicks(user: 0, system: 0, idle: 0, nice: 0)]))
        sources.network = StubNetwork(received: received)
        let sampler = Sampler(sources: sources, clock: TickingClock(), plan: SamplingPlan(intervals: [.cpu: 1, .network: 1]))
        await sampler.sampleOnce(feeds: [.cpu, .network])   // clock reads: wake-up, cpu, network
        received.value = 1_000
        let s = await sampler.sampleOnce(feeds: [.network])  // clock reads: wake-up, network
        // Network reads were 2 clock reads (0.2 s) apart; the wake-ups were 3 (0.3 s) apart.
        #expect(s.network.downBytesPerSecond.value.map { abs($0 - 5_000) < 1e-6 } == true)
    }

    @Test func anEmptyPlanReadsNothingAndSleepsLong() async {
        let (c, sampler) = await run(SamplingPlan(intervals: [:]), seconds: 600)
        #expect(c.counts.withLock { $0.isEmpty })
        #expect(await sampler.wakeUps == 0)
    }

    /// History stays on a one-second grid when feeds are read every 10 s, and says how coarse.
    @Test func coarseReadsFillTheGridAndSaySo() async {
        let plan = SamplingPlan(intervals: [.cpu: 10, .memory: 10])
        let counting = CountingSources()
        let clock = ManualClock()
        let sampler = Sampler(sources: counting.engineSources(), clock: clock, plan: plan)
        await sampler.sampleOnce(feeds: [.cpu, .memory])
        clock.advance(10)
        await sampler.sampleOnce(feeds: [.cpu, .memory])
        let h = await sampler.history()
        // One point for the first read, then ten for the ten seconds the second read covers.
        #expect(h.times.count == 11)
        #expect(h.times.count == h.cpuTotal.count)
        #expect(h.resolution[.cpu]?.last == 10)
        #expect(h.coarse(.cpu, lastPoints: 60)?.step == 10)
        // A long silence is a gap, not a run of repeated values.
        clock.advance(600)
        await sampler.sampleOnce(feeds: [.cpu, .memory])
        let g = await sampler.history()
        #expect(g.times.count == 13)
        #expect(g.cpuTotal[11] == nil)
    }
}

/// True when the Thread Sanitizer runtime is loaded in this test process (`swift test --sanitize=thread`).
let threadSanitizerLoaded: Bool = (0..<_dyld_image_count()).contains { index in
    _dyld_get_image_name(index).map { String(cString: $0).contains("libclang_rt.tsan") } ?? false
}

/// M2P budget: the engine's own CPU time for one simulated minute of each mode, with this
/// Mac's real sources and the menu bar showing CPU, memory and network. Thread CPU time, so
/// other tests running at the same time do not change it.
@Suite(.serialized, .disabled(if: threadSanitizerLoaded, "CPU budgets do not apply under Thread Sanitizer's instrumentation"))
struct TickBudgetTests {
    static let budgets: [PerformanceMode: Double] = [.efficient: 0.120, .balanced: 0.400, .detailed: 0.800]

    @Test(arguments: PerformanceMode.allCases)
    func oneMinuteFitsTheBudget(mode: PerformanceMode) async {
        let plan = PerformancePolicy.plan(mode: mode, power: .normal,
                                          demand: Demand(menuBar: [.cpu, .memory, .network], menuBarRefresh: 2))
        let clock = ManualClock()
        let sampler = Sampler(sources: .system(), clock: clock, plan: plan)
        // Warm-up: the first process sweep classifies every process once.
        _ = await sampler.tick()
        let start = await sampler.cpuNanoseconds
        var elapsed = 0.0
        while elapsed < 60 {
            let (delay, _) = await sampler.tick()
            clock.advance(delay); elapsed += delay
        }
        let seconds = Double(await sampler.cpuNanoseconds - start) / 1e9
        let reads = await sampler.readCounts
        print("engine \(mode): \(Int(seconds * 1000)) ms CPU per simulated minute; reads \(reads.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \($0.value)" }.joined(separator: ", "))")
        #expect(seconds <= Self.budgets[mode]!, "\(mode): \(Int(seconds * 1000)) ms of engine CPU per minute")
    }
}

/// The CPU panel showed "777 · 6" threads: counts read long ago, or never, were summed. The
/// first sweep after threads are wanted again reads every process.
@Suite struct ThreadCountTests {
    final class RecordingProcesses: ProcessSource, @unchecked Sendable {
        let calls = Mutex<[Bool]>([])
        func sweep(includeThreads: Bool) -> ProcessSweep {
            calls.withLock { $0.append(includeThreads) }
            return ProcessSweep(processes: [], totalCount: 0, unreadableCount: 0, takenAtMicroseconds: 0)
        }
        func counters(for pid: Int32) -> ProcessCounters? { nil }
    }

    @Test func threadsAreReadOnTheFirstSweepAfterTheyAreWantedAgain() async {
        let source = RecordingProcesses()
        var sources = EngineSources(machine: testMachine)
        sources.processes = source
        let withThreads = SamplingPlan(intervals: [.processes: 2], includeThreads: true)
        let without = SamplingPlan(intervals: [.processes: 30], includeThreads: false)
        let sampler = Sampler(sources: sources, clock: ManualClock(), plan: withThreads)
        for _ in 0..<4 { await sampler.sampleOnce(feeds: [.processes]) }   // reads on sweeps 1 and 4
        await sampler.setPlan(without)
        for _ in 0..<3 { await sampler.sampleOnce(feeds: [.processes]) }  // sweeps 5 to 7
        await sampler.setPlan(withThreads)
        await sampler.sampleOnce(feeds: [.processes])                     // sweep 8: not a third sweep, must still read
        #expect(source.calls.withLock { $0 } == [true, false, false, true, false, false, false, true])
    }

    @Test func oneShotSamplingReadsThreadsByDefault() {
        #expect(SamplingPlan.default.includeThreads)
    }
}
