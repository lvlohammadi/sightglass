import CoreGraphics
import Testing
@testable import SightglassUI

@Suite struct SeriesLayoutTests {
    let rect = CGRect(x: 0, y: 0, width: 100, height: 50)

    @Test func gapsSplitTheLineAndAreNeverDrawnAsZero() {
        let runs = SeriesLayout.runs([0.5, 0.5, nil, nil, 0.5], slots: 5, ceiling: 1, in: rect)
        #expect(runs.count == 2)
        #expect(runs[0].count == 2)
        #expect(runs[1].count == 1)
        // No point sits on the bottom edge where the gap is.
        #expect(runs.flatMap { $0 }.allSatisfy { abs($0.y - 25) < 0.01 })
    }

    @Test func fillsFromTheRightWhileHistoryIsShort() throws {
        let runs = SeriesLayout.runs([0.2, 0.4], slots: 11, ceiling: 1, in: rect)
        let last = try #require(runs.last?.last)
        #expect(last.x == 100)
        #expect(runs[0][0].x == 90)
    }

    @Test func valuesAreClampedToTheRect() {
        let points = SeriesLayout.runs([-1, 0, 1, 7, .infinity], slots: 5, ceiling: 1, in: rect).flatMap { $0 }
        #expect(points.count == 4)          // infinity is not a value
        #expect(points.allSatisfy { $0.y >= 0 && $0.y <= 50 })
    }

    @Test func automaticCeilingLeavesHeadroom() throws {
        let points = SeriesLayout.runs([1, 2, 4], slots: 3, ceiling: nil, in: rect).flatMap { $0 }
        let top = try #require(points.map(\.y).min())
        #expect(top > 2)                     // 4 sits below the top edge, not on it
    }

    @Test func onlyTheNewestSamplesAreShown() {
        let values: [Double?] = (0..<500).map { Double($0) / 500 }
        let runs = SeriesLayout.runs(values, slots: 120, ceiling: 1, in: rect)
        #expect(runs.flatMap { $0 }.count == 120)
    }

    @Test func emptyOrDegenerateInputDrawsNothing() {
        #expect(SeriesLayout.runs([], slots: 10, ceiling: 1, in: rect).isEmpty)
        #expect(SeriesLayout.runs([nil, nil], slots: 10, ceiling: 1, in: rect).isEmpty)
        #expect(SeriesLayout.runs([1], slots: 10, ceiling: 1, in: .zero).isEmpty)
    }

    @Test func newestDotOnlyForACurrentSample() {
        let stale = NewestPoint(values: [0.5, nil], slots: 2, ceiling: 1, radius: 2).path(in: rect)
        #expect(stale.isEmpty)
        let live = NewestPoint(values: [nil, 0.5], slots: 2, ceiling: 1, radius: 2).path(in: rect)
        #expect(!live.isEmpty)
    }
}

@MainActor @Suite struct PlayheadTests {
    @Test func pointerMapsToTheNearestBucket() {
        #expect(HistoryGraph.bucket(x: 0, width: 100, buckets: 11) == 0)
        #expect(HistoryGraph.bucket(x: 100, width: 100, buckets: 11) == 10)
        #expect(HistoryGraph.bucket(x: 54, width: 100, buckets: 11) == 5)
        #expect(HistoryGraph.bucket(x: -20, width: 100, buckets: 11) == 0)
        #expect(HistoryGraph.bucket(x: 500, width: 100, buckets: 11) == 10)
        #expect(HistoryGraph.bucket(x: 50, width: 0, buckets: 11) == 0)
    }

    @Test func bandsBreakAtGaps() {
        let band = BandShape(lower: [0, 0, nil, 0, 0], upper: [1, 1, nil, 1, 1], ceiling: 2)
        #expect(!band.path(in: CGRect(x: 0, y: 0, width: 100, height: 10)).isEmpty)
        let nothing = BandShape(lower: [nil, nil], upper: [nil, nil], ceiling: 2)
        #expect(nothing.path(in: CGRect(x: 0, y: 0, width: 100, height: 10)).isEmpty)
    }
}
