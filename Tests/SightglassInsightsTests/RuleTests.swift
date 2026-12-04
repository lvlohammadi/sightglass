import Foundation
import Testing
import SightglassEngine
import SightglassHistory
@testable import SightglassInsights

let spotify = app("Spotify")
let finder = app("Finder")
let docker = app("Docker", kind: .containerRuntime)
let ollama = app("Ollama", kind: .modelServer)

/// Spotify at `rate` cores during the given minute ranges; Finder idles throughout so every
/// interval exists. Minute offsets are wall-clock minutes from `epoch`.
func cpuSynth(rate: Double, busy: [ClosedRange<Double>], span: Double, skip: [Range<Double>] = []) -> Synth {
    var s = Synth()
    s.owners(from: epoch, seconds: Int(span * 60)) { i in
        let m = Double(i) / 60
        if skip.contains(where: { $0.contains(m) }) { return [] }
        var list: [(Owner, [OwnerMeasure: Double])] = [(finder, [.cpuTime: 0.05])]
        if busy.contains(where: { m >= $0.lowerBound && m < $0.upperBound }) { list.append((spotify, [.cpuTime: rate])) }
        return list
    }
    s.series(from: epoch, seconds: Int(span * 60), every: 5) { i in
        let m = Double(i) / 60
        if skip.contains(where: { $0.contains(m) }) { return [] }
        let busyNow = busy.contains(where: { m >= $0.lowerBound && m < $0.upperBound })
        return [Synth.counter(.cpuTotal, rate: 0.05 + (busyNow ? rate : 0) + 0.4, seconds: 5)]
    }
    return s
}

@Suite struct SustainedCPUTests {
    @Test func justAboveTheShareFires() async throws {
        let result = try await run(.sustainedCPU, cpuSynth(rate: 0.81, busy: [0...15], span: 15), now: at(15))
        #expect(result.findings.count == 1)
        let f = try #require(result.findings.first)
        #expect(f.entity == .owner(spotify))
        #expect(abs((f.fact("average")?.value ?? 0) - 0.81) < 1e-6)
        #expect(f.fact("for")?.value == minutes(15))
        #expect(f.ongoing)
        #expect(f.status == .open(since: at(0)))
        #expect(f.summary == "Spotify used 81.0% of a core on average for at least 15 m (08:00–08:15).", "the run starts with recording")
        #expect(f.evidence.range == TimeRange(start: at(0), end: at(15)))
    }

    @Test func justBelowTheShareDoesNot() async throws {
        let result = try await run(.sustainedCPU, cpuSynth(rate: 0.79, busy: [0...30], span: 30), now: at(30))
        #expect(result.findings.isEmpty)
    }

    @Test func durationBoundary() async throws {
        let below = try await run(.sustainedCPU, cpuSynth(rate: 1.2, busy: [0...9], span: 20), now: at(20))
        #expect(below.findings.isEmpty)
        let above = try await run(.sustainedCPU, cpuSynth(rate: 1.2, busy: [0...10], span: 20), now: at(20))
        #expect(above.findings.count == 1)
        #expect(above.findings.first?.ongoing == false)
        #expect(above.findings.first?.status == .resolved(at: at(10)))
    }

    @Test func sleepGapSplitsTheRun() async throws {
        var s = cpuSynth(rate: 1.2, busy: [0...6, 36...42], span: 42, skip: [6..<36])
        s.gap(at(6), at(36), .sleep)
        let result = try await run(.sustainedCPU, s, now: at(42))
        #expect(result.findings.isEmpty, "6 + 6 minutes with a sleep between is not 12 sustained minutes")
        // Without the gap record a 30-minute hole still breaks the run.
        let noRecord = try await run(.sustainedCPU, cpuSynth(rate: 1.2, busy: [0...6, 36...42], span: 42, skip: [6..<36]), now: at(42))
        #expect(noRecord.findings.isEmpty)
    }

