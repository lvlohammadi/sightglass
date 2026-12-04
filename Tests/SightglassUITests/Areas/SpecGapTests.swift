import Foundation
import Testing
import SightglassEngine
import SightglassHistory
import SightglassInsights
@testable import SightglassUI

@MainActor @Suite struct WhyEntryTests {
    @Test func opensWithTheCurrentExplanation() async {
        let h = await areaHistory()
        let vm = InsightsViewModel(report: { (nil, .idle) }, history: { h }, persist: false, now: { areaAt(20) }, coreCount: 11)
        #expect(vm.chains.isEmpty, "nothing is read until the control opens")
        await WhyEntry.askCurrent(vm)
        #expect(Set(vm.chains.keys) == [.slow, .hot])
        #expect(vm.chains[.hot]?.links.first?.text.hasPrefix("CPU") == true)
    }
}

@MainActor @Suite struct BaselineBandTests {
    /// `days` earlier days with memory 8–10 GiB and 2 cores busy at 08:00–09:00 UTC, then today's hour.
    func history(days: Int) async -> InMemoryHistory {
        let h = InMemoryHistory()
        for day in 0...days {
            let start = areaEpoch.addingTimeInterval(-Double(day) * 86_400)
            for i in stride(from: 0, to: 3_600, by: 60) {
                let gib = day == 0 ? 16.0 : 8.0 + Double(day % 3)
                await h.record(VitalsSample(time: start.addingTimeInterval(Double(i) + 59.75), durationNanoseconds: 60_000_000_000, values: [
                    SeriesValue(.memoryUsed, Int64(gib * 1_073_741_824)), SeriesValue(.cpuTotal, Int64(2 * 60e9))]))
            }
        }
        await h.flush()
        return h
    }

    @Test func bandWithEnoughHistoryOnly() async throws {
        let range = DateInterval(start: areaEpoch, end: areaAt(60))
        let utc = TimeZone(identifier: "UTC") ?? .gmt
        let enough = try await BaselineBands.load(await history(days: 5), .series(.memoryUsed), in: range, step: 300, timeZone: utc)
        let steps = BaselineBands.place(enough, range: range, ceiling: 20 * 1_073_741_824, scale: 1)
        #expect(steps.count == 12)
        #expect(steps.allSatisfy { $0.yLow >= 8.0 / 20 - 1e-9 && $0.yHigh <= 10.0 / 20 + 1e-9 && $0.yLow <= $0.yHigh })
        #expect(abs((steps.first?.x0 ?? 1) - 0) < 1e-9 && abs((steps.last?.x1 ?? 0) - 1) < 1e-9)
        // The band is as of the range end, so today's own hour counts: 2 earlier days + today = 3 hours.
        let few = try await BaselineBands.load(await history(days: 2), .series(.memoryUsed), in: range, step: 300, timeZone: utc)
        #expect(BaselineBands.place(few, range: range, ceiling: 20 * 1_073_741_824).isEmpty, "no band below 4 hours of history")
        #expect(BaselineBands.top(enough) <= 10 * 1_073_741_824 + 1)
    }

    @Test func timelineMemoryLaneCarriesTheBand() async throws {
        let h = await history(days: 5)
        let vm = TimelineViewModel(source: { h }, now: { areaAt(60) })
        await vm.load()
        let memory = try #require(vm.data?.lanes.first { $0.kind == .memory })
        #expect(!memory.band.isEmpty)
        #expect(BaselineBandShape(steps: memory.band).path(in: CGRect(x: 0, y: 0, width: 100, height: 50)).isEmpty == false)
    }
}

@MainActor @Suite struct TimelineExportTests {
    @Test func csvHasEveryStepAndEmptyCellsInGaps() async throws {
        let h = await areaHistory()
        let vm = TimelineViewModel(source: { h }, now: { areaAt(60) })
        await vm.load()
        let data = try #require(vm.data)
        let csv = TimelineExport.csv(data, range: TimeRange(start: areaAt(29), end: areaAt(41)))
        let lines = csv.split(separator: "\n").map(String.init)
        #expect(lines[0] == "start,seconds,cpu_cores,memory_bytes,swap_bytes,power_watts,network_bytes_per_second,cpu_temperature_celsius")
        // 29:00–30:00 recorded (6 steps of 10 s), 30–40 asleep (no rows), 40–41 recorded (6 steps).
        #expect(lines.count == 1 + 12)
        let first = lines[1].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        #expect(first[0] == JSONOutput.timestamp(areaAt(29)))
        #expect(first[1] == "10")
        #expect(Double(first[2]) == 2.5)
        #expect(first[3] == String(12 * 1_073_741_824))
        #expect(Double(first[7]) == 85)
        let after = lines[7].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        #expect(after[0] == JSONOutput.timestamp(areaAt(40)))
        #expect(Double(after[2]) == 0.5)
    }

