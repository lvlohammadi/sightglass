/// How much Sightglass reads and records while nobody is looking.
public enum PerformanceMode: String, Sendable, Codable, CaseIterable, Hashable {
    /// Reads only what the menu bar shows, at its refresh; everything else slowly, for history.
    case efficient
    /// Everything every 2 s, processes every 10 s.
    case balanced
    /// Everything every second, processes every 5 s: the full-resolution hour.
    case detailed

    /// One step toward Efficient.
    public var quieter: PerformanceMode {
        switch self {
        case .detailed: .balanced
        case .balanced, .efficient: .efficient
        }
    }
}

/// The conditions under which the app moves one step toward Efficient by itself.
public struct PowerConditions: Sendable, Equatable {
    public var onBattery: Bool
    public var lowPowerMode: Bool
    /// `ProcessInfo.thermalState` is serious or critical.
    public var thermalPressure: Bool

    public init(onBattery: Bool = false, lowPowerMode: Bool = false, thermalPressure: Bool = false) {
        self.onBattery = onBattery; self.lowPowerMode = lowPowerMode; self.thermalPressure = thermalPressure
    }

    public static let normal = PowerConditions()
    public var constrained: Bool { onBattery || lowPowerMode || thermalPressure }
}

/// What is on screen right now, and so what must be fresh.
public struct Demand: Sendable, Equatable {
    /// Feeds the menu bar items show; read at the menu bar's refresh.
    public var menuBar: Set<Feed>
    /// Seconds between menu bar redraws.
    public var menuBarRefresh: Double
    /// Feeds an open panel or window shows; read at full rate.
    public var visible: Set<Feed>
    /// An open view lists threads (the CPU panel and the window do).
    public var showsThreads: Bool

    public init(menuBar: Set<Feed> = [], menuBarRefresh: Double = 2, visible: Set<Feed> = [], showsThreads: Bool = false) {
        self.menuBar = menuBar; self.menuBarRefresh = menuBarRefresh; self.visible = visible; self.showsThreads = showsThreads
    }
}

/// The one place that decides what the engine reads and how often. Every sampler asks it,
/// through the plan it returns; it is a pure function, so each case is a unit test.
public enum PerformancePolicy {
    /// Intervals for feeds nobody is looking at: they only keep the history going.
    static func quiet(_ mode: PerformanceMode) -> [Feed: Double] {
        switch mode {
        case .efficient:
            [.cpu: 10, .memory: 10, .network: 10, .gpu: 10, .diskIO: 10,
             .sensors: 30, .battery: 30, .processes: 30, .diskSpace: 120]
        case .balanced:
            [.cpu: 2, .memory: 2, .network: 2, .gpu: 2, .diskIO: 2,
             .sensors: 10, .battery: 10, .processes: 10, .diskSpace: 60]
        case .detailed:
            [.cpu: 1, .memory: 1, .network: 1, .gpu: 1, .diskIO: 1,
             .sensors: 5, .battery: 5, .processes: 5, .diskSpace: 30]
        }
    }

    /// Intervals for feeds an open panel or window shows, in every mode.
    static let live: [Feed: Double] = [.cpu: 1, .memory: 1, .network: 1, .gpu: 1, .diskIO: 1,
                                       .sensors: 5, .battery: 5, .processes: 2, .diskSpace: 30]

    /// The mode in effect: one step toward Efficient on battery, in Low Power Mode or under
    /// thermal pressure.
    public static func effectiveMode(_ mode: PerformanceMode, power: PowerConditions) -> PerformanceMode {
        power.constrained ? mode.quieter : mode
    }

    public static func plan(mode: PerformanceMode, power: PowerConditions, demand: Demand) -> SamplingPlan {
        let effective = effectiveMode(mode, power: power)
        var intervals = quiet(effective)
        // The menu bar reads its own values at its refresh, never slower than the quiet rate.
        let refresh = max(demand.menuBarRefresh, 1)
        for feed in demand.menuBar {
            intervals[feed] = min(intervals[feed] ?? refresh, menuBarInterval(feed, refresh: refresh))
        }
        for feed in demand.visible {
            intervals[feed] = min(intervals[feed] ?? live[feed]!, live[feed]!)
        }
        // Wake-ups may be spread more when nothing is on screen but the menu bar.
        let tolerance = demand.visible.isEmpty ? (effective == .efficient ? 0.25 : 0.15) : 0.1
        return SamplingPlan(intervals: intervals, includeThreads: demand.showsThreads, timerTolerance: tolerance)
    }

    /// Temperatures and power in the menu bar refresh with the item, but not faster than every
    /// 5 s: the SMC sweep is the engine's single most expensive read and they move slowly.
    static func menuBarInterval(_ feed: Feed, refresh: Double) -> Double {
        switch feed {
        case .sensors, .battery: max(refresh, 5)
        case .diskSpace: max(refresh, 30)
        case .processes: max(refresh, 10)
        default: refresh
        }
    }

    /// How finely the in-memory history is kept for a feed under a plan: one point per read.
    public static func resolution(_ feed: Feed, in plan: SamplingPlan) -> Double? { plan.interval(feed) }
}