    @Test func clockChangeDoesNotBreakOrStretchTheRun() async throws {
        // 6 busy minutes, then the wall clock jumps forward an hour, then 6 more busy minutes.
        var s = cpuSynth(rate: 1.2, busy: [0...6, 66...72], span: 72, skip: [6..<66])
        s.gap(at(6), at(66), .clockChange)
        var t = InsightThresholds()
        t.lookback = 7_200
        let result = try await run(.sustainedCPU, s, now: at(72), thresholds: t)
        #expect(result.findings.count == 1)
        #expect(result.findings.first?.fact("for")?.value == minutes(12), "duration counts recorded time, not the jump")
    }

    @Test func bucketStillFillingIsCutAtNow() async throws {
        // Evaluated 15 s into minute 12: the last step counts 15 s, not a whole minute.
        let result = try await run(.sustainedCPU, cpuSynth(rate: 1.2, busy: [0...20], span: 20), now: at(12).addingTimeInterval(15))
        let f = try #require(result.findings.first)
        #expect(f.episode.end == at(12).addingTimeInterval(15))
        #expect(f.fact("for")?.value == minutes(12) + 15)
    }

    @Test func ownerThatExitsResolves() async throws {
        let result = try await run(.sustainedCPU, cpuSynth(rate: 0.95, busy: [0...15], span: 25), now: at(25))
        let f = try #require(result.findings.first)
        #expect(!f.ongoing)
        #expect(f.episode.end == at(15))
    }
}

@Suite struct MemoryPressureTests {
    func synth(level: Double, launch: Bool, growth: Double) -> Synth {
        var s = Synth()
        s.gauge(.memoryPressure, from: epoch, seconds: 1_800, every: 5) { i in (i >= 1_200 && i < 1_500) ? level : 0 }
        s.gauge(.memoryUsed, from: epoch, seconds: 1_800, every: 5) { _ in 14 * gib }
        s.owners(from: epoch, seconds: 1_800) { i in
            var list: [(Owner, [OwnerMeasure: Double])] = [(finder, [.memory: 1 * gib + (i >= 600 ? growth * min(1, Double(i - 600) / 600) : 0)])]
            if launch, i >= 1_020 { list.append((docker, [.memory: 0.6 * gib + 2.4 * gib * min(1, Double(i - 1_020) / 180)])) }
            return list
        }
        if launch { s.markers.append(Marker(time: at(17), kind: .launch, owner: docker, detail: "Docker launched")) }
        return s
    }

    @Test func onsetTiedToLaunchAndGrowth() async throws {
        let result = try await run(.memoryPressure, synth(level: 1, launch: true, growth: 0), now: at(30))
        let f = try #require(result.findings.first)
        #expect(f.severity == .warning)
        #expect(f.episode == TimeRange(start: at(20), end: at(25)))
        #expect(f.fact("Docker launched")?.value == at(17).timeIntervalSince1970)
        #expect((f.fact("Docker grew by")?.value ?? 0) > 1.5 * gib)
        #expect(f.summary.hasPrefix("Memory pressure reached warning at 08:20, for 5 m. In the 10 m before, Docker launched at 08:17; Docker grew by"))
        #expect(!f.ongoing)
    }

    @Test func growthBoundary() async throws {
        // Growth is measured between the first and last minute of the lead, so 600 MiB of growth
        // over it reads as about 540 MiB and 500 MiB as about 450 MiB, either side of 512 MiB.
        let below = try await run(.memoryPressure, synth(level: 1, launch: false, growth: 500 * mib), now: at(30))
        #expect(below.findings.first?.summary.contains("No launch or owner growth of 512 MB or more") == true)
        let above = try await run(.memoryPressure, synth(level: 1, launch: false, growth: 600 * mib), now: at(30))
        #expect(above.findings.first?.fact("Finder grew by") != nil)
    }

    @Test func criticalAndNone() async throws {
        let critical = try await run(.memoryPressure, synth(level: 2, launch: false, growth: 0), now: at(30))
        #expect(critical.findings.first?.severity == .critical)
        let none = try await run(.memoryPressure, synth(level: 0, launch: false, growth: 0), now: at(30))
        #expect(none.findings.isEmpty)
        let missing = try await run(.memoryPressure, Synth(), now: at(30))
        #expect(missing.notes.first?.rule == .memoryPressure)
    }

