import Foundation
import Testing
import SightglassEngine
import SightglassHistory
import SightglassInsights
@testable import SightglassUI

@MainActor @Suite struct WhyEntryTests {
    @Test func opensWithTheCurrentExplanation() async {
        let h = await areaHistory()
        let vm = InsightsViewModel(report: { (nil, .idle) }, history: { h }, persist: false, now: { areaAt(20) })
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
