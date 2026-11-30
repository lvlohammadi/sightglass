import Foundation
import SightglassEngine
import SightglassHistory

/// Series the rules read that the recorder does not store yet. Their keys are fixed here so the
/// recorder can add them without changing a rule. A rule whose series was never recorded
/// produces nothing and says why in `RuleNote`.
public enum InsightSeries {
    /// Free space on the boot volume (available for important use, as Finder counts it), in bytes.
    public static let diskAvailable = SeriesDescriptor(key: "disk.available", kind: .gauge, unit: .bytes)
    /// Capacity of the boot volume, in bytes.
    public static let diskCapacity = SeriesDescriptor(key: "disk.capacity", kind: .gauge, unit: .bytes)
    /// Fastest fan, in revolutions per minute (stored as a plain integer level).
    public static let fanSpeed = SeriesDescriptor(key: "thermal.fan", kind: .gauge, unit: .level)
    /// 1 while the Mac has a primary network interface with a route, 0 while it has none.
    public static let networkConnected = SeriesDescriptor(key: "network.connected", kind: .gauge, unit: .level)
    /// 1 while running on battery, 0 on power.
    public static let onBattery = SeriesDescriptor(key: "power.onBattery", kind: .gauge, unit: .level)
}

/// The fixed thresholds of every rule. The defaults are the product's; tests change them to
/// put a history exactly on either side of a boundary.
public struct InsightThresholds: Sendable, Equatable, Codable {
    /// How far back the rules look from the evaluation time.
    public var lookback: TimeInterval = 3_600
    /// A run that ended at most this long before the evaluation time still counts as ongoing.
    public var ongoingSlack: TimeInterval = 120

    /// Sustained CPU: share of one core an owner must exceed in every minute of the run...
    public var cpuShareOfCore: Double = 0.8
    /// ...for at least this long.
    public var cpuDuration: TimeInterval = 600

    /// Memory pressure: the level that counts as pressure (1 warning, 2 critical).
    public var pressureLevel: Double = 1
    /// How far before the onset to look for launches and growth.
    public var pressureLead: TimeInterval = 600
    /// Smallest owner growth in the lead-up that is named.
    public var pressureGrowthBytes: Double = 512 * 1_048_576

    /// Swap growth: smallest rise from the lowest to the highest minute.
    public var swapGrowthBytes: Double = 1_073_741_824

    /// Leak suspect: how far back to fit a line.
    public var leakWindow: TimeInterval = 7_200
    /// Width of each point of the fit.
    public var leakStep: TimeInterval = 300
    /// Fewest points with the owner present.
    public var leakMinimumPoints: Int = 6
    /// Smallest growth over the fit.
    public var leakGrowthBytes: Double = 512 * 1_048_576
    /// Smallest R² of the fit.
    public var leakMinimumFit: Double = 0.8
    /// Smallest share of steps that did not shrink.
    public var leakMinimumRising: Double = 0.8

    /// Thermal throttling: the thermal pressure level that counts (2 serious, 3 critical).
    public var throttleLevel: Double = 2

    /// Battery drain: smallest fall in charge (a fraction; 0.05 is 5 percentage points)...
    public var drainFraction: Double = 0.05
    /// ...over at least this long.
    public var drainDuration: TimeInterval = 600

    /// Disk filling: how far back to fit free space.
    public var diskWindow: TimeInterval = 6 * 3_600
    /// Width of each point of the fit.
    public var diskStep: TimeInterval = 60
    /// Recorded free-space history needed before any date is projected.
    public var diskMinimumHistory: TimeInterval = 3 * 3_600
    /// Smallest loss of free space over the fit, in bytes.
    public var diskLossBytes: Double = 2e9
    /// Smallest R² of the fit.
    public var diskMinimumFit: Double = 0.7
    /// Projections further out than this are not reported, in seconds.
    public var diskHorizon: TimeInterval = 30 * 86_400

    /// Network: smallest per-owner traffic over the lookback before a share is judged.
    public var networkBytes: Double = 100e6
    /// Share of all per-owner traffic one owner must exceed.
    public var networkShare: Double = 0.7

    /// Idle cost: how long the holder must have done nothing.
    public var idleDuration: TimeInterval = 1_800
    /// Smallest memory held.
    public var idleMemoryBytes: Double = 512 * 1_048_576
    /// Smallest disk held, in bytes (decimal).
    public var idleDiskBytes: Double = 1e9
    /// Most CPU (share of one core) that still counts as doing nothing.
    public var idleCPUShare: Double = 0.01
    /// Fewest seconds of recorded time in the idle window before "did nothing" is claimed.
    public var idleMinimumCoverage: Double = 0.9

    /// Connectivity: shortest drop that counts.
    public var dropDuration: TimeInterval = 30
    /// Internet quality: loss to the public target that counts as poor, 0...1.
    public var poorLoss: Double = 0.05
    /// Internet quality: round trip to the public target that counts as poor, in milliseconds.
    public var poorLatencyMilliseconds: Double = 150
    /// Internet quality: shortest poor stretch that is reported.
    public var poorDuration: TimeInterval = 10 * 60

    /// The product defaults.
    public init() {}
}

/// Something that holds disk space and can be idle: a worktree or a model, sized by the
/// module that owns it (the developer or AI module). Insights does not measure disk itself.
public struct DiskHolding: Sendable, Hashable, Codable {
    /// What holds the space.
    public var entity: InsightEntity
    /// Bytes held, decimal.
    public var bytes: Double
    /// When the size was measured.
    public var measuredAt: Date
    /// The worktree path whose processes count as activity; nil when activity cannot be read
    /// from history (then the holding is judged only by `lastActivity`).
    public var worktreePath: String?
    /// Last activity known to the module that owns it (a commit, a model load), if any.
    public var lastActivity: Date?

    /// Creates a holding.
    public init(entity: InsightEntity, bytes: Double, measuredAt: Date, worktreePath: String? = nil, lastActivity: Date? = nil) {
        self.entity = entity; self.bytes = bytes; self.measuredAt = measuredAt
        self.worktreePath = worktreePath; self.lastActivity = lastActivity
    }
}
