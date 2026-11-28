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
    public var selfCost: SelfCost

    public var uptimeSeconds: Double? {
        machine.bootTime.map { timestamp.timeIntervalSince($0) }
    }
}

/// Recent values for the live graphs, oldest first. `nil` marks a sample that
/// was unavailable; graphs leave a gap there instead of drawing zero.
public struct VitalsHistory: Sendable {
    public static let capacity = 300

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
