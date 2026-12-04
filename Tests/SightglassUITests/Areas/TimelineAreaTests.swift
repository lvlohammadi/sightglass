import Foundation
import Testing
import SightglassEngine
import SightglassHistory
import SightglassInsights
@testable import SightglassUI

/// 2027-01-15 08:00 UTC.
let areaEpoch = Date(timeIntervalSince1970: 1_800_000_000)
func areaAt(_ minutes: Double) -> Date { areaEpoch.addingTimeInterval(minutes * 60) }
func areaOwner(_ name: String, _ kind: OwnerKind = .app) -> Owner { Owner(id: OwnerID(kind: kind, key: "t.\(name)"), name: name) }

/// An hour: Xcode at 2 cores and Finder at 0.2 for minutes 0–30, a sleep 30–40, Finder alone after.
func areaHistory() async -> InMemoryHistory {
    let h = InMemoryHistory()
    let xcode = areaOwner("Xcode"), finder = areaOwner("Finder")
    for i in stride(from: 0, to: 3_600, by: 5) where !(1_800..<2_400).contains(i) {
        let t = areaEpoch.addingTimeInterval(Double(i) + 4.75)
        let busy = i < 1_800
        await h.record(VitalsSample(time: t, durationNanoseconds: 5_000_000_000, values: [
            SeriesValue(.cpuTotal, Int64((busy ? 2.5 : 0.5) * 5e9)),
            SeriesValue(.memoryUsed, 12 * 1_073_741_824), SeriesValue(.swapUsed, 1_073_741_824),
            SeriesValue(.systemEnergy, Int64((busy ? 20 : 6) * 5e9)),
            SeriesValue(.networkIn, 50_000), SeriesValue(.networkOut, 10_000),
            SeriesValue(.cpuTemperature, busy ? 85_000 : 55_000),
        ]))
        var owners = [OwnerReading(owner: finder, values: [.cpuTime: OwnerValue(Int64(0.2 * 5e9))])]
        if busy { owners.append(OwnerReading(owner: xcode, values: [.cpuTime: OwnerValue(Int64(2 * 5e9))])) }
        await h.record(UsageSample(time: t, durationNanoseconds: 5_000_000_000, owners: owners))
    }
    await h.recordGap(Gap(start: areaAt(30), end: areaAt(40), reason: .sleep))
    await h.addMarker(Marker(time: areaAt(5), kind: .launch, owner: xcode, detail: ""))
    await h.flush()
    return h
}

@MainActor @Suite struct TimelineAreaTests {
    func model(_ h: (any HistoryQuerying)?) -> TimelineViewModel {
        TimelineViewModel(source: { h }, now: { areaAt(60) })
    }

    @Test func unknownIsNeverZeroWhileLoading() async {
        let vm = model(await areaHistory())
        #expect(vm.phase == .loading)
        #expect(vm.data == nil)
        let lane = Lane(kind: .cpu, title: "CPU", unit: .cores, points: [], secondary: [], stack: [], compare: [], ceiling: 1, coarsestStep: 0)
        #expect(vm.value(of: lane) == nil)
    }

    @Test func noHistoryAndNoStore() async {
        let empty = model(InMemoryHistory())
        await empty.load()
        #expect(empty.phase == .empty("No history recorded in the last 1 h"))
        let none = model(nil)
        await none.load()
        #expect(none.phase == .unavailable("Recorded history could not be opened"))
    }

    @Test func lanesGapsMarkersAndStack() async throws {
        let vm = model(await areaHistory())
        await vm.load()
        #expect(vm.phase == .ready)
        let data = try #require(vm.data)
        #expect(data.lanes.map(\.kind) == [.cpu, .memory, .energy, .network, .temperature])
        let cpu = data.lanes[0]
        #expect(cpu.stack.map(\.name) == ["Xcode", "Finder", "Other"])
        #expect(data.gaps.count == 1)
        #expect(abs(data.gaps[0].x0 - 0.5) < 1e-9 && abs(data.gaps[0].x1 - 40.0 / 60) < 1e-9)
        #expect(data.markers.map(\.kind) == [.launch])
        #expect(abs(data.markers[0].x - 5.0 / 60) < 1e-9)
        // The line breaks at the sleep: two pieces.
        #expect(LaneRuns.pieces(cpu.points, gaps: data.gaps).count == 2)
        #expect(cpu.compare.isEmpty, "nothing was recorded an hour earlier")
    }

    @Test func playheadValuesAndOwners() async throws {
        let vm = model(await areaHistory())
        await vm.load()
        let data = try #require(vm.data)
        vm.pin(at: 10.0 / 60)
        #expect(vm.pinned)
        #expect(abs((vm.value(of: data.lanes[0]) ?? 0) - 2.5) < 1e-6)
        #expect(vm.playheadRows.map(\.name) == ["Xcode", "Finder"])
        // In the sleep the value is unknown, not zero.
        vm.pin(at: 35.0 / 60)
        #expect(vm.value(of: data.lanes[0]) == nil)
        #expect(vm.playheadRows.isEmpty)
        // Hover does not move a pinned playhead; release clears it.
        vm.hover(at: 0.9)
        #expect(vm.playhead == areaAt(35))
        vm.releasePlayhead()
        #expect(vm.playhead == nil && !vm.pinned)
    }

