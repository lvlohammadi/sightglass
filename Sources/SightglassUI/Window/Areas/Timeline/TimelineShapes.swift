import SwiftUI

/// Pieces of a series that touch: a new piece starts where a step does not meet the previous one.
enum LaneRuns {
    /// One missing step with no recorded gap is sampling jitter and is joined; a recorded gap
    /// (hatched) always breaks the line.
    static func pieces(_ points: [LanePoint], gaps: [AxisGap] = []) -> [[LanePoint]] {
        var out: [[LanePoint]] = []
        for p in points {
            if let last = out.last?.last, p.x0 <= last.x1 + (last.x1 - last.x0) + 0.0005,
               !gaps.contains(where: { $0.x1 > last.x1 - 0.0001 && $0.x0 < p.x0 + 0.0001 && $0.x1 - $0.x0 > 0.0001 }) {
                out[out.count - 1].append(p)
            } else {
                out.append([p])
            }
        }
        return out
    }

    static func x(_ p: LanePoint, _ rect: CGRect) -> CGFloat { rect.minX + CGFloat((p.x0 + p.x1) / 2) * rect.width }
    static func y(_ v: Double, _ rect: CGRect) -> CGFloat { rect.maxY - CGFloat(v) * rect.height }
}

/// The average as a line, broken at gaps.
struct LaneLine: Shape {
    var points: [LanePoint]
    var gaps: [AxisGap] = []
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for piece in LaneRuns.pieces(points, gaps: gaps) {
            guard let first = piece.first else { continue }
            if piece.count == 1 {
                path.move(to: CGPoint(x: rect.minX + CGFloat(first.x0) * rect.width, y: LaneRuns.y(first.y, rect)))
                path.addLine(to: CGPoint(x: rect.minX + CGFloat(first.x1) * rect.width, y: LaneRuns.y(first.y, rect)))
                continue
            }
            path.move(to: CGPoint(x: LaneRuns.x(first, rect), y: LaneRuns.y(first.y, rect)))
            for p in piece.dropFirst() { path.addLine(to: CGPoint(x: LaneRuns.x(p, rect), y: LaneRuns.y(p.y, rect))) }
        }
        return path
    }
}

/// Filled from the bottom to the series, broken at gaps.
struct LaneArea: Shape {
    var points: [LanePoint]
    var gaps: [AxisGap] = []
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for piece in LaneRuns.pieces(points, gaps: gaps) {
            guard let first = piece.first, let last = piece.last else { continue }
            let left = rect.minX + CGFloat(first.x0) * rect.width, right = rect.minX + CGFloat(last.x1) * rect.width
            path.move(to: CGPoint(x: left, y: rect.maxY))
            path.addLine(to: CGPoint(x: left, y: LaneRuns.y(first.y, rect)))
            for p in piece { path.addLine(to: CGPoint(x: LaneRuns.x(p, rect), y: LaneRuns.y(p.y, rect))) }
            path.addLine(to: CGPoint(x: right, y: LaneRuns.y(last.y, rect)))
            path.addLine(to: CGPoint(x: right, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

/// The minimum-to-maximum of each bucket as a soft band (DESIGN 7.1.1, "Buckets are honest").
struct LaneBand: Shape {
    var points: [LanePoint]
    var gaps: [AxisGap] = []
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for piece in LaneRuns.pieces(points, gaps: gaps) where piece.count > 1 {
            guard let first = piece.first else { continue }
            path.move(to: CGPoint(x: LaneRuns.x(first, rect), y: LaneRuns.y(first.yHigh, rect)))
            for p in piece.dropFirst() { path.addLine(to: CGPoint(x: LaneRuns.x(p, rect), y: LaneRuns.y(p.yHigh, rect))) }
            for p in piece.reversed() { path.addLine(to: CGPoint(x: LaneRuns.x(p, rect), y: LaneRuns.y(p.yLow, rect))) }
            path.closeSubpath()
        }
        return path
    }
}

/// Diagonal hatching over stretches with no recording.
struct GapHatch: Shape {
    var gaps: [AxisGap]
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for gap in gaps {
            let x0 = rect.minX + CGFloat(gap.x0) * rect.width, x1 = rect.minX + CGFloat(gap.x1) * rect.width
            guard x1 - x0 >= 1 else { continue }
            var x = x0 - rect.height
            while x < x1 {
                let a = CGPoint(x: max(x0, x), y: rect.maxY - max(0, x0 - x))
                let bx = min(x1, x + rect.height)
                let b = CGPoint(x: bx, y: rect.maxY - (bx - x))
                path.move(to: a)
                path.addLine(to: b)
                x += 6
            }
        }
        return path
    }
}

/// A vertical line at a fraction of the width.
struct VerticalMark: Shape {
    var x: Double
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let px = rect.minX + CGFloat(x) * rect.width
        p.move(to: CGPoint(x: px, y: rect.minY))
        p.addLine(to: CGPoint(x: px, y: rect.maxY))
        return p
    }
}

/// Short ticks on the time axis.
struct AxisTicks: Shape {
    var xs: [Double]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for x in xs {
            let px = rect.minX + CGFloat(x) * rect.width
            p.addRoundedRect(in: CGRect(x: px - 1.5, y: rect.minY, width: 3, height: rect.height), cornerSize: CGSize(width: 1.5, height: 1.5))
        }
        return p
    }
}
