import Foundation
import Testing
import SightglassEngine
import SightglassHistory
@testable import SightglassInsights

@Suite struct NormalMarkTests {
    /// `days` earlier days at 8 GiB from 08:00 to 09:00 UTC, then today from 08:00 at `today`
    /// bytes, one sample a second (so a sustained run can be found).
    func synth(days: Int, today: Double) -> Synth {
        var s = Synth()
        for day in 1...max(1, days) where days > 0 {
            s.gauge(.memoryUsed, from: epoch.addingTimeInterval(-Double(day) * 86_400), seconds: 3_600, every: 60) { _ in 8 * gib }
        }
        s.gauge(.memoryUsed, from: epoch, seconds: 1_800) { _ in today }
        return s
    }

    let request = NormalRequest(subject: .series(.memoryUsed), name: "Memory used", noun: "memory", unit: .bytes,
                                firstTime: (threshold: 16 * gib, label: "16 GB", minutes: 10))

    func report(days: Int, today: Double) async throws -> NormalReport {
        try await NormalForThisMac.report(request, context: context(await synth(days: days, today: today).build(), now: at(30)))
    }

    @Test func belowTheMinimumHistoryNothingIsClaimed() async throws {
        let r = try await report(days: 3, today: 17 * gib)
        #expect(r.marks.isEmpty)
        #expect(r.unclaimed.first == "Not enough history at this hour of day: 3 of 4 hours.")
        #expect(r.unclaimed.count == 2, "first time is not claimed on 3 days of history either")
    }

    @Test func aboveTheMinimumTheRatioIsMarked() async throws {
        let r = try await report(days: 5, today: 17 * gib)
        let mark = try #require(r.marks.first { $0.kind == .aboveUsual })
        #expect(mark.text == "2.1× its usual memory")
        #expect(mark.facts.first { $0.label == "usual (median)" }?.value == 8 * gib)
        #expect(mark.facts.first { $0.label == "hours behind the band" }?.value == 5)
        // 5 days is not enough to call it the first time.
        #expect(r.marks.allSatisfy { $0.kind != .firstTime })
        #expect(r.unclaimed.contains { $0.contains("needed to call it the first time") })
    }

    @Test func usualValueIsNotMarked() async throws {
        let r = try await report(days: 5, today: 9 * gib)
        #expect(r.marks.isEmpty)
        #expect(r.unclaimed.isEmpty)
    }

    @Test func firstTimeWithEnoughHistory() async throws {
        let r = try await report(days: 8, today: 17 * gib)
        let mark = try #require(r.marks.first { $0.kind == .firstTime })
        #expect(mark.text == "first time above 16 GB for 10 minutes")
        #expect(mark.facts.first { $0.label == "above 16 GB for" }?.value == 1_800)
    }
}

@Suite struct BatteryImpactTests {
    let window = TimeRange(start: at(0), end: at(5))

    @Test func shareOfRemainingTime() {
        let result = BatteryImpact.compute(window: window, systemWatts: 20, remainingMinutes: 120, remainingSource: "macOS estimate",
                                           owners: [(spotify, 5), (finder, 1), (docker, 0)])
        guard case .available(let report) = result else { Issue.record("expected figures"); return }
        #expect(report.owners.map(\.owner) == [spotify, finder])
        #expect(report.owners[0].minutes == 30)
        #expect(report.owners[0].share == 0.25)
        #expect(report.owners[0].facts.last?.estimated == true)
        #expect(report.owners[0].facts.last?.text == "≈ 30 m")
    }

    @Test func absentWithoutSystemPowerOrDrain() {
        #expect(BatteryImpact.compute(window: window, systemWatts: nil, remainingMinutes: 120, remainingSource: "", owners: [(spotify, 5)])
                == .unavailable("System power is unavailable, so no owner's share of it can be computed."))
        #expect(BatteryImpact.compute(window: window, systemWatts: 0, remainingMinutes: 120, remainingSource: "", owners: [(spotify, 5)])
                == .unavailable("System power is unavailable, so no owner's share of it can be computed."))
        guard case .unavailable = BatteryImpact.compute(window: window, systemWatts: 20, remainingMinutes: nil, remainingSource: "",
                                                        owners: [(spotify, 5)]) else { Issue.record("expected absent"); return }
    }

    @Test func fromHistoryWithTheChargeTrend() async throws {
        var s = Synth()
        s.gauge(.batteryCharge, from: epoch, seconds: 1_800, every: 10) { i in 0.80 - 0.10 * Double(i) / 1_800 }
        s.series(from: epoch, seconds: 1_800, every: 5) { _ in [Synth.counter(.systemEnergy, rate: 20, seconds: 5)] }
        s.owners(from: epoch, seconds: 1_800) { _ in [(spotify, [.energy: 5])] }
        let result = try await BatteryImpact.evaluate(context: context(await s.build(), now: at(30)))
        guard case .available(let report) = result else { Issue.record("expected figures"); return }
        #expect(report.remainingSource == "charge trend")
        // Charge 0.7017 at the last minute, falling 0.0967 over 30 minutes: ≈ 3 h 38 m left.
        #expect(abs(report.remaining.value - 217.7) < 1)
        #expect(abs(report.owners[0].minutes - report.remaining.value * 0.25) < 1e-6)
        // On power: no drain, no figure.
        var flat = Synth()
        flat.gauge(.batteryCharge, from: epoch, seconds: 1_800, every: 10) { _ in 0.8 }
        flat.series(from: epoch, seconds: 1_800, every: 5) { _ in [Synth.counter(.systemEnergy, rate: 20, seconds: 5)] }
        guard case .unavailable = try await BatteryImpact.evaluate(context: context(await flat.build(), now: at(30))) else {
            Issue.record("expected absent on power"); return
        }
    }
}