    @Test func jsonHasNullsNotZeros() async throws {
        let h = InMemoryHistory()
        // Two steps: the first with CPU only, the second with CPU and memory.
        await h.record(VitalsSample(time: areaAt(0).addingTimeInterval(9.5), durationNanoseconds: 10_000_000_000, values: [SeriesValue(.cpuTotal, Int64(1e10))]))
        await h.record(VitalsSample(time: areaAt(0).addingTimeInterval(19.5), durationNanoseconds: 10_000_000_000,
                                    values: [SeriesValue(.cpuTotal, Int64(2e10)), SeriesValue(.memoryUsed, 1_000)]))
        let vm = TimelineViewModel(source: { h }, now: { areaAt(1) })
        await vm.load()
        let data = try #require(vm.data)
        let bytes = try TimelineExport.json(data, range: TimeRange(start: areaAt(0), end: areaAt(1)))
        let object = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let rows = try #require(object["rows"] as? [[String: Any]])
        #expect(rows.count == 2)
        #expect(rows[0]["cpu_cores"] as? Double == 1)
        #expect(rows[0]["memory_bytes"] is NSNull)
        #expect(rows[1]["memory_bytes"] as? Double == 1_000)
        #expect(object["step_seconds"] as? Double == 10)
        #expect(TimelineExport.csv(data, range: TimeRange(start: areaAt(0), end: areaAt(1))).contains(",1,,,"))
    }
}

@MainActor @Suite struct ShareStretchTests {
    @Test func sharesTheSelectionElseTheVisibleRange() {
        let sel = TimeRange(start: areaAt(10), end: areaAt(25))
        let visible = DateInterval(start: areaAt(0), end: areaAt(60))
        #expect(TimelineArea.shareRange(selection: sel, visible: visible) == DateInterval(start: areaAt(10), end: areaAt(25)))
        #expect(TimelineArea.shareRange(selection: nil, visible: visible) == visible)
        #expect(TimelineArea.shareRange(selection: nil, visible: nil, now: areaAt(60)) == DateInterval(start: areaAt(0), end: areaAt(60)))
    }

    @Test func shareModelCoversExactlyTheStretch() async throws {
        let h = await areaHistory()
        let range = DateInterval(start: areaAt(10), end: areaAt(25))
        let model = ShareMomentModel(range: range, source: HistoryShareSource(reader: h, cores: 11))
        await model.load()
        let moment = try #require(model.moment)
        #expect(moment.start == areaAt(10) && moment.end == areaAt(25))
        #expect(try model.data(.json).count > 0)
    }
}

@MainActor @Suite struct FindingNotifierTests {
    /// Memory pressure at critical (level 2) from minute 20 to 40, calm before.
    func history() async -> InMemoryHistory {
        let h = InMemoryHistory()
        for i in stride(from: 0, to: 3_600, by: 5) {
            let m = Double(i) / 60
            await h.record(VitalsSample(time: areaEpoch.addingTimeInterval(Double(i) + 4.75), durationNanoseconds: 5_000_000_000,
                                        values: [SeriesValue(.memoryPressure, (20..<40).contains(m) ? 2 : 0)]))
        }
        await h.flush()
        return h
    }

    @Test func criticalFindingPostedOncePerFinding() async {
        let h = await history()
        var posts: [(String, String, String)] = []
        let n = FindingNotifier(reader: { h }, post: { posts.append(($0, $1, $2)) }, persist: false)
        await n.evaluate(at: areaAt(30), enabled: true, disabled: [])
        await n.evaluate(at: areaAt(35), enabled: true, disabled: [])
        #expect(posts.count == 1, "the same episode is posted once")
        #expect(posts.first?.0 == "Memory pressure: This Mac")
        #expect(posts.first?.1.hasPrefix("Memory pressure reached critical at") == true)
        // Resolved findings are never posted.
        let later = FindingNotifier(reader: { h }, post: { posts.append(($0, $1, $2)) }, persist: false)
        await later.evaluate(at: areaAt(55), enabled: true, disabled: [])
        #expect(posts.count == 1)
    }

    @Test func respectsTheSwitchAndRuleSwitches() async {
        let h = await history()
        var count = 0
        let n = FindingNotifier(reader: { h }, post: { _, _, _ in count += 1 }, persist: false)
        await n.evaluate(at: areaAt(30), enabled: false, disabled: [])
        await n.evaluate(at: areaAt(30), enabled: true, disabled: [.memoryPressure])
        #expect(count == 0)
        await n.evaluate(at: areaAt(30), enabled: true, disabled: [])
        #expect(count == 1)
    }
}

@MainActor @Suite struct PanelFindingsTests {
    @Test func moduleFindingsOnlyOpenMostSevereFirst() async throws {
        let h = await areaHistory()
        let report = try await InsightsEngine(history: h, coreCount: 11).evaluate(.allFindings, at: areaAt(25))
        let cpu = try #require(report.findings.first { $0.rule == .sustainedCPU })
        func finding(_ rule: FindingRule, _ severity: Severity, ongoing: Bool) -> Finding {
            Finding(rule: rule, severity: severity, entity: .volume("/"), summary: "x.", facts: [], episode: cpu.episode,
                    evidence: cpu.evidence, ongoing: ongoing)
        }
        let all = [cpu, finding(.diskFilling, .warning, ongoing: true), finding(.leakSuspect, .critical, ongoing: true),
                   finding(.swapGrowth, .warning, ongoing: false)]
        #expect(PanelFindings.select(all, rules: PanelFindings.disk).map(\.rule) == [.diskFilling])
        #expect(PanelFindings.select(all, rules: PanelFindings.memory).map(\.rule) == [.leakSuspect], "resolved swap growth is not shown")
        #expect(PanelFindings.select([], rules: PanelFindings.memory).isEmpty)
        // A rule switched off in Insights shows nothing in a panel or detail view either.
        #expect(PanelFindings.select(all, rules: PanelFindings.memory, disabled: [.leakSuspect]).isEmpty)
        #expect(PanelFindings.select(all, rules: PanelFindings.disk, disabled: [.leakSuspect]).map(\.rule) == [.diskFilling])
    }
}
