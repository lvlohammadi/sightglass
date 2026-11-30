import Foundation
import SightglassEngine

/// A worktree layer in a stacked graph.
public struct WorktreeSlice: Sendable, Equatable, Hashable, Codable {
    /// The worktree's path; nil for processes not in any worktree.
    public var path: String?
    /// "repo / branch", or "Not in a worktree".
    public var title: String
}

/// Worktrees stacked over a range: the top worktrees of the whole range plus "other".
public struct StackedWorktrees: Sendable, Equatable {
    /// What is measured (CPU time, energy or memory; the engine gives no disk or network per worktree).
    public var measure: OwnerMeasure
    /// The range asked for.
    public var range: DateInterval
    /// The layers, busiest first.
    public var worktrees: [WorktreeSlice]
    /// Steps in time order; `values` follows `worktrees`.
    public var points: [StackedPoint]
    /// Stretches with no recording that overlap the range.
    public var gaps: [Gap]
}

/// A selected range as plain data, for export as JSON. Every number is from stored history.
public struct HistoryExport: Sendable, Codable, Equatable {
    /// One series' points.
    public struct Series: Sendable, Codable, Equatable {
        /// The series name, such as `cpu.total`.
        public var key: String
        /// The display unit of the values ("cores", "W", "B/s", "B", "°C", "fraction", "level").
        public var unit: String
        /// Buckets in time order.
        public var points: [Point]
    }

    /// One bucket.
    public struct Point: Sendable, Codable, Equatable {
        /// Start of the bucket.
        public var start: Date
        /// Width of the bucket in seconds.
        public var seconds: Double
        /// Exact average in the series' display unit.
        public var average: Double
        /// Lowest single sample.
        public var minimum: Double
        /// Highest single sample.
        public var maximum: Double
        /// Samples in the bucket.
        public var samples: Int
        /// True when a sample was an estimate.
        public var estimated: Bool
    }

    /// One owner's exact total over the range.
    public struct OwnerTotal: Sendable, Codable, Equatable {
        /// Nil when names are hidden.
        public var name: String?
        /// The owner kind, or "other".
        public var kind: String
        /// The exact integer sum in the measure's unit.
        public var sum: Int64
        /// Share of the measured total, 0...1.
        public var share: Double
    }

    /// Start of the range.
    public var start: Date
    /// End of the range.
    public var end: Date
    /// The series asked for.
    public var series: [Series]
    /// CPU time per owner in core-nanoseconds; the last entry, kind "other", is everyone else.
    public var cpuOwners: [OwnerTotal]
    /// Stretches with no recording.
    public var gaps: [ExportGap]

    /// A gap in the export.
    public struct ExportGap: Sendable, Codable, Equatable {
        /// First instant without samples.
        public var start: Date
        /// First instant with samples again.
        public var end: Date
        /// Why nothing was recorded.
        public var reason: String
    }
}

extension HistoryUnit {
    /// The display unit's short name.
    public var displayName: String {
        switch self {
        case .coreNanoseconds: "cores"
        case .nanojoules: "W"
        case .bytes: "B"
        case .millidegreesCelsius: "°C"
        case .partsPerMillion: "fraction"
        case .level: "level"
        case .microseconds: "ms"
        }
    }
}

extension HistoryQuerying {
    /// True when any vitals bucket was recorded in the range. The SQLite reader answers with a
    /// few index probes; this default asks for the CPU total.
    public func hasHistory(in range: DateInterval) async throws -> Bool {
        try await totals(.cpuTotal, in: range).sampleCount > 0
    }

    /// Worktrees stacked over a range. Only the stores in this module record worktrees.
    public func stackedWorktrees(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                                 top: Int) async throws -> StackedWorktrees {
        StackedWorktrees(measure: measure, range: range, worktrees: [], points: [], gaps: [])
    }

    /// A range as plain data: the given series at `step`, CPU owners (top `owners` plus
    /// "other") and gaps. With `hideNames`, owner names are left out.
    public func export(_ range: DateInterval, series: [SeriesDescriptor], step: TimeInterval, owners: Int = 10,
                       hideNames: Bool = false) async throws -> HistoryExport {
        var out: [HistoryExport.Series] = []
        for descriptor in series {
            let result = try await self.series(descriptor, in: range, step: step)
            let unit = descriptor.kind == .counter && descriptor.unit == .bytes ? "B/s" : descriptor.unit.displayName
            out.append(HistoryExport.Series(key: descriptor.key.rawValue, unit: unit, points: result.points.map {
                HistoryExport.Point(start: $0.start, seconds: $0.width, average: $0.average, minimum: $0.minimum,
                                    maximum: $0.maximum, samples: $0.sampleCount, estimated: $0.estimated)
            }))
        }
        let totals = try await ownerTotals(.cpuTime, in: range, limit: owners)
        var cpu = totals.owners.map {
            HistoryExport.OwnerTotal(name: hideNames ? nil : $0.owner?.name, kind: $0.owner?.id.kind.rawValue ?? "other",
                                     sum: $0.sum, share: $0.share)
        }
        if let other = totals.other { cpu.append(HistoryExport.OwnerTotal(name: nil, kind: "other", sum: other.sum, share: other.share)) }
        let gaps = try await self.gaps(in: range).map {
            HistoryExport.ExportGap(start: $0.start, end: $0.end, reason: String(describing: $0.reason))
        }
        return HistoryExport(start: range.start, end: range.end, series: out, cpuOwners: cpu, gaps: gaps)
    }
}
