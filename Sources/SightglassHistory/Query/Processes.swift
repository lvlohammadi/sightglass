import Foundation
import SightglassEngine

/// A single process as recorded: pid and name identify it; the owner it was charged to.
public struct RecordedProcess: Sendable, Equatable, Hashable, Codable {
    /// Process id at the time.
    public var pid: Int32
    /// Process name.
    public var name: String
    /// The owner it belonged to; nil when not recorded.
    public var owner: OwnerID?
}

/// One process's totals over a stretch.
public struct ProcessStretch: Sendable, Equatable {
    /// The process.
    public var process: RecordedProcess
    /// Exact integer sum in the measure's unit (core-nanoseconds for CPU, byte-samples for memory).
    public var sum: Int64
    /// Share of the listed processes' total, 0...1.
    public var share: Double
    /// Average over the stretch in display units (cores busy, or bytes).
    public var average: Double
    /// Highest single sample in display units.
    public var peak: Double
    /// When it peaked.
    public var peakAt: Date
}

/// Which processes used a resource over a stretch.
///
/// Only the busiest processes are recorded: the engine lists the top 200 by CPU per sweep and
/// the store keeps the top N per interval by CPU and by memory (coarser intervals for older
/// data), so `total` is the total of the listed processes, not of the machine; use the owner
/// queries for machine totals.
public struct ProcessTotals: Sendable, Equatable {
    /// CPU time or memory.
    public var measure: OwnerMeasure
    /// The range asked for.
    public var range: DateInterval
    /// What was summed; nil when nothing was recorded.
    public var summed: DateInterval?
    /// Exact sum over the listed processes.
    public var total: Int64
    /// Processes kept by name, busiest first.
    public var processes: [ProcessStretch]
    /// The rest of the listed processes, exactly `total` minus the named ones.
    public var other: Int64
}

/// The busiest processes of a range stacked per step, plus "other".
public struct StackedProcesses: Sendable, Equatable {
    /// CPU time or memory.
    public var measure: OwnerMeasure
    /// The range asked for.
    public var range: DateInterval
    /// The layers, busiest first; `StackedPoint.values` follows this order.
    public var processes: [RecordedProcess]
    /// Steps in time order.
    public var points: [StackedPoint]
    /// Stretches with no recording.
    public var gaps: [Gap]
}

extension HistoryQuerying {
    /// Which processes used `measure` (CPU time or memory) over a stretch. Stores without
    /// per-process history answer with nothing.
    public func processTotals(_ measure: OwnerMeasure, in range: DateInterval, limit: Int) async throws -> ProcessTotals {
        ProcessTotals(measure: measure, range: range, summed: nil, total: 0, processes: [], other: 0)
    }

    /// The busiest processes stacked over a range. Stores without per-process history answer with nothing.
    public func stackedProcesses(_ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                                 top: Int) async throws -> StackedProcesses {
        StackedProcesses(measure: measure, range: range, processes: [], points: [], gaps: [])
    }
}

extension HistoryQuerying {
    /// Owners whose name or key contains `text` (case-insensitive), for command-line lookups.
    public func findOwners(matching text: String) async throws -> [Owner] { [] }
}

extension QueryFront {
    static func recordedProcess(_ source: some RowSource, _ slot: Int64) throws -> RecordedProcess? {
        guard let info = try source.subject(slot), let process = info.process else { return nil }
        return RecordedProcess(pid: process.pid, name: process.name, owner: process.owner)
    }

    static func processTotals(_ source: some RowSource, _ measure: OwnerMeasure, in range: DateInterval,
                              limit: Int) throws -> ProcessTotals {
        let (a, b) = bounds(range)
        let rows = try source.usageRows(.processes(measure), from: a, to: b, overlapping: false)
        guard let s = QueryEngine.stretch(rows) else {
            return ProcessTotals(measure: measure, range: range, summed: nil, total: 0, processes: [], other: 0)
        }
        let divisor = measure.unit.displayDivisor
        var listed: [ProcessStretch] = []
        var named: Int64 = 0
        for entry in s.owners.prefix(max(0, limit)) {
            guard let process = try recordedProcess(source, entry.slot) else { continue }
            named = named.saturatingAdd(entry.bucket.sum)
            listed.append(ProcessStretch(process: process, sum: entry.bucket.sum,
                                         share: s.total.sum != 0 ? Double(entry.bucket.sum) / Double(s.total.sum) : 0,
                                         average: QueryEngine.level(entry.bucket.sum, total: s.total, measure: measure),
                                         peak: entry.bucket.maximum / divisor,
                                         peakAt: TimeMath.date(entry.bucket.maximumAtMilliseconds)))
        }
        return ProcessTotals(measure: measure, range: range,
                             summed: DateInterval(start: TimeMath.date(s.first), end: TimeMath.date(s.last)),
                             total: s.total.sum, processes: listed, other: s.total.sum - named)
    }

    static func stackedProcesses(_ source: some RowSource, _ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                                 top: Int) throws -> StackedProcesses {
        let (a, b) = bounds(range)
        let rows = try source.usageRows(.processes(measure), from: a, to: b, overlapping: true)
        let result = QueryEngine.stacked(rows, measure: measure,
                                         step: QueryEngine.step(step, base: source.ownerTiers.baseWidthMilliseconds), top: top)
        var processes: [RecordedProcess] = []
        var keep: [Int] = []
        for (index, slot) in result.slots.enumerated() {
            if let process = try recordedProcess(source, slot) { processes.append(process); keep.append(index) }
        }
        let points = result.points.map { point -> StackedPoint in
            var p = point
            p.values = keep.map { point.values[$0] }
            p.other = point.total - p.values.reduce(0, +)
            return p
        }
        return StackedProcesses(measure: measure, range: range, processes: processes, points: points, gaps: try source.gaps(from: a, to: b))
    }
}