    @Test func aPlayheadOutsideANewRangeGoesBackToNow() async throws {
        let vm = model(await areaHistory())
        vm.range = .sixHours
        await vm.load()
        // Three hours back: inside six hours, outside the last hour.
        vm.pin(at: 0.5)
        #expect(vm.playhead == areaAt(60 - 180))
        vm.range = .hour
        await vm.load()
        #expect(vm.playhead == nil && !vm.pinned, "not drawn clamped to the left edge")
        // A playhead the new range still holds stays where it was pinned.
        vm.pin(at: 0.5)
        vm.range = .sixHours
        await vm.load()
        #expect(vm.playhead == areaAt(30) && vm.pinned)
    }

    @Test func arrowsStepOneBucket() async throws {
        let vm = model(await areaHistory())
        await vm.load()
        vm.pin(at: 0.5)
        let start = try #require(vm.playhead)
        vm.step(1)
        #expect(vm.playhead == start.addingTimeInterval(10))
        vm.step(-1); vm.step(-1)
        #expect(vm.playhead == start.addingTimeInterval(-10))
    }

    @Test func stretchSummaryFromStoredSums() async throws {
        let vm = model(await areaHistory())
        await vm.load()
        vm.select(from: 0, to: 0.25)   // minutes 0–15
        let stretch = try #require(vm.selection)
        let s = try await TimelineLoader.summary(await areaHistory(), stretch)
        #expect(abs((s.cpuAverage?.value ?? 0) - 2.5) < 1e-6)
        #expect(abs((s.coreTime?.value ?? 0) - 2.5 * 900) < 1)
        #expect(s.leadingOwner?.name == "Xcode")
        #expect(abs((s.energy?.value ?? 0) - 20 * 900 / 3_600) < 1e-6)
        #expect(s.hottest?.value == 85)
        // A click (no width) is not a selection.
        vm.select(from: 0.3, to: 0.3)
        #expect(vm.selection == nil)
    }

    @Test func honestStepLabels() {
        #expect(TimelineMath.stepLabel(10) == "10 s")
        #expect(TimelineMath.stepLabel(300) == "5 min")
        #expect(TimelineMath.stepLabel(3_600) == "1 h")
        #expect(TimelineMath.stepLabel(43_200) == "12 h")
        #expect(TimelineRange.allCases.map(\.step) == [10, 60, 300, 1_800, 10_800, 43_200])
        #expect(TimelineRange.quarter.comparePeriod == nil)
    }

    @Test func beforeTheFirstSampleIsNotRecorded() async throws {
        let h = await areaHistory()
        let late = TimelineViewModel(source: { h }, now: { areaAt(90) })   // range 30–90: first sample is in range
        await late.load()
        #expect(late.data?.gaps.first?.x0 == 0 || late.data?.gaps.first?.reason == .sleep)
        let early = TimelineViewModel(source: { h }, now: { areaAt(80) })
        early.range = .sixHours
        await early.load()
        let first = try #require(early.data?.gaps.first)
        #expect(first.x0 == 0 && first.reason == .notRunning)
        // The 6 h range ending at minute 80 starts at minute −280; recording starts at minute 0.
        #expect(abs(first.x1 - 280.0 / 360) < 0.001)
    }

    @Test func jitterJoinsGapsBreak() {
        func p(_ a: Double, _ b: Double) -> LanePoint {
            LanePoint(start: areaEpoch, width: 10, x0: a, x1: b, value: 1, low: 1, high: 1, y: 0.5, yLow: 0.5, yHigh: 0.5, estimated: false)
        }
        // One missing step is joined; two missing steps break; a recorded gap breaks even one.
        #expect(LaneRuns.pieces([p(0, 0.1), p(0.2, 0.3)]).count == 1)
        #expect(LaneRuns.pieces([p(0, 0.1), p(0.3, 0.4)]).count == 2)
        #expect(LaneRuns.pieces([p(0, 0.1), p(0.2, 0.3)], gaps: [AxisGap(x0: 0.12, x1: 0.18, reason: .sleep)]).count == 2)
        #expect(StretchCard.coreMinutes(5_340) == "89 core-minutes")
        #expect(StretchCard.coreMinutes(60) == "1.0 core-minute")
        #expect(StretchCard.coreMinutes(1) == "<0.1 core-minutes")
    }

    @Test func staleAfterClose() async {
        let vm = model(await areaHistory())
        vm.activate()
        await vm.load()
        vm.deactivate()
        #expect(vm.phase == .stale(since: areaAt(60)))
    }
}

@MainActor @Suite struct TimelineRenderTests {
    @Test func renderPreviewAndRecorded() async throws {
        guard AreaRenderer.folder != nil else { return }
        let end = Date()
        let vm = TimelineViewModel(source: { PreviewHistory.hour(ending: end) }, now: { end })
        await vm.load()
        vm.pin(at: 0.3)
        let preview = PreviewHistory.hour(ending: end)
        vm.select(from: 0.18, to: 0.42)
        if let sel = vm.selection { _ = try? await TimelineLoader.summary(preview, sel) }
        try? await Task.sleep(for: .milliseconds(300))
        AreaRenderer.write("area-timeline") { TimelineContent(vm: vm) }
        let real = TimelineViewModel(source: { RecordedPreview.reader() })
        await real.load()
        AreaRenderer.write("area-timeline-recorded") { TimelineContent(vm: real) }
        let loading = TimelineViewModel(source: { nil })
        AreaRenderer.write("area-timeline-loading") { TimelineContent(vm: loading) }
    }
}