    @Test func shortPausesJoinOneEpisode() async throws {
        // Pressure 20–25, calm 2 minutes, 27–30, calm 7 minutes, 37–39: two episodes.
        var s = Synth()
        s.gauge(.memoryPressure, from: epoch, seconds: 2_700, every: 5) { i in
            let m = i / 60
            return (20..<25).contains(m) || (27..<30).contains(m) || (37..<39).contains(m) ? 1 : 0
        }
        let result = try await run(.memoryPressure, s, now: at(45))
        #expect(result.findings.map(\.episode) == [TimeRange(start: at(20), end: at(30)), TimeRange(start: at(37), end: at(39))])
        #expect(result.findings.first?.fact("for")?.value == minutes(8))
        #expect(result.findings.first?.summary.hasPrefix("Memory pressure reached warning at 08:20, for 8 m within 08:20–08:30.") == true)
    }

    @Test func smallLaunchIsNotNamed() async throws {
        var s = synth(level: 1, launch: false, growth: 0)
        let helper = app("AddressBookSourceSync")
        s.owners(from: at(18), seconds: 120, every: 5) { _ in [(helper, [.memory: 30 * mib])] }
        s.markers.append(Marker(time: at(18), kind: .launch, owner: helper))
        let f = try #require(try await run(.memoryPressure, s, now: at(30)).findings.first)
        #expect(f.fact("AddressBookSourceSync launched") == nil)
        #expect(f.summary.contains("No launch or owner growth"))
    }

    @Test func pressureFromTheFirstRecordedMinuteHasNoKnownOnset() async throws {
        // Recording starts 15 s before a minute ends: that thin first minute does not prove calm.
        var s = Synth()
        s.gauge(.memoryPressure, from: epoch.addingTimeInterval(45), seconds: 900, every: 5) { _ in 1 }
        let f = try #require(try await run(.memoryPressure, s, now: at(16)).findings.first)
        #expect(f.fact("since at least") != nil)
    }

    @Test func onsetBeforeTheRangeIsNotTied() async throws {
        var s = Synth()
        s.gauge(.memoryPressure, from: epoch, seconds: 600, every: 5) { _ in 1 }
        let f = try #require(try await run(.memoryPressure, s, now: at(10)).findings.first)
        #expect(f.fact("since at least") != nil)
        #expect(f.summary.contains("may have begun before recording"))
        #expect(f.ongoing)
    }
}

@Suite struct SwapGrowthTests {
    func synth(growth: Double, sleep: Bool = false) -> Synth {
        var s = Synth()
        s.gauge(.swapUsed, from: epoch, seconds: 2_400, every: 10) { i in
            if sleep, i >= 900, i < 1_200 { return nil }
            return 2 * gib + growth * min(1, max(0, Double(i - 600) / 1_200))
        }
        if sleep { s.gap(at(15), at(20)) }
        return s
    }

    @Test func boundary() async throws {
        let below = try await run(.swapGrowth, synth(growth: gib - 50 * mib), now: at(40))
        #expect(below.findings.isEmpty)
        let above = try await run(.swapGrowth, synth(growth: gib + 50 * mib), now: at(40))
        let f = try #require(above.findings.first)
        #expect(abs((f.fact("grew by")?.value ?? 0) - (gib + 50 * mib)) < 1)
        #expect(f.fact("from")?.value == 2 * gib)
        #expect(f.ongoing, "swap stayed at its highest through now")
    }

    @Test func swapIsALevelSoSleepDoesNotHideGrowth() async throws {
        let result = try await run(.swapGrowth, synth(growth: 1.5 * gib, sleep: true), now: at(40))
        #expect(result.findings.count == 1)
    }
}

@Suite struct LeakSuspectTests {
    func synth(to end: Double, sawtooth: Bool = false, exitAt: Int? = nil) -> Synth {
        var s = Synth()
        s.owners(from: epoch, seconds: 7_200, every: 30) { i in
            var list: [(Owner, [OwnerMeasure: Double])] = [(finder, [.memory: 0.5 * gib])]
            if exitAt.map({ i < $0 }) ?? true {
                let level = sawtooth ? (1 + Double((i / 600) % 2)) * gib : gib + (end - gib) * Double(i) / 7_200
                list.append((spotify, [.memory: level]))
            }
            return list
        }
        return s
    }

