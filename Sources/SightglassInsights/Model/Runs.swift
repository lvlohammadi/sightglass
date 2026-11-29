import Foundation
import SightglassEngine
import SightglassHistory

/// One step of a level series as the rules see it.
struct Step: Sendable, Equatable {
    var start: Date
    var width: TimeInterval
    /// Average level over the covered time, in display units.
    var level: Double
    /// Highest single sample (series) or the level itself (owner layers).
    var peak: Double
    /// Lowest single sample (series) or the level itself (owner layers).
    var low: Double
    var peakAt: Date
    var covered: Double
    var estimated: Bool

    var end: Date { start.addingTimeInterval(width) }
    var range: TimeRange { TimeRange(start: start, end: end) }

    init(start: Date, width: TimeInterval, level: Double, peak: Double, low: Double, peakAt: Date, covered: Double,
         estimated: Bool) {
        self.start = start; self.width = width; self.level = level; self.peak = peak; self.low = low
        self.peakAt = peakAt; self.covered = covered; self.estimated = estimated
    }

    init(_ point: SeriesPoint) {
        self.init(start: point.start, width: point.width, level: point.average, peak: point.maximum, low: point.minimum,
                  peakAt: point.maximumAt, covered: point.coveredSeconds, estimated: point.estimated)
    }

    /// Steps of a stacked owner layer. A step where the owner has no value by name is left
    /// out: the owner was absent or folded into "other", and its level there is unknown.
    static func layer(_ stacked: StackedOwners, index: Int) -> [Step] {
        stacked.points.compactMap { point in
            guard index < point.values.count, point.values[index] > 0 else { return nil }
            let v = point.values[index]
            return Step(start: point.start, width: point.width, level: v, peak: v, low: v, peakAt: point.start,
                        covered: point.coveredSeconds, estimated: point.estimated)
        }
    }
}

/// A stretch of contiguous steps where a condition held.
struct Run: Sendable, Equatable {
    var steps: [Step]

    var start: Date { steps.first?.start ?? .distantPast }
    var end: Date { steps.last?.end ?? .distantPast }
    var range: TimeRange { TimeRange(start: start, end: end) }
    /// Recorded length: the sum of step widths, so a clock change inside never stretches it.
    var duration: TimeInterval { steps.reduce(0) { $0 + $1.width } }
    /// Width-weighted average level.
    var average: Double {
        let w = duration
        return w > 0 ? steps.reduce(0) { $0 + $1.level * $1.width } / w : 0
    }
    /// The step with the highest peak (earliest on a tie).
    var peakStep: Step? { steps.reduce(nil) { best, s in best.map { s.peak > $0.peak ? s : $0 } ?? s } }
    var estimated: Bool { steps.contains(where: \.estimated) }
}

/// How the rules decide that two steps belong to one stretch.
///
/// - A missing step with no recorded gap is sampling jitter: one step's width of hole is allowed.
/// - A recorded gap of at least `breakingGap` seconds (sleep, pause, the app not running, a
///   stall) between or inside the two steps ends the stretch.
/// - A wall-clock change is not a break: no time passed, so its hole does not count.
enum Runs {
    static let breakingGap: TimeInterval = 60

    static func contiguous(_ a: Step, _ b: Step, gaps: [Gap]) -> Bool {
        let from = a.start, to = b.end
        for gap in gaps where gap.reason != .clockChange {
            if gap.end > from && gap.start < to && gap.end.timeIntervalSince(gap.start) >= breakingGap { return false }
        }
        var hole = b.start.timeIntervalSince(a.end)
        if hole > 0 {
            for gap in gaps where gap.reason == .clockChange {
                let overlap = min(gap.end, b.start).timeIntervalSince(max(gap.start, a.end))
                if overlap > 0 { hole -= overlap }
            }
        }
        return hole <= a.width + 0.001
    }

    /// Stretches where `holds` is true for every step, steps contiguous, and each step at least
    /// half covered by samples.
    static func find(_ steps: [Step], gaps: [Gap], holds: (Step) -> Bool) -> [Run] {
        var runs: [Run] = []
        var current: [Step] = []
        for step in steps {
            let ok = holds(step) && step.covered >= step.width * 0.5
            if ok, let last = current.last, contiguous(last, step, gaps: gaps) {
                current.append(step)
            } else {
                if !current.isEmpty { runs.append(Run(steps: current)) }
                current = ok ? [step] : []
            }
        }
        if !current.isEmpty { runs.append(Run(steps: current)) }
        return runs
    }

    /// Joins runs separated by less than `within` seconds with no breaking gap between them.
    /// The joined run's duration is still the time the condition held.
    static func merge(_ runs: [Run], within: TimeInterval, gaps: [Gap]) -> [Run] {
        var out: [Run] = []
        for run in runs {
            if let last = out.last, run.start.timeIntervalSince(last.end) < within,
               !gaps.contains(where: { $0.reason != .clockChange && $0.end > last.end && $0.start < run.start
                   && $0.end.timeIntervalSince($0.start) >= breakingGap }) {
                out[out.count - 1] = Run(steps: last.steps + run.steps)
            } else {
                out.append(run)
            }
        }
        return out
    }

    /// Splits steps into contiguous pieces regardless of level.
    static func pieces(_ steps: [Step], gaps: [Gap]) -> [[Step]] {
        find(steps, gaps: gaps) { _ in true }.map(\.steps)
    }
}

/// Least-squares line through points, for trends that are reported as estimates.
struct LineFit: Sendable, Equatable {
    /// Change per second.
    var slope: Double
    var intercept: Double
    /// Coefficient of determination, 0...1; 1 when every point lies on the line.
    var r2: Double

    /// Fits `y = intercept + slope · x`; nil with fewer than two distinct x values.
    init?(_ points: [(x: Double, y: Double)]) {
        let n = Double(points.count)
        guard points.count >= 2 else { return nil }
        let mx = points.reduce(0) { $0 + $1.x } / n
        let my = points.reduce(0) { $0 + $1.y } / n
        var sxx = 0.0, sxy = 0.0, syy = 0.0
        for p in points {
            sxx += (p.x - mx) * (p.x - mx)
            sxy += (p.x - mx) * (p.y - my)
            syy += (p.y - my) * (p.y - my)
        }
        guard sxx > 0 else { return nil }
        slope = sxy / sxx
        intercept = my - slope * mx
        r2 = syy > 0 ? (sxy * sxy) / (sxx * syy) : 1
    }
}
