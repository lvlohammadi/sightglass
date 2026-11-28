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

    public var uptimeSeconds: Double? {
        machine.bootTime.map { timestamp.timeIntervalSince($0) }
    }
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

    public init() {}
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
