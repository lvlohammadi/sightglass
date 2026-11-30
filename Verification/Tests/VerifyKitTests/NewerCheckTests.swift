import Foundation
import Testing
@testable import VerifyKit

@Suite struct CounterBracket {
    @Test func steadyCounterBracketsTheTrueRate() throws {
        // 1000 units/s, reads every 10 ms; window 0.005…1.005 s.
        let r = try #require(TickRecorder.counterRange(start: 0.005, end: 1.005, before: (0, 10), after: (1000, 1010)))
        #expect(r.contains(1000))
        #expect(abs(r.lowerBound - 990) < 1e-9 && abs(r.upperBound - 1010) < 1e-9)
    }

    @Test func aBurstBetweenReadsAtAnEdgeStaysInside() throws {
        // 2.5 MB arrives between the two reads around the start: the window may or may not hold it.
        let r = try #require(TickRecorder.counterRange(start: 1.0, end: 2.0, before: (0, 2_500_000), after: (2_500_000, 2_500_000)))
        #expect(r.lowerBound == 0 && r.upperBound == 2_500_000)
    }

    @Test func noRangeWithoutAWindow() {
        #expect(TickRecorder.counterRange(start: 1, end: 1, before: (0, 1), after: (2, 3)) == nil)
        #expect(TickRecorder.counterRange(start: 0, end: 1, before: nil, after: (2, 3)) == nil)
    }
}

@Suite struct CoreTypeFrequency {
    @Test func performanceAndEfficiencyAreSeparated() throws {
        let a = Native.CoreCounters(seconds: 10, pSeconds: 8, cycles: 30e9, pCycles: 28e9)
        // +1 s on P at 3.5 GHz, +0.5 s on E at 2 GHz.
        let b = Native.CoreCounters(seconds: 11.5, pSeconds: 9, cycles: 30e9 + 3.5e9 + 1e9, pCycles: 28e9 + 3.5e9)
        let f = Native.frequencies(before: [a], after: [b])
        #expect(abs((f.p ?? 0) - 3.5e9) < 1)
        #expect(abs((f.e ?? 0) - 2.0e9) < 1)
    }

    @Test func tooLittleTimeGivesNoFrequency() {
        let a = Native.CoreCounters(seconds: 1, pSeconds: 1, cycles: 1e9, pCycles: 1e9)
        let b = Native.CoreCounters(seconds: 1.01, pSeconds: 1.01, cycles: 1.04e9, pCycles: 1.04e9)
        let f = Native.frequencies(before: [a], after: [b])
        #expect(f.p == nil && f.e == nil)
    }
}

@Suite struct ChargingStates {
    func state(_ words: String) -> PmsetBattery? {
        PmsetBattery.parse("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t97%; \(words); 0:12 remaining present: true\n")
    }

    @Test func finishingChargeIsCharging() throws {
        // macOS reports IsCharging = true during the slow top-up near full; pmset words it "finishing charge".
        #expect(try #require(state("finishing charge")).isCharging)
        #expect(try #require(state("charging")).isCharging)
    }

    @Test func heldOrFullIsNotCharging() throws {
        #expect(!(try #require(state("charged")).isCharging))
        #expect(!(try #require(state("AC attached; not charging")).isCharging))
        #expect(try #require(state("AC attached; not charging")).state == "AC attached")
        #expect(!(try #require(PmsetBattery.parse(try fixture("pmset-batt.txt")))).isCharging)
    }
}

@Suite struct LevelChangeBracket {
    @Test func aSwapBurstInsideTheWindowIsCounted() throws {
        // 64 MiB written to swap between reads 10 ms apart, all inside a 1 s window.
        let burst: Double = 64 * 1_048_576
        let after: (Double, Double) = (100 + burst, 100 + burst)
        let r = try #require(TickRecorder.levelChangeRange(start: 0, end: 1, before: (100, 100), after: after))
        #expect(r.lowerBound == burst && r.upperBound == burst)
    }

    @Test func aBurstAtAnEdgeMayFallEitherSide() throws {
        let r = try #require(TickRecorder.levelChangeRange(start: 0, end: 1, before: (0, 10), after: (10, 10)))
        #expect(r.contains(0) && r.contains(10))
    }

    @Test func aFallingLevelGivesANegativeRate() throws {
        let r = try #require(TickRecorder.levelChangeRange(start: 0, end: 2, before: (100, 100), after: (40, 40)))
        #expect(r == -30 ... -30)
    }
}
