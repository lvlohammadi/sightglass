import Foundation
import Testing
import SightglassEngine
import SightglassHistory
@testable import SightglassInsights

@Suite struct WhyTests {
    func ask(_ q: WhyQuestion, _ s: Synth, now: Date) async throws -> CauseChain {
        try await Why.chain(q, context: context(await s.build(), now: now))
    }

    /// Ten minutes of heat: fans, temperature, and owners.
    func heat(celsius: Double, fans: Double?, owners: [(Owner, Double)], seconds: Int = 600) -> Synth {
        var s = Synth()
        s.series(from: epoch, seconds: seconds, every: 5) { _ in
            var v = [Synth.gauge(.cpuTemperature, celsius), Synth.gauge(.thermalPressure, celsius >= 90 ? 1 : 0),
                     Synth.counter(.cpuTotal, rate: owners.reduce(0) { $0 + $1.1 }, seconds: 5)]
            if let fans { v.append(Synth.gauge(InsightSeries.fanSpeed, fans)) }
            return v
        }
        s.owners(from: epoch, seconds: seconds) { _ in owners.map { ($0.0, [.cpuTime: $0.1]) } }
        return s
    }

    @Test func hotChainNamesTheOwner() async throws {
        let chain = try await ask(.hot, heat(celsius: 91, fans: 4_100, owners: [(spotify, 1.14), (finder, 0.2)]), now: at(10))
        #expect(chain.links.count == 3)
        #expect(chain.stop == nil)
        #expect(chain.text == "fans 4,100 rpm ← CPU 91 °C ← Spotify 114% of a core over 10 m")
        #expect(chain.links.last?.owner == spotify)
        #expect(chain.links.last?.facts.first { $0.label == "share of busy CPU" }?.estimated == true)
    }

    @Test func hotWithoutFansStartsAtTemperature() async throws {
        let chain = try await ask(.hot, heat(celsius: 91, fans: nil, owners: [(spotify, 1.14)]), now: at(10))
        #expect(chain.links.map(\.text).first == "CPU 91 °C")
    }

    @Test func notEnoughDataStops() async throws {
        let chain = try await ask(.hot, heat(celsius: 91, fans: 4_100, owners: [(spotify, 1.14)], seconds: 180), now: at(10))
        #expect(chain.links.isEmpty)
        #expect(chain.stop?.kind == .notEnoughData)
        #expect(chain.stop?.text == "Only 3 m of CPU temperature recorded in the last 10 m; 5 m are needed.")
        let empty = try await ask(.hot, Synth(), now: at(10))
        #expect(empty.stop?.kind == .notEnoughData)
    }

    @Test func coolMacIsNoProblem() async throws {
        let chain = try await ask(.hot, heat(celsius: 55, fans: nil, owners: [(spotify, 0.1)]), now: at(10))
        #expect(chain.links.count == 1)
        #expect(chain.stop?.kind == .noProblem)
    }

    @Test func spreadLoadIsNotPinnedOnAnyone() async throws {
        let owners = (0..<6).map { (app("Worker \($0)"), 0.5) }
        let chain = try await ask(.hot, heat(celsius: 92, fans: 3_000, owners: owners), now: at(10))
        #expect(chain.links.count == 2)
        #expect(chain.stop?.kind == .notSupported)
        #expect(chain.stop?.text.hasPrefix("No single owner stands out") == true)
    }

    @Test func slowChainFollowsMemory() async throws {
        var s = Synth()
        s.series(from: epoch, seconds: 600, every: 5) { i in
            [Synth.gauge(.memoryPressure, i >= 240 ? 1 : 0), Synth.gauge(.swapUsed, 2 * gib + gib * Double(i) / 600),
             Synth.gauge(.memoryUsed, 16 * gib), Synth.counter(.cpuTotal, rate: 2, seconds: 5)]
        }
        s.owners(from: epoch, seconds: 600) { _ in [(app("Xcode"), [.memory: 9 * gib, .cpuTime: 1]), (finder, [.memory: gib, .cpuTime: 0.1])] }
        let chain = try await ask(.slow, s, now: at(10))
        #expect(chain.links.count == 3)
        #expect(chain.links[0].text == "memory pressure warning for 6 m")
        #expect(chain.links[2].text == "Xcode 9 GB")
        #expect(chain.stop == nil)
    }

    @Test func slowWithNothingWrongSaysSo() async throws {
        var s = Synth()
        s.series(from: epoch, seconds: 600, every: 5) { _ in [Synth.gauge(.memoryPressure, 0), Synth.counter(.cpuTotal, rate: 1.1, seconds: 5),
                                                             Synth.gauge(.thermalPressure, 0)] }
        let chain = try await ask(.slow, s, now: at(10))
        #expect(chain.links.isEmpty)
        #expect(chain.stop?.kind == .noProblem)
        #expect(chain.stop?.text == "No measured cause in the last 10 m: CPU 10% busy, memory pressure normal, no throttling.")
    }

