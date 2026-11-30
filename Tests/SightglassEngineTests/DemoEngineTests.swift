import Foundation
import Testing
@testable import SightglassEngine

@Suite struct DemoEngineTests {
    /// A sampler on a frozen demo clock, after `seconds` one-second steps.
    private func prefilled(_ seconds: Int = 30) async -> (Sampler, Snapshot) {
        let clock = DemoClock(followsRealTime: false)
        let sampler = Sampler(sources: DemoEngine.sources(clock: clock), clock: clock)
        await sampler.prefill(seconds: seconds, clock: clock)
        let snapshot = await sampler.latest
        return (sampler, try! #require(snapshot))
    }

    @Test func sameClockTimesGiveTheSameReadings() async {
        let (_, a) = await prefilled()
        let (_, b) = await prefilled()
        #expect(a.cpu == b.cpu)
        #expect(a.memory == b.memory)
        #expect(a.network == b.network)
        #expect(a.gpu == b.gpu)
        #expect(a.disk == b.disk)
        #expect(a.battery == b.battery)
        #expect(a.thermal == b.thermal)
        #expect(a.attribution?.owners == b.attribution?.owners)
        #expect(a.attribution?.remainder == b.attribution?.remainder)
    }

    @Test func countersOnlyGrow() throws {
        let clock = DemoClock(followsRealTime: false)
        let sources = DemoEngine.sources(clock: clock)
        let cpu = try #require(sources.cpu), processes = try #require(sources.processes)
        var ticks = try cpu.readCoreTicks(), sweep = processes.sweep()
        for _ in 0..<600 {
            clock.advance(seconds: 0.37)
            let nextTicks = try cpu.readCoreTicks(), nextSweep = processes.sweep()
            for (a, b) in zip(ticks, nextTicks) {
                #expect(b.user >= a.user && b.system >= a.system && b.idle >= a.idle)
            }
            for (a, b) in zip(sweep.processes, nextSweep.processes) {
                #expect(b.cpuTimeNanoseconds >= a.cpuTimeNanoseconds && b.energyNanojoules >= a.energyNanojoules)
                #expect(b.diskBytesRead >= a.diskBytesRead && b.diskBytesWritten >= a.diskBytesWritten)
            }
            ticks = nextTicks; sweep = nextSweep
        }
    }

    @Test func ratesAreInTheIntendedRanges() async throws {
        let (_, s) = await prefilled(180)
        let cpu = try #require(s.cpu.total.value)
        #expect((0.22...0.48).contains(cpu))
        #expect(s.cpu.cores.count == 11)
        #expect(s.cpu.cores.allSatisfy { ($0.usage.value ?? -1) >= 0 && ($0.usage.value ?? 2) <= 1 })
        #expect((0.62...0.78).contains(try #require(s.memory.usedFraction.value)))
        #expect(s.memory.pressure.value == .normal)
        #expect((100_000...4_000_000).contains(try #require(s.network.downBytesPerSecond.value)))
        #expect((10_000...500_000).contains(try #require(s.network.upBytesPerSecond.value)))
        #expect((0.08...0.32).contains(try #require(s.gpu.utilization.value)))
        #expect((8...16).contains(try #require(s.battery.systemPowerWatts.value)))
        #expect((50...61).contains(try #require(s.thermal.cpuTemperatureCelsius.value)))
        #expect(s.disk.bootVolume?.name == "Macintosh HD")
        #expect((100_000...20_000_000).contains(try #require(s.disk.readBytesPerSecond.value)))
    }

    @Test func totalStaysInItsBandForAnHour() {
        let world = DemoWorld(clock: DemoClock(followsRealTime: false))
        for step in 0..<720 {
            let share = world.busyCores(DemoClock.defaultOrigin + Double(step) * 5) / 11
            #expect((0.22...0.48).contains(share))
        }
    }

    @Test func ownersAreBelievable() async throws {
        let (_, s) = await prefilled(60)
        let attribution = try #require(s.attribution)
        let owners = attribution.owners
        #expect(owners.contains { $0.owner.id.kind == .app && $0.owner.name == "Safari" })
        #expect(owners.contains { $0.owner.id.kind == .app && $0.owner.name == "Xcode" })
        #expect(owners.contains { $0.owner.id.kind == .agentSession && $0.owner.id.key == "claude-code" && $0.sessionCount == 1 })
        #expect(owners.contains { $0.owner.id.kind == .agentSession && $0.owner.id.key == "codex" })
        #expect(owners.contains { $0.owner.id.kind == .containerRuntime && $0.owner.id.key == "docker" && $0.processCount == 4 })
        #expect(owners.contains { $0.owner.id.kind == .modelServer && $0.owner.id.key == "ollama" })
        #expect(owners.contains { $0.owner.id.kind == .system })

        // Led by Xcode, Safari or an agent, and nobody far above one core.
        let leaders = owners.prefix(3).map(\.owner.name)
        #expect(leaders.allSatisfy { ["Xcode", "Safari", "Claude Code"].contains($0) })
        #expect(owners.allSatisfy { ($0.cpu.value ?? 0) <= 1.25 })

        // Rows plus the remainder add up to the busy cores the CPU counters measured.
        let busy = try #require(attribution.busyCores.value)
        let rows = owners.compactMap(\.cpu.value).reduce(0, +)
        let remainder = try #require(attribution.remainder?.cpu.value)
        #expect(abs(rows + remainder - busy) < 0.02)
        #expect((0.3...0.8).contains(remainder))
        #expect(attribution.remainder?.memoryBytes.value != nil)
        #expect(attribution.unreadableProcessCount == 152)
    }

    @Test func nothingTheUIShowsIsADash() async throws {
        let (_, s) = await prefilled(10)
        #expect(s.cpu.total.value != nil && s.cpu.user.value != nil && s.cpu.system.value != nil)
        #expect(s.cpu.performanceAverage.value != nil && s.cpu.efficiencyAverage.value != nil)
        #expect(s.cpu.loadAverage.count == 3)
        #expect(s.memory.usedBytes.value != nil && s.memory.swapUsedBytes.value != nil && s.memory.compressedBytes.value != nil)
        #expect(s.memory.swapGrowthBytesPerSecond.value != nil && s.memory.pageinsPerSecond.value != nil)
        #expect(s.network.downBytesPerSecond.value != nil && s.network.upBytesPerSecond.value != nil)
        #expect(s.network.primaryDisplayName == "Wi-Fi")
        #expect(s.network.tunnel.value?.active == false)
        #expect(s.gpu.utilization.value != nil && s.gpu.memoryInUseBytes.value != nil)
        #expect(s.battery.isPresent && s.battery.chargeFraction.value != nil && s.battery.systemPowerWatts.value != nil)
        #expect(s.thermal.cpuTemperatureCelsius.value != nil && s.thermal.gpuTemperatureCelsius.value != nil)
        #expect(s.thermal.fans.value?.isEmpty == false && s.thermal.pressure.value == .nominal)
        #expect(!s.disk.volumes.isEmpty && s.disk.writeBytesPerSecond.value != nil)
        #expect(s.selfCost.cpu.value != nil && s.selfCost.energyWatts.value != nil)
        #expect(s.machine.chip == "Apple M3 Pro" && s.machine.coreCount == 11)
    }

    @Test func historyIsPrefilled() async {
        let (sampler, _) = await prefilled(180)
        let history = await sampler.history()
        #expect(history.cpuTotal.count >= 180)
        #expect(history.cpuTotal.suffix(170).allSatisfy { $0 != nil })
        #expect(history.networkDown.suffix(170).allSatisfy { $0 != nil })
    }
}
