/// How often each group of readings is taken. Rates never depend on these
/// numbers: they always divide by the time that actually passed.
public struct SamplingPlan: Sendable, Equatable {
    /// CPU, memory, network, GPU, disk activity. 0.5 to 5 seconds.
    public var vitalsInterval: Double = 1
    /// Per-process sweep while a view is showing it.
    public var processIntervalActive: Double = 2
    /// Per-process sweep when only the recorder needs it.
    public var processIntervalIdle: Double = 5
    /// Temperatures, fans, power, battery charge, the monitor's own cost, while a view shows them.
    public var sensorInterval: Double = 5
    /// The same when only the menu bar needs them. Reading every SMC sensor costs about
    /// 4 ms of CPU, and temperatures move slowly.
    public var sensorIntervalIdle: Double = 10
    /// Disk space and other things that barely move.
    public var slowInterval: Double = 30

    public init() {}
    public static let `default` = SamplingPlan()

    public struct TierSet: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let vitals = TierSet(rawValue: 1)
        public static let processes = TierSet(rawValue: 2)
        public static let sensors = TierSet(rawValue: 4)
        public static let slow = TierSet(rawValue: 8)
        public static let all: TierSet = [.vitals, .processes, .sensors, .slow]
    }

    public struct TierTimes: Sendable, Equatable {
        public var vitals, processes, sensors, slow: MonotonicTime?
        public init(vitals: MonotonicTime? = nil, processes: MonotonicTime? = nil,
                    sensors: MonotonicTime? = nil, slow: MonotonicTime? = nil) {
            self.vitals = vitals; self.processes = processes; self.sensors = sensors; self.slow = slow
        }
    }

    public func processInterval(viewActive: Bool) -> Double {
        viewActive ? processIntervalActive : processIntervalIdle
    }

    public func sensorInterval(viewActive: Bool) -> Double {
        viewActive ? sensorInterval : sensorIntervalIdle
    }

    /// A timer may fire a little early; that still counts as due.
    private var slack: Double { vitalsInterval * 0.1 }

    public func due(now: MonotonicTime, last: TierTimes, processViewActive: Bool) -> TierSet {
        func isDue(_ last: MonotonicTime?, _ interval: Double) -> Bool {
            guard let last else { return true }
            return now.seconds(since: last) >= interval - slack
        }
        var set: TierSet = []
        if isDue(last.vitals, vitalsInterval) { set.insert(.vitals) }
        if isDue(last.processes, processInterval(viewActive: processViewActive)) { set.insert(.processes) }
        if isDue(last.sensors, sensorInterval(viewActive: processViewActive)) { set.insert(.sensors) }
        if isDue(last.slow, slowInterval) { set.insert(.slow) }
        return set
    }

    /// When the next tier comes due. Nil when a tier has never run (sample now).
    public func nextDeadline(last: TierTimes, processViewActive: Bool) -> MonotonicTime? {
        guard let v = last.vitals, let p = last.processes, let s = last.sensors, let w = last.slow else { return nil }
        return [v.advanced(bySeconds: vitalsInterval),
                p.advanced(bySeconds: processInterval(viewActive: processViewActive)),
                s.advanced(bySeconds: sensorInterval(viewActive: processViewActive)),
                w.advanced(bySeconds: slowInterval)].min()
    }
}