    @Test func steadyGrowthIsAnEstimate() async throws {
        let f = try #require(try await run(.leakSuspect, synth(to: 2 * gib), now: at(120)).findings.first)
        #expect(f.entity == .owner(spotify))
        #expect(f.isEstimate)
        #expect(f.fact("trend")?.estimated == true)
        #expect((f.fact("fit (R²)")?.value ?? 0) > 0.99)
        #expect(f.summary.hasSuffix("which suggests a leak."))
    }

    @Test func growthBoundary() async throws {
        #expect(try await run(.leakSuspect, synth(to: gib + 450 * mib), now: at(120)).findings.isEmpty)
        #expect(try await run(.leakSuspect, synth(to: gib + 650 * mib), now: at(120)).findings.count == 1)
    }

    @Test func macOSServicesAreNotAccused() async throws {
        var s = Synth()
        let services = app("macOS", kind: .system)
        s.owners(from: epoch, seconds: 7_200, every: 30) { i in [(services, [.memory: gib + gib * Double(i) / 7_200])] }
        #expect(try await run(.leakSuspect, s, now: at(120)).findings.isEmpty)
    }

    @Test func sawtoothIsNotALeak() async throws {
        #expect(try await run(.leakSuspect, synth(to: 2 * gib, sawtooth: true), now: at(120)).findings.isEmpty)
    }

    @Test func ownerThatExitsResolves() async throws {
        let f = try #require(try await run(.leakSuspect, synth(to: 2 * gib, exitAt: 5_400), now: at(120)).findings.first)
        #expect(!f.ongoing)
        #expect(f.episode.end == at(90))
    }
}

@Suite struct ThermalThrottlingTests {
    func synth(level: Double) -> Synth {
        var s = Synth()
        s.gauge(.thermalPressure, from: epoch, seconds: 1_200, every: 5) { i in (i >= 600 && i < 840) ? level : 0 }
        s.gauge(.cpuTemperature, from: epoch, seconds: 1_200, every: 5) { i in (i >= 600 && i < 840) ? 95 : 60 }
        s.owners(from: epoch, seconds: 1_200) { _ in [(docker, [.energy: 6, .cpuTime: 1.5]), (spotify, [.energy: 2, .cpuTime: 0.5])] }
        return s
    }

    @Test func throttlingNamesTopEnergyUsers() async throws {
        let f = try #require(try await run(.thermalThrottling, synth(level: 2), now: at(20)).findings.first)
        #expect(f.episode == TimeRange(start: at(10), end: at(14)))
        #expect(f.fact("hottest CPU")?.value == 95)
        #expect(abs((f.fact("Docker average power")?.value ?? 0) - 6) < 1e-6)
        #expect(f.summary.contains("top energy users: Docker 6.0 W, Spotify 2.0 W"))
        #expect(f.severity == .warning)
    }

    @Test func fairIsNotThrottling() async throws {
        #expect(try await run(.thermalThrottling, synth(level: 1), now: at(20)).findings.isEmpty)
        #expect(try await run(.thermalThrottling, synth(level: 3), now: at(20)).findings.first?.severity == .critical)
    }
}

@Suite struct BatteryDrainTests {
    func synth(from a: Double, to b: Double, sleepSplit: Bool = false) -> Synth {
        var s = Synth()
        if sleepSplit {
            s.gauge(.batteryCharge, from: epoch, seconds: 480, every: 10) { i in 0.80 - 0.03 * Double(i) / 480 }
            s.gauge(.batteryCharge, from: at(40), seconds: 480, every: 10) { i in 0.75 - 0.03 * Double(i) / 480 }
            s.gap(at(8), at(40))
            return s
        }
        s.gauge(.batteryCharge, from: epoch, seconds: 1_200, every: 10) { i in a + (b - a) * Double(i) / 1_200 }
        s.series(from: epoch, seconds: 1_200, every: 5) { _ in [Synth.counter(.systemEnergy, rate: 20, seconds: 5)] }
        s.owners(from: epoch, seconds: 1_200) { _ in [(docker, [.energy: 6]), (spotify, [.energy: 1])] }
        return s
    }

