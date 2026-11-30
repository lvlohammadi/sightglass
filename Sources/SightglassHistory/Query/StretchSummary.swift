import Foundation
import SightglassEngine

/// What a selected stretch of the graph comes to (DESIGN 7.1.1): one summary line and the owner
/// rows, all from stored integer sums.
public struct StretchSummary: Sendable, Equatable {
    /// The range asked for.
    public var range: DateInterval
    /// What was actually summed; nil when nothing was recorded.
    public var summed: DateInterval?
    /// Average cores busy over the stretch; nil when CPU was not recorded.
    public var averageCores: Double?
    /// Average share of all cores, 0...1, given the core count passed in.
    public var averageShare: Double?
    /// Highest single sample, in cores busy, and when.
    public var peakCores: Double?
    /// When CPU peaked.
    public var peakAt: Date?
    /// CPU time in core-minutes (exact sum ÷ 60 s).
    public var coreMinutes: Double?
    /// Energy the whole machine drew, in watt-hours; nil when system power was not recorded.
    public var wattHours: Double?
    /// The owner that used the most CPU time.
    public var leadingOwner: Owner?
    /// Owners by CPU time with share, average and peak; "other" is everyone else, exactly.
    public var owners: OwnerTotals
    /// True when any figure rests on an estimate.
    public var estimated: Bool
}

extension HistoryQuerying {
    /// The summary of a selected stretch: CPU average and peak with its time, core-minutes,
    /// watt-hours, the leading owner and each owner's share of CPU time.
    public func summary(of range: DateInterval, cores: Int, owners limit: Int = 5) async throws -> StretchSummary {
        let cpu = try await totals(.cpuTotal, in: range)
        let energy = try await totals(.systemEnergy, in: range)
        let owners = try await ownerTotals(.cpuTime, in: range, limit: limit)
        let recorded = cpu.sampleCount > 0
        return StretchSummary(
            range: range, summed: cpu.summed ?? owners.summed,
            averageCores: recorded ? cpu.average : nil,
            averageShare: recorded ? cpu.average.map { $0 / Double(max(1, cores)) } : nil,
            peakCores: recorded ? cpu.peak : nil, peakAt: recorded ? cpu.peakAt : nil,
            coreMinutes: recorded ? Double(cpu.sum) / 60e9 : nil,
            wattHours: energy.sampleCount > 0 ? energy.wattHours : nil,
            leadingOwner: owners.owners.first?.owner, owners: owners,
            estimated: cpu.estimated || energy.estimated)
    }
}
