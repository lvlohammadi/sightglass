import Foundation
import SightglassHistory
import SwiftUI

/// One step of the usual range, placed in a graph: x from 0 to 1 across the range, y from 0 to
/// 1 of the graph's ceiling (lower and upper quartile of that hour of day on this Mac).
struct BandStep: Equatable, Sendable {
    var x0: Double
    var x1: Double
    var yLow: Double
    var yHigh: Double
    /// The median, for a hover or a label.
    var median: Double
}

/// "Normal for this Mac" (DESIGN 15.4) as a soft band behind a line. Any graph can draw it:
/// load the band for its subject and range, place it with the graph's ceiling, and put
/// `BaselineBandView` under the line. Hours without enough history have no band.
enum BaselineBands {
    /// The usual range of `subject` for each step of `range`, from the 7-day hourly baseline.
    static func load(_ history: any HistoryQuerying, _ subject: BaselineSubject, in range: DateInterval, step: TimeInterval,
                     timeZone: TimeZone = .current) async throws -> [BaselineBandPoint] {
        try await history.baselineBand(subject, window: .week, in: range, step: max(step, 60), timeZone: timeZone)
    }

    /// Steps placed in a graph whose top is `ceiling` (same units as the subject's display
    /// units, times `scale`). Steps without a band are left out.
    static func place(_ points: [BaselineBandPoint], range: DateInterval, ceiling: Double, scale: Double = 1) -> [BandStep] {
        guard range.duration > 0, ceiling > 0 else { return [] }
        func x(_ t: Date) -> Double { min(1, max(0, t.timeIntervalSince(range.start) / range.duration)) }
        return points.compactMap { p in
            guard case .ready(let band) = p.status else { return nil }
            return BandStep(x0: x(p.start), x1: x(p.start.addingTimeInterval(p.width)),
                            yLow: min(1, band.lower * scale / ceiling), yHigh: min(1, band.upper * scale / ceiling), median: band.median * scale)
        }
    }

    /// The highest value the band reaches, so a graph's ceiling can include it.
    static func top(_ points: [BaselineBandPoint], scale: Double = 1) -> Double {
        points.compactMap { if case .ready(let b) = $0.status { b.upper * scale } else { nil } }.max() ?? 0
    }
}

/// The band as stepped rectangles.
struct BaselineBandShape: Shape {
    var steps: [BandStep]
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for s in steps where s.x1 > s.x0 {
            let top = rect.maxY - CGFloat(s.yHigh) * rect.height
            let bottom = rect.maxY - CGFloat(s.yLow) * rect.height
            path.addRect(CGRect(x: rect.minX + CGFloat(s.x0) * rect.width, y: top,
                                width: CGFloat(s.x1 - s.x0) * rect.width, height: max(1, bottom - top)))
        }
        return path
    }
}

/// The band drawn under a graph's line, in the graph's own colour, quietly.
struct BaselineBandView: View {
    var steps: [BandStep]
    var color: Color
    var body: some View {
        BaselineBandShape(steps: steps)
            .fill(color.opacity(0.13))
            .accessibilityHidden(true)
    }
}
