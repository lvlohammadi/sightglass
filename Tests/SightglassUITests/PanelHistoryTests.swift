import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory
@testable import SightglassUI

/// Playhead, selection and past stretches in the panels (DESIGN.md 7.1.1), and the Lens verdict
/// against the learned baseline (DESIGN.md 15.4).
@MainActor
@Suite struct PanelHistoryTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func hoverFollowsUntilPinnedAndAClickReleases() {
        let p = GraphPlayhead()
        p.hover(t0)
        #expect(p.time == t0 && p.past == nil)
        p.toggle(at: t0)
        #expect(p.past == t0)
        p.hover(t0.addingTimeInterval(30))
        #expect(p.time == t0)
        p.toggle(at: nil)
        #expect(p.past == nil && p.time == nil)
    }

    @Test func dragSelectsAStretchInEitherDirection() {
        let p = GraphPlayhead()
        p.toggle(at: t0)
        p.select(t0.addingTimeInterval(60), t0)
        #expect(p.selection == DateInterval(start: t0, end: t0.addingTimeInterval(60)))
        #expect(p.past == nil)
        p.select(t0, t0)
        #expect(p.selection == nil)
    }

    @Test func pastIntervalIsSelectionThenPinThenRange() {
        let p = GraphPlayhead()
        #expect(RecordedProcesses.interval(playhead: p, range: .live, now: t0) == nil)
        let day = RecordedProcesses.interval(playhead: p, range: .day, now: t0.addingTimeInterval(25))
        #expect(day?.duration == GraphRange.day.span)
        #expect(day == RecordedProcesses.interval(playhead: p, range: .day, now: t0.addingTimeInterval(50)))
        p.toggle(at: t0)
        let bucket = RecordedProcesses.interval(playhead: p, range: .live, now: t0)
        #expect(bucket?.duration == 10 && bucket?.contains(t0) == true)
        p.select(t0, t0.addingTimeInterval(120))
        #expect(RecordedProcesses.interval(playhead: p, range: .week, now: t0)?.duration == 120)
    }

    @Test func nearestIndexOfAMoment() {
        let times = (0..<5).map { t0.addingTimeInterval(Double($0) * 10) }
        #expect(GraphPlayhead.index(of: t0.addingTimeInterval(14), in: times) == 1)
        #expect(GraphPlayhead.index(of: t0.addingTimeInterval(99), in: times) == 4)
        #expect(GraphPlayhead.index(of: t0, in: []) == nil)
    }

    func band(_ lower: Double, _ upper: Double) -> BaselineBand {
        BaselineBand(hourOfDay: 10, hours: 7, estimatedHours: 0, median: (lower + upper) / 2, lower: lower, upper: upper)
    }

    @Test func lensUsesTheLearnedBandWhenThereIsOne() {
        let calm: [Double?] = Array(repeating: 0.05, count: 30)
        let usual = Baselines.compare(0.3, band: band(0.2, 0.5))
        #expect(LensSummary.verdict(now: 0.3, comparison: usual, hour: calm) == (.usual, .learned))
        #expect(LensSummary.verdict(now: 0.9, comparison: Baselines.compare(0.9, band: band(0.2, 0.5)), hour: calm) == (.higher, .learned))
        #expect(LensSummary.verdict(now: 0.3, comparison: nil, hour: calm) == (.higher, .lastHour))
    }

    @Test func kindActivityBucketsWiderSpans() {
        let interval = DateInterval(start: t0, duration: 180)
        let out = RecordedSeries.bucket([(start: t0.addingTimeInterval(20), end: t0.addingTimeInterval(50), value: 1.5)], in: interval, slots: 18)
        #expect(out[2...4].allSatisfy { $0 == 1.5 })
        #expect(out[1] == nil && out[5] == nil)
    }
}
