import Foundation
import Testing
import SightglassEngine
import SightglassHistory
import SightglassInsights
@testable import SightglassUI

@MainActor @Suite struct AlertsAreaTests {
    let busy = AlertRule(id: "cpu", name: "CPU busy", subject: .series(.cpuTotal), threshold: 2, duration: 300,
                         quietHours: QuietHours(from: (22, 0), to: (7, 0)), minimumInterval: 3_600)

    @Test func sentenceReadsLikeTheDesign() {
        let target = AlertTarget.of(busy, owners: [])
        #expect(AlertText.sentence(busy, target: target, cores: 10)
                == "When CPU is above 20% of all cores for at least 5\u{00A0}m; but not 22:00–07:00, at most once every 1\u{00A0}h.")
        let pressure = AlertRule(id: "p", name: "Memory pressure", subject: .series(.memoryPressure), threshold: 0.5, duration: 120, minimumInterval: 900)
        #expect(AlertText.sentence(pressure, target: AlertTarget.of(pressure, owners: [])).hasPrefix("When memory pressure is warning or worse for at least"))
        let thermal = AlertRule(id: "t", name: "Throttling", subject: .series(.thermalPressure), threshold: 1.5, duration: 60, minimumInterval: 900)
        #expect(AlertText.sentence(thermal, target: AlertTarget.of(thermal, owners: [])).hasPrefix("When thermal state is serious or worse for at least"))
        let swap = AlertRule(id: "s", name: "Swap", subject: .series(.swapUsed), threshold: 8 * 1_073_741_824, duration: 600, minimumInterval: 900)
        #expect(AlertText.sentence(swap, target: AlertTarget.of(swap, owners: [])) == "When swap is above 8 GB for at least 10\u{00A0}m, at most once every 15\u{00A0}m.")
        let xcode = areaOwner("Xcode")
        let owner = AlertRule(id: "o", name: "Xcode", subject: .owner(xcode.id, .cpuTime), threshold: 1.5, duration: 600, minimumInterval: 3_600)
        #expect(AlertText.sentence(owner, target: AlertTarget.of(owner, owners: [xcode])).hasPrefix("When Xcode CPU is above 150 % of a core"))
    }

    @Test func durationsNeverWrapFromTheirUnit() {
        #expect(AlertText.duration(5_400) == "1\u{00A0}h\u{00A0}30\u{00A0}m")
        #expect(AlertText.duration(3_600) == "1\u{00A0}h")
        #expect(!AlertText.duration(600).contains(" "))
    }

    @Test func backtestLineUsesTheModulesEvaluator() async throws {
        let h = await areaHistory()
        let vm = AlertsViewModel(history: { h }, rules: [busy], persist: false, now: { areaAt(60) })
        #expect(AlertText.backtest(vm.backtests["cpu"]) == "—", "unknown until replayed, never 0")
        await vm.refreshBacktests()
        let b = try #require(vm.backtests["cpu"])
        let direct = try await AlertEvaluator.backtest(busy, history: h, in: DateInterval(start: areaAt(60 - 7 * 1_440), end: areaAt(60)))
        #expect(b.firings == direct.firings)
        // 2.5 cores for minutes 0–30 (08:00–08:30 UTC is outside 22–07 in UTC, but quiet hours follow the local zone).
        #expect(AlertText.backtest(b).hasPrefix("would have fired") || AlertText.backtest(b).hasPrefix("would not have fired"))
        #expect(AlertText.backtest(b).contains("recorded)"))
        #expect(vm.phase == .ready)
    }

    @Test func noHistory() async {
        let vm = AlertsViewModel(history: { InMemoryHistory() }, rules: [busy], persist: false)
        await vm.refreshBacktests()
        #expect(vm.phase == .empty("No history recorded yet"))
        #expect(AlertText.backtest(vm.backtests["cpu"]) == "no history recorded in the last 7 days")
        let none = AlertsViewModel(history: { nil }, rules: [busy], persist: false)
        await none.refreshBacktests()
        #expect(none.phase == .unavailable("Recorded history could not be opened"))
    }

    @Test func switchingOffTheRuleInTheEditorSurvivesSaving() async {
        let vm = AlertsViewModel(history: { nil }, rules: [busy], persist: false)
        vm.edit(busy)
        vm.setEnabled("cpu", false)
        #expect(vm.draft?.enabled == false)
        await vm.save()
        #expect(vm.rules.first?.enabled == false, "saving the open rule must not switch it back on")
    }

    @Test func editSaveDeleteInTypedUnits() async throws {
        let h = await areaHistory()
        let vm = AlertsViewModel(history: { h }, rules: [], persist: false, now: { areaAt(60) })
        vm.newRule()
        let swap = try #require(AlertTarget.series.first { $0.id == "memory.swap" })
        vm.setTarget(swap)
        vm.draftThreshold = 0.5   // GB
        await vm.save()
        let saved = try #require(vm.rules.first)
        #expect(saved.threshold == 0.5 * 1_073_741_824)
        #expect(vm.backtests[saved.id] != nil)
        vm.edit(saved)
        #expect(vm.draftThreshold == 0.5)
        vm.setEnabled(saved.id, false)
        #expect(vm.rules.first?.enabled == false)
        vm.delete(saved.id)
        #expect(vm.rules.isEmpty && vm.draft == nil)
    }

    @Test func notificationText() {
        #expect(AlertText.notification(busy, firing: nil) == ("CPU busy", "Held for 5\u{00A0}m or more"))
        let f = AlertFiring(ruleID: "cpu", time: areaAt(5), since: areaAt(0), level: 2.5, extreme: 2.6,
                            facts: [Fact("level", 2.5, .cores), Fact("held for", 300, .seconds)])
        #expect(AlertText.notification(busy, firing: f).body == "level 2.5 cores · held for 5 m")
        #expect(AlertStore.defaults(coreCount: 10).first?.threshold == 8)
    }
}

@MainActor @Suite struct AlertsRenderTests {
    @Test func render() async throws {
        guard AreaRenderer.folder != nil else { return }
        let reader = RecordedPreview.reader()
        let vm = AlertsViewModel(history: { reader }, persist: false)
        await vm.refreshBacktests()
        if let first = vm.rules.dropFirst().first { vm.edit(first) }
        AreaRenderer.write("area-alerts") { AlertsContent(vm: vm) }
    }
}