    @Test func anUnrecordedThermalStateIsNotCalledNominal() async throws {
        // Temperature and CPU were recorded, the thermal state was not: unknown, never "nominal".
        var s = Synth()
        s.series(from: epoch, seconds: 600, every: 5) { _ in
            [Synth.gauge(.cpuTemperature, 55), Synth.gauge(.memoryPressure, 0), Synth.counter(.cpuTotal, rate: 1.1, seconds: 5)]
        }
        let hot = try await ask(.hot, s, now: at(10))
        #expect(hot.stop?.kind == .noProblem)
        #expect(hot.stop?.text == "Not hot: the CPU reached 55 °C at most; the thermal state was not recorded.")
        #expect(hot.stop?.facts.contains { $0.label == "highest thermal level" } == false)
        let slow = try await ask(.slow, s, now: at(10))
        #expect(slow.stop?.text == "No measured cause in the last 10 m: CPU 10% busy, memory pressure normal, thermal state not recorded.")
        // Recorded and nominal, it is said as before.
        let cool = try await ask(.hot, heat(celsius: 55, fans: nil, owners: [(spotify, 0.1)]), now: at(10))
        #expect(cool.stop?.text == "Not hot: the CPU reached 55 °C at most and the thermal state stayed nominal.")
    }

    @Test func slowWithSaturatedCPU() async throws {
        var s = Synth()
        s.series(from: epoch, seconds: 600, every: 5) { _ in [Synth.gauge(.memoryPressure, 0), Synth.counter(.cpuTotal, rate: 9.9, seconds: 5)] }
        s.owners(from: epoch, seconds: 600) { _ in [(app("Swift"), [.cpuTime: 8]), (finder, [.cpuTime: 1.9])] }
        let chain = try await ask(.slow, s, now: at(10))
        #expect(chain.links.map(\.text) == ["CPU 90% busy (9.9 of 11 cores)", "Swift 800% of a core over 10 m"])
    }

    func drain(power: Bool, docker: Double = 6) -> Synth {
        var s = Synth()
        s.gauge(.batteryCharge, from: epoch, seconds: 1_800, every: 10) { i in 0.80 - 0.06 * Double(i) / 1_800 }
        if power { s.series(from: epoch, seconds: 1_800, every: 5) { _ in [Synth.counter(.systemEnergy, rate: 20, seconds: 5)] } }
        s.owners(from: epoch, seconds: 1_800) { _ in [(docker == 0 ? finder : app("Docker"), [.energy: docker == 0 ? 1 : docker])] }
        return s
    }

    @Test func batteryChain() async throws {
        let chain = try await ask(.battery, drain(power: true), now: at(30))
        #expect(chain.links.count == 3)
        #expect(chain.links[1].text == "system 20.0 W")
        #expect(chain.links[2].text == "Docker 6.0 W (≈ 30%)")
        #expect(chain.stop == nil)
    }

    @Test func batteryWithoutSystemPowerStops() async throws {
        let chain = try await ask(.battery, drain(power: false), now: at(30))
        #expect(chain.links.count == 1)
        #expect(chain.stop?.kind == .notEnoughData)
        #expect(chain.stop?.text.contains("System power was not recorded") == true)
    }

    @Test func batteryWithNoStandoutOwner() async throws {
        let chain = try await ask(.battery, drain(power: true, docker: 0), now: at(30))
        #expect(chain.stop?.kind == .notSupported)
    }

    @Test func diskChain() async throws {
        var s = Synth()
        s.gauge(InsightSeries.diskAvailable, from: epoch, seconds: 21_600, every: 60) { i in 100e9 - 18e9 * Double(i) / 21_600 }
        s.series(from: epoch, seconds: 21_600, every: 60) { _ in [Synth.counter(.diskWrite, rate: 2e6, seconds: 60)] }
        s.owners(from: epoch, seconds: 21_600, every: 60) { _ in [(app("Docker"), [.diskWrite: 1.5e6]), (finder, [.diskWrite: 0.2e6])] }
        let chain = try await ask(.disk, s, now: at(360))
        #expect(chain.links.count == 3)
        #expect(chain.links[2].owner?.name == "Docker")
        #expect(chain.stop == nil)
        let steady = try await ask(.disk, Synth(), now: at(360))
        #expect(steady.stop?.text == "Free disk space is not recorded.")
    }
}
