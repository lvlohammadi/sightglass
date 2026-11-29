/// One kind of reading the engine can take, each with its own interval.
public enum Feed: String, Sendable, Codable, CodingKeyRepresentable, CaseIterable, Hashable {
    /// CPU ticks and load average.
    case cpu
    /// Page counts, swap, pressure.
    case memory
    /// Interface counters, router, DNS, tunnel.
    case network
    /// GPU utilisation and memory.
    case gpu
    /// Disk read and write counters.
    case diskIO
    /// SMC temperatures and fans, and the monitor's own cost.
    case sensors
    /// Charge, adapter and whole-system power.
    case battery
    /// The per-process sweep and attribution.
    case processes
    /// Volume capacities.
    case diskSpace

    /// The readings that feed the once-a-second vitals.
    public static let vitals: Set<Feed> = [.cpu, .memory, .network, .gpu, .diskIO]
}

/// How often each feed is read, in seconds; a feed with no interval is not read at all.
/// Rates never depend on these numbers: they always divide by the time that actually passed.
///
/// Plans come from `PerformancePolicy`; the command-line tool and tests build their own.
public struct SamplingPlan: Sendable, Equatable {
    public var intervals: [Feed: Double]
    /// Thread counts cost a call per process: read only while a view shows them.
    public var includeThreads: Bool
    /// Spread allowed on each wake-up, as a fraction of the delay (timer coalescing).
    public var timerTolerance: Double

    public init(intervals: [Feed: Double], includeThreads: Bool = false, timerTolerance: Double = 0.1) {
        self.intervals = intervals
        self.includeThreads = includeThreads
        self.timerTolerance = timerTolerance
    }

    /// Every feed: vitals each second, processes every 5 s, sensors every 5 s, disk space every
    /// 30 s, and thread counts (one-shot sampling and renders show them).
    public static let `default` = SamplingPlan(intervals: [
        .cpu: 1, .memory: 1, .network: 1, .gpu: 1, .diskIO: 1,
        .sensors: 5, .battery: 5, .processes: 5, .diskSpace: 30,
    ], includeThreads: true)

    public func interval(_ feed: Feed) -> Double? { intervals[feed] }

    /// Sets every vitals feed at once (the command-line tool's --interval).
    public var vitalsInterval: Double {
        get { Feed.vitals.compactMap { intervals[$0] }.min() ?? 1 }
        set { for feed in Feed.vitals { intervals[feed] = newValue } }
    }

    /// The fastest interval in the plan: nothing needs the engine more often.
    public var fastest: Double? { intervals.values.min() }

    /// The feeds due at `now`, given when each was last read.
    ///
    /// The fastest feeds are due on time (timers fire late, never early; 20 ms covers clock
    /// rounding). A slower feed that would come due before the next wake-up anyway is read
    /// now, so slow feeds ride on the fast feed's wake-ups instead of adding their own.
    public func due(now: MonotonicTime, lastRead: [Feed: MonotonicTime]) -> Set<Feed> {
        let fastest = self.fastest ?? 1
        var set = Set<Feed>()
        for (feed, interval) in intervals {
            guard let last = lastRead[feed] else { set.insert(feed); continue }
            let early = interval > fastest * 1.5 ? min(interval * max(timerTolerance, 0.1), fastest * 0.6) : 0.02
            if now.seconds(since: last) >= interval - early { set.insert(feed) }
        }
        return set
    }

    /// When the next feed comes due. Nil when a feed has never been read (sample now) or the
    /// plan reads nothing.
    public func nextDeadline(lastRead: [Feed: MonotonicTime]) -> MonotonicTime? {
        var next: MonotonicTime?
        for (feed, interval) in intervals {
            guard let last = lastRead[feed] else { return nil }
            let deadline = last.advanced(bySeconds: interval)
            if next.map({ deadline < $0 }) ?? true { next = deadline }
        }
        return next
    }

    /// The old tier names, kept for one-shot sampling (the command-line tool and tests).
    public struct TierSet: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let vitals = TierSet(rawValue: 1)
        public static let processes = TierSet(rawValue: 2)
        public static let sensors = TierSet(rawValue: 4)
        public static let slow = TierSet(rawValue: 8)
        public static let all: TierSet = [.vitals, .processes, .sensors, .slow]

        public var feeds: Set<Feed> {
            var set = Set<Feed>()
            if contains(.vitals) { set.formUnion(Feed.vitals) }
            if contains(.processes) { set.insert(.processes) }
            if contains(.sensors) { set.formUnion([.sensors, .battery]) }
            if contains(.slow) { set.insert(.diskSpace) }
            return set
        }
    }
}