    @Test func boundary() async throws {
        #expect(try await run(.batteryDrain, synth(from: 0.80, to: 0.75), now: at(20)).findings.isEmpty)
        let f = try #require(try await run(.batteryDrain, synth(from: 0.80, to: 0.745), now: at(20)).findings.first)
        #expect(abs((f.fact("Docker share of system power")?.value ?? 0) - 0.3) < 1e-6)
        #expect(f.fact("Docker share of system power")?.estimated == true)
        #expect(f.summary.contains("Docker used the most energy, 6.0 W (30% of system power)."))
        #expect(f.ongoing)
    }

    @Test func chargingIsNotDrain() async throws {
        #expect(try await run(.batteryDrain, synth(from: 0.60, to: 0.80), now: at(20)).findings.isEmpty)
    }

    @Test func sleepSplitsDrainIntoShortPieces() async throws {
        #expect(try await run(.batteryDrain, synth(from: 0, to: 0, sleepSplit: true), now: at(48)).findings.isEmpty)
    }

    @Test func aFlatLeadInOnPowerIsNotDrainTime() async throws {
        // Fifty minutes at full charge on power, then 100% to 94% in ten minutes.
        var s = Synth()
        s.gauge(.batteryCharge, from: epoch, seconds: 3_000, every: 10) { _ in 1 }
        s.gauge(.batteryCharge, from: at(50), seconds: 600, every: 10) { i in 1 - 0.06 * Double(i) / 600 }
        let f = try #require(try await run(.batteryDrain, s, now: at(60)).findings.first)
        // The stretch starts with the last full minute, not with the first recorded one.
        #expect(f.episode.start == at(49))
        #expect(abs((f.fact("for")?.value ?? 0) - 660) < 1e-6)
        #expect((f.fact("rate")?.value ?? 0) < -0.2)
    }
}

@Suite struct DiskFillingTests {
    func synth(loss: Double) -> Synth {
        var s = Synth()
        s.gauge(InsightSeries.diskAvailable, from: epoch, seconds: 21_600, every: 60) { i in 100e9 - loss * Double(i) / 21_600 }
        return s
    }

    @Test func projectsTheFullDateAsAnEstimate() async throws {
        let f = try #require(try await run(.diskFilling, synth(loss: 10e9), now: at(360)).findings.first)
        let left = try #require(f.fact("time left"))
        #expect(left.estimated)
        #expect(abs(left.value - 2.25 * 86_400) < 3_600)
        #expect(f.fact("projected full")?.estimated == true)
        #expect(f.severity == .warning)
        #expect(f.isEstimate)
    }

    @Test func noDateFromLessThanThreeHours() async throws {
        var s = Synth()
        s.gauge(InsightSeries.diskAvailable, from: epoch, seconds: 7_200, every: 60) { i in 100e9 - 20e9 * Double(i) / 7_200 }
        let result = try await run(.diskFilling, s, now: at(120))
        #expect(result.findings.isEmpty)
        #expect(result.notes.first?.text == "Only 2 h of free-space history; 3 h are needed before a date is projected.")
    }

    @Test func lossBoundaryAndSteady() async throws {
        #expect(try await run(.diskFilling, synth(loss: 2.0e9), now: at(360)).findings.isEmpty)
        #expect(try await run(.diskFilling, synth(loss: 2.1e9), now: at(360)).findings.first?.severity == .info)
        #expect(try await run(.diskFilling, synth(loss: 0), now: at(360)).findings.isEmpty)
        #expect(try await run(.diskFilling, Synth(), now: at(360)).notes.first?.text.contains("free disk space") == true)
    }
}

@Suite struct NetworkDominanceTests {
    func synth(_ a: Double, _ b: Double) -> Synth {
        var s = Synth()
        s.owners(from: epoch, seconds: 3_600) { _ in [(spotify, [.networkIn: a]), (finder, [.networkIn: b])] }
        return s
    }

    @Test func shareBoundary() async throws {
        #expect(try await run(.networkDominance, synth(30_000, 14_000), now: at(60)).findings.isEmpty)
        let f = try #require(try await run(.networkDominance, synth(30_000, 12_000), now: at(60)).findings.first)
        #expect(abs((f.fact("share of per-owner traffic")?.value ?? 0) - 30.0 / 42) < 1e-9)
        #expect(f.fact("Spotify traffic")?.value == 108e6)
    }

