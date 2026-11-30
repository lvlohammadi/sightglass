import Foundation

/// A source could not produce a value. The message is shown to the user as
/// the reason behind a dash, so it is written for a person.
public struct SourceError: Error, Sendable, Equatable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

// Raw, cumulative counters as the system reports them. Calculators turn two
// of these into rates; sources never compute rates themselves.

public struct CoreTicks: Sendable, Equatable, Codable {
    public var user, system, idle, nice: UInt64
    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
}

public struct MemoryCounters: Sendable, Equatable, Codable {
    public var pageSize: UInt64
    public var totalBytes: UInt64
    public var freePages, activePages, inactivePages, wiredPages, compressorPages: UInt64
    public var purgeablePages, externalPages, internalPages, speculativePages: UInt64
    /// Nil when `vm.swapusage` could not be read.
    public var swapUsedBytes, swapTotalBytes: UInt64?
    /// kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical.
    public var pressureLevel: Int?
    /// Pages the compressor holds, counted before compression.
    public var uncompressedPagesInCompressor: UInt64 = 0
    /// Cumulative page-ins and page-outs (to disk), and swap-ins and swap-outs.
    public var pageins: UInt64 = 0, pageouts: UInt64 = 0, swapins: UInt64 = 0, swapouts: UInt64 = 0

    public init(pageSize: UInt64, totalBytes: UInt64, freePages: UInt64, activePages: UInt64,
                inactivePages: UInt64, wiredPages: UInt64, compressorPages: UInt64, purgeablePages: UInt64,
                externalPages: UInt64, internalPages: UInt64, speculativePages: UInt64,
                swapUsedBytes: UInt64?, swapTotalBytes: UInt64?, pressureLevel: Int?) {
        self.pageSize = pageSize; self.totalBytes = totalBytes; self.freePages = freePages
        self.activePages = activePages; self.inactivePages = inactivePages; self.wiredPages = wiredPages
        self.compressorPages = compressorPages; self.purgeablePages = purgeablePages
        self.externalPages = externalPages; self.internalPages = internalPages
        self.speculativePages = speculativePages; self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes; self.pressureLevel = pressureLevel
    }
}

public enum InterfaceKind: String, Sendable, Codable, Equatable {
    /// Ethernet, Wi-Fi, a tethered phone: traffic that leaves the machine.
    case physical
    /// VPN and other tunnels. Their bytes also cross a physical interface.
    case tunnel
    case loopback
    /// Bridges, AirDrop and other internal links.
    case other
}

public struct InterfaceCounters: Sendable, Equatable, Codable {
    public var name: String
    public var displayName: String
    public var kind: InterfaceKind
    public var isPrimary: Bool
    public var receivedBytes, sentBytes: UInt64

    public init(name: String, displayName: String, kind: InterfaceKind, isPrimary: Bool,
                receivedBytes: UInt64, sentBytes: UInt64) {
        self.name = name; self.displayName = displayName; self.kind = kind; self.isPrimary = isPrimary
        self.receivedBytes = receivedBytes; self.sentBytes = sentBytes
    }
}

public struct DiskIOCounters: Sendable, Equatable {
    public var bytesRead, bytesWritten: UInt64
    public init(bytesRead: UInt64, bytesWritten: UInt64) { self.bytesRead = bytesRead; self.bytesWritten = bytesWritten }
}

/// Cumulative counters per physical disk, keyed by a stable identity (the registry entry).
/// Rates are computed per disk and summed only over disks present in both samples, so a
/// disk that appears or disappears never adds its whole history to one interval.
public typealias DiskIOSnapshot = [UInt64: DiskIOCounters]

public enum DiskIOCalculator {
    /// Read and write rates over the disks present in both samples.
    public static func rates(previous: DiskIOSnapshot?, current: DiskIOSnapshot, elapsedSeconds: Double)
        -> (read: Reading<Double>, write: Reading<Double>) {
        guard let previous else {
            let waiting: Reading<Double> = .unavailable(String(localized: "Waiting for a second sample", bundle: .sightglass))
            return (waiting, waiting)
        }
        var read = 0.0, write = 0.0, measured = 0, reset = 0
        for (disk, now) in current {
            guard let before = previous[disk] else { continue }       // attached since: no baseline
            guard let r = CounterRate.perSecond(previous: before.bytesRead, current: now.bytesRead, elapsedSeconds: elapsedSeconds),
                  let w = CounterRate.perSecond(previous: before.bytesWritten, current: now.bytesWritten, elapsedSeconds: elapsedSeconds)
            else { reset += 1; continue }
            read += r; write += w; measured += 1
        }
        if measured == 0 {
            let reason: Reading<Double> = .unavailable(current.isEmpty ? "No disk reported read and write statistics" : "No disk has two samples yet")
            return (reason, reason)
        }
        // A disk that came or went, or reset, is left out; the sum is then partial.
        let partial = reset > 0 || current.keys.contains { previous[$0] == nil } || previous.keys.contains { current[$0] == nil }
        return partial ? (.estimated(read), .estimated(write)) : (.measured(read), .measured(write))
    }
}

// One protocol per source, so a test can replace any of them and a new chip
// or macOS release can swap one implementation without touching the rest.

public protocol CPUSource: Sendable {
    /// Cluster of each logical core, in the same order as `readCoreTicks()`.
    var coreKinds: [CoreKind] { get }
    func readCoreTicks() throws -> [CoreTicks]
    func loadAverage() -> [Double]
}

public protocol MemorySource: Sendable {
    func readMemory() throws -> MemoryCounters
}

public protocol NetworkSource: Sendable {
    func readInterfaces() throws -> [InterfaceCounters]
}

/// A network source that also knows the default route's router and the DNS servers.
public protocol NetworkRouteSource: NetworkSource {
    func routeDetails() -> (router: String?, dns: [String])
}

public protocol GPUSource: Sendable {
    func readGPU() -> GPUVitals
}

public protocol DiskSpaceSource: Sendable {
    func readVolumes() -> [VolumeSpace]
}

public protocol DiskIOSource: Sendable {
    func readDiskIO() throws -> DiskIOSnapshot
}

public protocol BatterySource: Sendable {
    func readBattery() -> BatteryVitals
}

public protocol ThermalSource: Sendable {
    func readThermal() -> ThermalVitals
}

/// Whether a VPN or other tunnel carries traffic.
public struct TunnelStatus: Sendable, Codable, Equatable {
    public var active: Bool
    /// The tunnel interface carrying the traffic, such as "utun7".
    public var interface: String?
    /// Every tested internet destination goes through the tunnel.
    public var fullTunnel: Bool

    public init(active: Bool, interface: String?, fullTunnel: Bool) {
        self.active = active; self.interface = interface; self.fullTunnel = fullTunnel
    }
}

/// Decides whether a tunnel is up. The implementation lives in the network module (routes,
/// interface flags and configured VPN services); the engine only carries the answer.
public protocol TunnelSource: Sendable {
    func readTunnel() -> Reading<TunnelStatus>
}
