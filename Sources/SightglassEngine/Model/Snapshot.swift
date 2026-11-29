import Foundation

/// Everything the engine knows at one instant. One of these is published per
/// tick; readings from slower tiers carry over until they are next taken.
public struct Snapshot: Sendable, Codable {
    public var sequence: UInt64
    public var timestamp: Date
    public var machine: MachineInfo
    public var cpu: CPUVitals
    public var memory: MemoryVitals
    public var network: NetworkVitals
    public var gpu: GPUVitals
    public var disk: DiskVitals
    public var battery: BatteryVitals
    public var thermal: ThermalVitals
    /// Nil until two process sweeps have been taken.
    public var attribution: Attribution?
    /// Counts process sweeps, so a reader can tell a new attribution from one carried over.
    public var attributionSequence: UInt64 = 0
    public var selfCost: SelfCost
    /// When each feed's figures were read: `end` is this read, `start` the read its rates
    /// compare against (wall clock, microseconds in JSON). A reader can line any figure up
    /// with its own measurements exactly; a feed not read yet is absent.
    public var windows: [Feed: FeedWindow] = [:]

    public var uptimeSeconds: Double? {
        machine.bootTime.map { timestamp.timeIntervalSince($0) }
    }
}

/// The wall-clock span a feed's latest figures cover.
public struct FeedWindow: Sendable, Codable, Equatable {
    /// The previous read: rates run from here. Nil on the first read.
    public var start: Date?
    /// This read: instant values (GPU use, temperatures, memory) are from here.
    public var end: Date
    public init(start: Date?, end: Date) { self.start = start; self.end = end }
}

/// Recent values for the live graphs, oldest first. `nil` marks a sample that
/// was unavailable; graphs leave a gap there instead of drawing zero.
public struct VitalsHistory: Sendable {
    /// One hour at the default one-second vitals interval.
    public static let capacity = 3_600

    /// When each vitals sample was taken, aligned with every series below.
    public var times: [Date] = []
    public var cpuTotal: [Double?] = []
    public var cpuUser: [Double?] = []
    public var cpuSystem: [Double?] = []
    public var cores: [[Double?]] = []
    public var memoryUsedFraction: [Double?] = []
    public var swapUsedBytes: [Double?] = []
    public var gpu: [Double?] = []
    public var networkDown: [Double?] = []
    public var networkUp: [Double?] = []
    public var diskRead: [Double?] = []
    public var diskWrite: [Double?] = []
    public var systemPowerWatts: [Double?] = []
    public var cpuTemperature: [Double?] = []
    /// Seconds between real reads of each feed at each point, aligned with `times`. The rings
    /// keep one point per second; where a feed was read every 10 s (Efficient mode with no
    /// view open) its points repeat that read, and this says so.
    public var resolution: [Feed: [Double]] = [:]

    public init() {}

    /// Where the last `points` of a feed's series are coarser than one second: the coarsest
    /// step, and when the newest coarse point was taken. Nil when every point is a real read.
    /// A graph uses it to say "10-second points before 10:42" instead of hiding it.
    public func coarse(_ feed: Feed, lastPoints points: Int) -> (step: Double, until: Date)? {
        guard let steps = resolution[feed], !steps.isEmpty, steps.count == times.count else { return nil }
        let start = max(steps.count - points, 0)
        var step = 0.0, until: Date?
        for i in start..<steps.count where steps[i] > 1.5 {
            step = max(step, steps[i]); until = times[i]
        }
        return until.map { (step, $0) }
    }
}

public enum Downsample {
    /// Reduces a series to at most `count` points by averaging equal buckets, keeping
    /// time order. A bucket with no available sample stays `nil`, so a gap stays a gap.
    public static func buckets(_ values: [Double?], count: Int) -> [Double?] {
        guard count > 0, values.count > count else { return values }
        var out: [Double?] = []
        out.reserveCapacity(count)
        let size = Double(values.count) / Double(count)
        for b in 0..<count {
            let start = Int((Double(b) * size).rounded(.down))
            let end = min(values.count, max(start + 1, Int((Double(b + 1) * size).rounded(.down))))
            var sum = 0.0, n = 0
            for v in values[start..<end] { if let v { sum += v; n += 1 } }
            out.append(n == 0 ? nil : sum / Double(n))
        }
        return out
    }
}