    @Test func noPerOwnerTrafficIsANoteNotSilence() async throws {
        let result = try await run(.networkDominance, cpuSynth(rate: 0.1, busy: [], span: 60), now: at(60))
        #expect(result.findings.isEmpty)
        #expect(result.notes.first?.rule == .networkDominance)
    }
}

@Suite struct IdleCostTests {
    func synth(memory: Double, cpu: Double, seconds: Int = 1_860) -> Synth {
        var s = Synth()
        s.owners(from: epoch, seconds: seconds, worktrees: { _ in
            [WorktreeReading(path: "/repo/busy", repository: "repo", branch: "busy", values: [.cpuTime: OwnerValue(2_500_000_000)])]
        }) { _ in [(ollama, [.memory: memory, .cpuTime: cpu]), (finder, [.cpuTime: 0.05, .memory: 0.3 * gib])] }
        return s
    }

    @Test func idleModelServerHoldingMemory() async throws {
        let f = try #require(try await run(.idleCost, synth(memory: 2 * gib, cpu: 0.001), now: at(31)).findings.first)
        #expect(f.entity == .owner(ollama))
        #expect(f.fact("memory held")?.value == 2 * gib)
        #expect(f.summary == "Ollama (model server) holds 2 GB and used 0.1% of a core for the last 30 m.")
    }

    @Test func boundaries() async throws {
        #expect(try await run(.idleCost, synth(memory: 2 * gib, cpu: 0.011), now: at(31)).findings.isEmpty)
        #expect(try await run(.idleCost, synth(memory: 2 * gib, cpu: 0.009), now: at(31)).findings.count == 1)
        #expect(try await run(.idleCost, synth(memory: 500 * mib, cpu: 0), now: at(31)).findings.isEmpty)
    }

    @Test func ownerWithNoCPUByNameIsBoundedByOther() async throws {
        // Docker never has CPU above zero by name. With few owners "other" is empty, so its CPU
        // is at most zero and it is idle; behind twelve busy owners "other" is busy, so no claim.
        func synth(busyOwners: Int) -> Synth {
            var s = Synth()
            s.owners(from: epoch, seconds: 1_860) { _ in
                [(docker, [.memory: 2 * gib, .cpuTime: 0])] + (0..<busyOwners).map { (app("Busy \($0)"), [.cpuTime: 0.3]) }
            }
            return s
        }
        let quiet = try #require(try await run(.idleCost, synth(busyOwners: 2), now: at(31)).findings.first)
        #expect(quiet.fact("CPU at most")?.value == 0)
        #expect(quiet.summary.contains("used at most 0.0% of a core"))
        #expect(try await run(.idleCost, synth(busyOwners: 12), now: at(31)).findings.isEmpty)
    }

    @Test func tooLittleRecordedIsANote() async throws {
        let result = try await run(.idleCost, synth(memory: 2 * gib, cpu: 0, seconds: 1_200), now: at(31))
        #expect(result.findings.isEmpty)
        #expect(result.notes.first?.text.contains("too little") == true)
    }

    @Test func idleWorktreeHoldingDisk() async throws {
        let holdings = [
            DiskHolding(entity: .worktree(path: "/repo/idle", title: "repo / idle"), bytes: 5e9, measuredAt: at(30), worktreePath: "/repo/idle"),
            DiskHolding(entity: .worktree(path: "/repo/busy", title: "repo / busy"), bytes: 5e9, measuredAt: at(30), worktreePath: "/repo/busy"),
        ]
        let result = try await run(.idleCost, synth(memory: 0.1 * gib, cpu: 0), now: at(31), holdings: holdings)
        #expect(result.findings.map(\.entity.key) == ["worktree:/repo/idle"])
        #expect(result.findings.first?.fact("disk held")?.value == 5e9)
    }

