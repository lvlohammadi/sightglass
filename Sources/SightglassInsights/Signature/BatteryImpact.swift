import Foundation
import SightglassEngine
import SightglassHistory

/// One owner's estimated cost in battery time (DESIGN 15.7).
public struct OwnerBatteryImpact: Sendable, Hashable, Codable {
    /// The owner.
    public var owner: Owner
    /// Its average CPU energy rate over the window, in watts.
    public var watts: Double
    /// Its share of measured system power.
    public var share: Double
    /// Estimated minutes of the remaining battery its draw uses: share × remaining minutes.
    public var minutes: Double
    /// The numbers behind the figure; the minutes are always an estimate.
    public var facts: [Fact]
}

/// Battery impact for every owner, or why it is absent.
public enum BatteryImpactResult: Sendable, Hashable, Codable {
    /// Figures for each owner.
    case available(BatteryImpactReport)
    /// No figure is shown, with the reason.
    case unavailable(String)
}

/// The figures behind battery impact.
public struct BatteryImpactReport: Sendable, Hashable, Codable {
    /// The stretch averaged.
    public var window: TimeRange
    /// Measured system power over the window.
    public var systemWatts: Fact
    /// Remaining battery time used as the base, an estimate.
    public var remaining: Fact
    /// Where the remaining time came from ("macOS estimate" or "charge trend").
    public var remainingSource: String
    /// Owners, highest draw first.
    public var owners: [OwnerBatteryImpact]
}

/// Turns owners' shares of measured system power into estimated minutes of battery.
///
/// An owner drawing a share `s` of system power uses `s` of the energy left, so of `T`
/// minutes remaining, `s × T` go to it. Owner power is the CPU energy the kernel charges to
/// its processes; system power also covers the display, GPU and memory, so shares add up to
/// less than one. Absent when system power is unavailable or the Mac is not draining.
public enum BatteryImpact {
    /// Pure arithmetic over measured inputs.
    public static func compute(window: TimeRange, systemWatts: Double?, systemEstimated: Bool = false,
                               remainingMinutes: Double?, remainingSource: String,
                               owners: [(owner: Owner, watts: Double)]) -> BatteryImpactResult {
        guard let system = systemWatts, system.isFinite, system > 0 else {
            return .unavailable(String(localized: "System power is unavailable, so no owner's share of it can be computed.", bundle: .sightglass))
        }
        guard let remaining = remainingMinutes, remaining.isFinite, remaining > 0 else {
            return .unavailable(String(localized: "The Mac is not running down its battery, so there is no battery time to share out.", bundle: .sightglass))
        }
        let rows = owners.filter { $0.watts > 0 }
            .sorted { $0.watts != $1.watts ? $0.watts > $1.watts : $0.owner.id.key < $1.owner.id.key }
            .map { row -> OwnerBatteryImpact in
                let share = min(1, row.watts / system)
                let minutes = share * remaining
                return OwnerBatteryImpact(owner: row.owner, watts: row.watts, share: share, minutes: minutes,
                                          facts: [Fact("power", row.watts, .watts, range: window),
                                                  Fact("share of system power", share, .fraction, range: window, estimated: true),
                                                  Fact("battery time", minutes, .minutes, range: window, estimated: true)])
            }
        return .available(BatteryImpactReport(window: window,
                                              systemWatts: Fact("system power", system, .watts, range: window, estimated: systemEstimated),
                                              remaining: Fact("remaining", remaining, .minutes, estimated: true),
                                              remainingSource: remainingSource, owners: rows))
    }

    /// From history: system power and owner energy over the last `window`, and the remaining
    /// time from `remainingSeconds` (macOS's own estimate, if the caller has it) or from the
    /// charge trend over the last `trendWindow` when charge fell by at least `minimumDrop`.
    public static func evaluate(context c: RuleContext, window: TimeInterval = 300, remainingSeconds: Double? = nil,
                                trendWindow: TimeInterval = 1_800, minimumDrop: Double = 0.02,
                                limit: Int = 10) async throws -> BatteryImpactResult {
        let range = TimeRange(start: c.now.addingTimeInterval(-window), end: c.now)
        let system = try await c.history.totals(.systemEnergy, in: range.interval)
        guard system.sampleCount > 0, let watts = system.average, watts > 0 else {
            return compute(window: range, systemWatts: nil, remainingMinutes: nil, remainingSource: "", owners: [])
        }
        var remaining: Double?
        var source = "macOS estimate"
        if let seconds = remainingSeconds, seconds > 0 {
            remaining = seconds / 60
        } else {
            source = "charge trend"
            let trend = DateInterval(start: c.now.addingTimeInterval(-trendWindow), end: c.now)
            let charge = try await c.history.series(.batteryCharge, in: trend, step: 60)
            if let first = charge.points.first, let last = charge.points.last, last.start > first.start {
                let drop = first.average - last.average
                let hours = last.end.timeIntervalSince(first.start) / 3_600
                if drop >= minimumDrop, hours > 0 { remaining = last.average / (drop / hours) * 60 }
            }
        }
        let owners = try await c.history.ownerTotals(.energy, in: range.interval, limit: limit)
        let rows = owners.owners.compactMap { row in row.owner.map { (owner: $0, watts: row.average) } }
        return compute(window: range, systemWatts: watts, systemEstimated: system.estimated, remainingMinutes: remaining,
                       remainingSource: source, owners: rows)
    }
}
