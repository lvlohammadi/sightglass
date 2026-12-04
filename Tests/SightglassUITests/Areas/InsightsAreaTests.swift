import Foundation
import Testing
import SightglassEngine
import SightglassHistory
import SightglassInsights
@testable import SightglassUI

@MainActor @Suite struct InsightsAreaTests {
    func report(_ h: any HistoryQuerying, at minute: Double) async throws -> InsightsReport {
        try await InsightsEngine(history: h, timeZone: TimeZone(identifier: "UTC") ?? .gmt, coreCount: 11).evaluate(.allFindings, at: areaAt(minute))
    }

    @Test func loadingThenFindingsFoldedOnce() async throws {
        let h = await areaHistory()
        var current: (InsightsReport?, StoreState) = (nil, .loading)
        let vm = InsightsViewModel(report: { current }, history: { h }, persist: false, now: { areaAt(60) })
        #expect(vm.phase == .loading)
        vm.sync()
        #expect(vm.findings.isEmpty)
        current = (try await report(h, at: 60), .ready)
        vm.sync()
        let cpu = try #require(vm.shown.first { $0.rule == .sustainedCPU })
        #expect(cpu.entity.name == "Xcode")
        #expect(cpu.status == .resolved(at: areaAt(30)))
        let count = vm.findings.count
        vm.sync()
        #expect(vm.findings.count == count, "the same report is not folded twice")
        #expect(vm.phase == .ready)
    }

    @Test func dismissHideResolvedAndRuleSwitches() async throws {
        let h = await areaHistory()
        let r = try await report(h, at: 25)   // Xcode still busy: open
        let vm = InsightsViewModel(report: { (r, .ready) }, history: { h }, persist: false, now: { areaAt(25) })
        vm.sync()
        let open = try #require(vm.shown.first { $0.rule == .sustainedCPU })
        #expect(open.status.isOpen)
        vm.dismiss(open)
        #expect(vm.findings.first { $0.id == open.id }?.status == .dismissed(at: areaAt(25)))
        vm.showResolved = false
        #expect(!vm.shown.contains { $0.id == open.id })
        vm.showResolved = true
        vm.setRule(.sustainedCPU, on: false)
        #expect(!vm.shown.contains { $0.rule == .sustainedCPU })
        #expect(vm.disabled == [.sustainedCPU])
    }

    @Test func cardTitlesAndLocalTimes() async throws {
        let h = await areaHistory()
        let r = try await report(h, at: 60)
        let f = try #require(r.findings.first { $0.rule == .sustainedCPU })
        #expect(FindingCard.title(f) == "Xcode")
        var series = f
        series.entity = .series("memory.pressure")
        #expect(FindingCard.title(series) == "This Mac")
        let fact = Fact("onset", areaAt(5).timeIntervalSince1970, .date, at: areaAt(5))
        #expect(FactLabel.text(fact) == areaAt(5).areaClock)
        #expect(!FactLabel.text(fact).contains("Z"))
    }

    @Test func notesExplainSilentRules() async throws {
        let h = await areaHistory()
        let r = try await report(h, at: 60)
        let vm = InsightsViewModel(report: { (r, .ready) }, history: { h }, persist: false)
        vm.sync()
        #expect(vm.note(for: .networkDominance) != nil)
        #expect(vm.note(for: .diskFilling)?.contains("free disk space") == true)
    }

    @Test func whyChainsAndNoHistory() async throws {
        let h = await areaHistory()
        // The fixture was recorded on an 11-core Mac; pin that so the runner's core count does not matter.
        let vm = InsightsViewModel(report: { (nil, .loading) }, history: { h }, persist: false, now: { areaAt(20) }, coreCount: 11)
        await vm.ask(.slow)
        let slow = try #require(vm.chains[.slow])
        #expect(slow.question == .slow)
        // 2.5 of 11 cores busy, no memory pressure recorded, no throttling: nothing to explain.
        #expect(slow.links.isEmpty)
        #expect(slow.stop?.kind == .noProblem)
        let none = InsightsViewModel(report: { (nil, .loading) }, history: { nil }, persist: false)
        await none.ask(.hot)
        #expect(none.chains[.hot]?.stop?.kind == .notEnoughData)
        #expect(none.chains[.hot]?.links.isEmpty == true)
    }

    @Test func evidenceGraphFromTheFindingSeries() async throws {
        let h = await areaHistory()
        let r = try await report(h, at: 60)
        let vm = InsightsViewModel(report: { (r, .ready) }, history: { h }, persist: false)
        vm.sync()
        let f = try #require(vm.shown.first { $0.rule == .sustainedCPU })
        await vm.loadGraph(for: f)
        let g = try #require(vm.graphs[f.id])
        #expect(g.values.compactMap { $0 }.count > 10)
        #expect(InsightsViewModel.slots([(areaAt(0), 1), (areaAt(1), 2)], range: DateInterval(start: areaAt(0), duration: 180), step: 60) == [1, 2, nil])
    }

    @Test func timelineFocusSelectsTheStretch() async throws {
        let h = await areaHistory()
        let vm = TimelineViewModel(source: { h }, now: { areaAt(60) })
        vm.focus(TimeRange(start: areaAt(10), end: areaAt(20)))
        await vm.load()
        let sel = try #require(vm.selection)
        #expect(abs(sel.start.timeIntervalSince(areaAt(10))) < 1 && abs(sel.end.timeIntervalSince(areaAt(20))) < 1)
        #expect(vm.pinned)
        // A stretch from two days ago picks the 7 d range.
        let far = TimelineViewModel(source: { h }, now: { areaAt(60) })
        far.focus(TimeRange(start: areaAt(-2 * 1_440), end: areaAt(-2 * 1_440 + 10)))
        #expect(far.range == .week)
    }
}

@MainActor @Suite struct InsightsRenderTests {
    @Test func renderPreview() async throws {
        guard AreaRenderer.folder != nil else { return }
        let end = Date()
        let preview = PreviewHistory.hour(ending: end)
        let r = try await InsightsEngine(history: preview).evaluate(.allFindings, at: end)
        let vm = InsightsViewModel(report: { (r, .ready) }, history: { preview }, persist: false, now: { end })
        vm.sync()
        for q in WhyQuestion.allCases { await vm.ask(q) }
        for f in vm.shown { await vm.loadGraph(for: f) }
        if let first = vm.shown.first(where: { $0.status.isOpen }) { vm.dismiss(first) }
        AreaRenderer.write("area-insights") { InsightsContent(vm: vm, openTimeline: { _ in }) }
        let real = RecordedPreview.reader()
        if let real {
            let rr = try await InsightsEngine(history: real).evaluate(.allFindings, at: end)
            let rvm = InsightsViewModel(report: { (rr, .ready) }, history: { real }, persist: false, now: { end })
            rvm.sync()
            for q in WhyQuestion.allCases { await rvm.ask(q) }
            for f in rvm.shown { await rvm.loadGraph(for: f) }
            AreaRenderer.write("area-insights-recorded") { InsightsContent(vm: rvm, openTimeline: { _ in }) }
        }
    }
}