    @Test func worktreeWithoutRecordedWorktreeCPUIsNotCalledIdle() async throws {
        // Owners were recorded, CPU per worktree was not: what ran in the worktree is unknown.
        var s = Synth()
        s.owners(from: epoch, seconds: 1_860) { _ in [(finder, [.cpuTime: 0.05, .memory: 0.3 * gib])] }
        let unknown = DiskHolding(entity: .worktree(path: "/repo/idle", title: "repo / idle"), bytes: 5e9, measuredAt: at(30),
                                  worktreePath: "/repo/idle")
        #expect(try await run(.idleCost, s, now: at(31), holdings: [unknown]).findings.isEmpty)
        // With a last commit long ago it is judged by that alone, and no CPU figure is stated.
        let stale = DiskHolding(entity: .worktree(path: "/repo/idle", title: "repo / idle"), bytes: 5e9, measuredAt: at(30),
                                worktreePath: "/repo/idle", lastActivity: at(-600))
        let finding = try #require(try await run(.idleCost, s, now: at(31), holdings: [stale]).findings.first)
        #expect(finding.fact("CPU of processes there") == nil)
        #expect(finding.fact("last activity") != nil)
    }

    @Test func dependencyFolderHoldingDisk() async throws {
        // Outside any worktree: judged by its own last use alone.
        let stale = DiskHolding.dependencyFolder(path: "/code/shop/node_modules", title: "node_modules in shop", bytes: 3_000_000_000,
                                                 measuredAt: at(30), inWorktree: nil, lastUsed: at(-600))
        let fresh = DiskHolding.dependencyFolder(path: "/code/blog/node_modules", title: "node_modules in blog", bytes: 3_000_000_000,
                                                 measuredAt: at(30), inWorktree: nil, lastUsed: at(29))
        let small = DiskHolding.dependencyFolder(path: "/code/tiny/node_modules", title: "node_modules in tiny", bytes: 20_000_000,
                                                 measuredAt: at(30), inWorktree: nil, lastUsed: at(-600))
        let result = try await run(.idleCost, synth(memory: 0.1 * gib, cpu: 0), now: at(31), holdings: [stale, fresh, small])
        #expect(result.findings.map(\.entity.key) == ["worktree:/code/shop/node_modules"])
        #expect(result.findings.first?.summary.hasPrefix("node_modules in shop holds") == true)
    }

    @Test func holdingHelpers() {
        let w = DiskHolding.worktree(path: "/repo/a", title: "repo / a", bytes: 2_000_000_000, measuredAt: at(0), lastCommit: nil)
        #expect(w.worktreePath == "/repo/a" && w.bytes == 2e9 && w.entity.key == "worktree:/repo/a")
        #expect(DiskHolding.enclosingWorktree(of: "/repo/a/web/node_modules", in: ["/repo", "/repo/a", "/repo/ab"]) == "/repo/a")
        #expect(DiskHolding.enclosingWorktree(of: "/repo/abc/node_modules", in: ["/repo/ab"]) == nil)
    }
}

@Suite struct ConnectivityDropTests {
    func synth(drops: [(start: Int, seconds: Int)]) -> Synth {
        var s = Synth()
        s.gauge(InsightSeries.networkConnected, from: epoch, seconds: 1_800) { i in
            drops.contains { i >= $0.start && i < $0.start + $0.seconds } ? 0 : 1
        }
        return s
    }

    @Test func dropBoundary() async throws {
        let f = try #require(try await run(.connectivityDrops, synth(drops: [(600, 40), (1_200, 20)]), now: at(30)).findings.first)
        #expect(f.fact("drops")?.value == 1)
        #expect(f.fact("longest")?.value == 40)
        #expect(f.summary == "The network connection dropped once since 08:10, for 40 s in all; the longest lasted 40 s (08:10–08:10).")
        let exact = try await run(.connectivityDrops, synth(drops: [(600, 30)]), now: at(30))
        #expect(exact.findings.count == 1)
        #expect(try await run(.connectivityDrops, synth(drops: [(600, 20)]), now: at(30)).findings.isEmpty)
    }

    @Test func threeDropsWarn() async throws {
        let f = try #require(try await run(.connectivityDrops, synth(drops: [(300, 60), (600, 60), (900, 60)]), now: at(30)).findings.first)
        #expect(f.severity == .warning)
        #expect(f.fact("time without a connection")?.value == 180)
    }
}
