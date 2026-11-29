import SightglassEngine
@testable import SightglassUI
import Testing

@MainActor
@Suite struct BatteryImpactTests {
    @Test func costIsTimeRemainingTimesShareOfTheRest() {
        guard case .shown(let rows) = BatteryImpact.compute(StaticBatteryImpactSource.onBattery) else {
            Issue.record("expected rows"); return
        }
        // 4 h 25 min at 14.2 W; Safari draws 2.1 W: 15 900 s × 2.1 / 12.1.
        #expect(rows.first?.name == "Safari")
        #expect(abs((rows.first?.minutes ?? 0) - 15_900 * 2.1 / 12.1 / 60) < 1e-9)
        #expect(rows.map(\.name) == ["Safari", "Claude Code", "Slack", "Mail"])   // the unknown owner is left out, not zero
        #expect(BatteryImpact.text(minutes: rows[0].minutes) == "46 min")
        #expect(BatteryImpact.text(minutes: rows[3].minutes) == "<1 min")
        #expect(BatteryImpact.text(minutes: 72.4) == "1 h 12 min")
    }

    @Test func hiddenOnMainsOrWithoutPowerOrEstimate() {
        var input = StaticBatteryImpactSource.onBattery
        input.onBattery = .measured(false)
        #expect(BatteryImpact.compute(input) == .hidden(reason: "On mains power"))
        input = StaticBatteryImpactSource.onBattery
        input.systemWatts = .unavailable("SMC unreadable")
        #expect(BatteryImpact.compute(input) == .hidden(reason: "SMC unreadable"))
        input = StaticBatteryImpactSource.onBattery
        input.timeRemainingSeconds = .unavailable("Calculating")
        #expect(BatteryImpact.compute(input) == .hidden(reason: "Calculating"))
        let model = BatteryImpactModel(source: StaticBatteryImpactSource(nil))
        #expect(model.result == .hidden(reason: "Waiting for the first sample"))
    }

    @Test func modelGivesOneOwnersMinutes() {
        let model = BatteryImpactModel(source: StaticBatteryImpactSource(StaticBatteryImpactSource.onBattery))
        #expect(model.minutes(for: OwnerID(kind: .app, key: "slack")) != nil)
        #expect(model.minutes(for: OwnerID(kind: .app, key: "unknown")) == nil)
    }
}
