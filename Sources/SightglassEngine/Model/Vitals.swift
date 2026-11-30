import Foundation

// MARK: CPU

public enum CoreKind: String, Sendable, Codable, Equatable {
    case performance, efficiency
}

public struct CoreUsage: Sendable, Codable, Equatable, Identifiable {
    public var index: Int
    public var kind: CoreKind
    /// Busy share of this core, 0...1.
    public var usage: Reading<Double>
    public var id: Int { index }

    public init(index: Int, kind: CoreKind, usage: Reading<Double>) {
        self.index = index; self.kind = kind; self.usage = usage
    }

    /// "P1", "E3": numbered within its own cluster, as the design shows them.
    public func label(among cores: [CoreUsage]) -> String {
        let position = cores.filter { $0.kind == kind && $0.index < index }.count + 1
        return (kind == .performance ? "P" : "E") + String(position)
    }
}

public struct CPUVitals: Sendable, Codable, Equatable {
    /// Share of all cores, 0...1. 1.0 means every core is busy.
    public var total: Reading<Double>
    public var user: Reading<Double>
    public var system: Reading<Double>
    public var cores: [CoreUsage]
    public var performanceAverage: Reading<Double>
    public var efficiencyAverage: Reading<Double>
    /// 1, 5 and 15 minute load averages; empty when the call failed.
    public var loadAverage: [Double]
    /// Average frequency per cluster in hertz, where the chip reports it.
    public var performanceFrequencyHz: Reading<Double>
    public var efficiencyFrequencyHz: Reading<Double>

    public var idle: Reading<Double> { total.map { max(0, 1 - $0) } }

    public static func unavailable(_ reason: String) -> CPUVitals {
        CPUVitals(total: .unavailable(reason), user: .unavailable(reason), system: .unavailable(reason),
                  cores: [], performanceAverage: .unavailable(reason), efficiencyAverage: .unavailable(reason),
                  loadAverage: [], performanceFrequencyHz: .unavailable(reason), efficiencyFrequencyHz: .unavailable(reason))
    }
}

// MARK: Memory

public enum MemoryPressure: String, Sendable, Codable, Equatable {
    case normal, warning, critical
}

public struct MemoryVitals: Sendable, Codable, Equatable {
    public var totalBytes: UInt64
    /// App + wired + compressed, the figure Activity Monitor calls "Memory Used".
    public var usedBytes: Reading<UInt64>
    public var appBytes: Reading<UInt64>
    public var wiredBytes: Reading<UInt64>
    public var compressedBytes: Reading<UInt64>
    public var cachedBytes: Reading<UInt64>
    /// The kernel's free pages (`free_count`, which includes speculative pages): `vm_stat`'s
    /// "Pages free" plus "Pages speculative".
    public var freeBytes: Reading<UInt64>
    /// Physical memory in none of the figures above: total − used − cached − free. macOS reports
    /// no page queue for it, so it is an estimate, shown as its own segment so the bar adds up.
    public var otherBytes: Reading<UInt64> = .unavailable(String(localized: "Not read yet", bundle: .sightglass))
    public var usedFraction: Reading<Double>
    public var pressure: Reading<MemoryPressure>
    public var swapUsedBytes: Reading<UInt64>
    public var swapTotalBytes: Reading<UInt64>
    public var swapGrowthBytesPerSecond: Reading<Double>
    /// What the compressed pages would take uncompressed, and the ratio.
    public var compressedOriginalBytes: Reading<UInt64> = .unavailable(String(localized: "Not read yet", bundle: .sightglass))
    public var pageinsPerSecond: Reading<Double> = .unavailable(String(localized: "Not read yet", bundle: .sightglass))
    public var pageoutsPerSecond: Reading<Double> = .unavailable(String(localized: "Not read yet", bundle: .sightglass))
    public var swapinsPerSecond: Reading<Double> = .unavailable(String(localized: "Not read yet", bundle: .sightglass))
    public var swapoutsPerSecond: Reading<Double> = .unavailable(String(localized: "Not read yet", bundle: .sightglass))

    public var compressionRatio: Reading<Double> {
        compressedOriginalBytes.combined(with: compressedBytes) { original, packed in
            packed > 0 ? Double(original) / Double(packed) : 1
        }
    }

    public static func unavailable(_ reason: String, totalBytes: UInt64 = 0) -> MemoryVitals {
        var v = MemoryVitals(totalBytes: totalBytes, usedBytes: .unavailable(reason), appBytes: .unavailable(reason),
                     wiredBytes: .unavailable(reason), compressedBytes: .unavailable(reason),
                     cachedBytes: .unavailable(reason), freeBytes: .unavailable(reason),
                     usedFraction: .unavailable(reason), pressure: .unavailable(reason),
                     swapUsedBytes: .unavailable(reason), swapTotalBytes: .unavailable(reason),
                     swapGrowthBytesPerSecond: .unavailable(reason))
        v.otherBytes = .unavailable(reason)
        return v
    }
}

// MARK: Network

public struct InterfaceRate: Sendable, Codable, Equatable, Identifiable {
    public var name: String            // "en0"
    public var displayName: String     // "Wi-Fi"
    public var isPrimary: Bool
    public var downBytesPerSecond: Reading<Double>
    public var upBytesPerSecond: Reading<Double>
    public var totalReceivedBytes: UInt64
    public var totalSentBytes: UInt64
    public var id: String { name }
}

public struct NetworkVitals: Sendable, Codable, Equatable {
    public var interfaces: [InterfaceRate]
    /// Sum over physical interfaces only. Tunnel and loopback interfaces are left out: tunnel
    /// bytes also cross a physical interface, so adding them would count them twice.
    public var downBytesPerSecond: Reading<Double>
    public var upBytesPerSecond: Reading<Double>
    public var primaryName: String?
    public var primaryDisplayName: String?
    /// The default router and DNS servers, when the system reports them.
    public var router: String? = nil
    public var dnsServers: [String] = []
    /// A VPN or other tunnel carries traffic, decided from the routing table and the system's
    /// network configuration (never from traffic). False also when it could not be decided;
    /// `tunnel` says which.
    public var tunnelActive: Bool = false
    /// The tunnel decision with its state: estimated when decided, unavailable when not read.
    public var tunnel: Reading<TunnelStatus> = .unavailable(String(localized: "Not read", bundle: .sightglass))

    public static func unavailable(_ reason: String) -> NetworkVitals {
        NetworkVitals(interfaces: [], downBytesPerSecond: .unavailable(reason),
                      upBytesPerSecond: .unavailable(reason), primaryName: nil, primaryDisplayName: nil)
    }
}

// MARK: GPU

public struct GPUVitals: Sendable, Codable, Equatable {
    /// Device utilisation, 0...1.
    public var utilization: Reading<Double>
    public var memoryInUseBytes: Reading<UInt64>
    public var name: String?
    /// The GPU's power over the window, from its own energy counter (IOReport `GPU Energy`),
    /// read only while a view asks for it (`Sampler.setGPUPowerActive`).
    public var powerWatts: Reading<Double>

    public init(utilization: Reading<Double>, memoryInUseBytes: Reading<UInt64>, name: String?,
                powerWatts: Reading<Double> = .unavailable(GPUVitals.powerNotRead)) {
        self.utilization = utilization; self.memoryInUseBytes = memoryInUseBytes; self.name = name; self.powerWatts = powerWatts
    }

    public static let powerNotRead = "Read only while a view shows it"

    public static func unavailable(_ reason: String) -> GPUVitals {
        GPUVitals(utilization: .unavailable(reason), memoryInUseBytes: .unavailable(reason), name: nil, powerWatts: .unavailable(reason))
    }

    private enum CodingKeys: String, CodingKey { case utilization, memoryInUseBytes, name, powerWatts }

    /// Recorded snapshots from before GPU power was read decode with it unavailable.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        utilization = try c.decode(Reading<Double>.self, forKey: .utilization)
        memoryInUseBytes = try c.decode(Reading<UInt64>.self, forKey: .memoryInUseBytes)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        powerWatts = try c.decodeIfPresent(Reading<Double>.self, forKey: .powerWatts) ?? .unavailable(Self.powerNotRead)
    }
}

// MARK: Disk

public struct VolumeSpace: Sendable, Codable, Equatable, Identifiable {
    public var name: String
    public var mountPoint: String
    public var totalBytes: UInt64
    /// Free space the way Finder reports it: includes space the system can purge.
    public var availableBytes: UInt64
    /// Part of `availableBytes` that is purgeable, not free right now.
    public var purgeableBytes: Reading<UInt64>
    public var isBoot: Bool
    /// Free right now, without the purgeable part: what `df` reports. Nil when purgeable is unknown.
    public var freeBytes: UInt64? = nil
    public var id: String { mountPoint }

    /// Free right now, computed when the source did not store it.
    public var freeNowBytes: UInt64? {
        freeBytes ?? purgeableBytes.value.map { availableBytes > $0 ? availableBytes - $0 : 0 }
    }

    /// The free figure every screen shows: free now as `df` counts it, the purgeable estimate
    /// said separately; Finder's figure (with purgeable) only when purgeable is unknown.
    public var shownFreeBytes: UInt64 { freeNowBytes ?? availableBytes }
}

extension Format {
    /// Free space said one way everywhere (CLI, Disk panel, insights): what is free now, and the
    /// estimate the system can purge on top, so the figure matches `df` and Finder alike.
    /// "free 28.0 GB · ≈ 6.9 GB more can be purged".
    public static func volumeFree(_ v: VolumeSpace) -> String {
        guard let free = v.freeNowBytes, let purgeable = v.purgeableBytes.value, purgeable > 0 else {
            return "free \(diskBytes(v.availableBytes).text)"
        }
        return "free \(diskBytes(free).text) · ≈ \(diskBytes(purgeable).text) more can be purged"
    }
}

public struct DiskVitals: Sendable, Codable, Equatable {
    public var volumes: [VolumeSpace]
    public var readBytesPerSecond: Reading<Double>
    public var writeBytesPerSecond: Reading<Double>

    public var bootVolume: VolumeSpace? { volumes.first(where: \.isBoot) ?? volumes.first }

    public static func unavailable(_ reason: String) -> DiskVitals {
        DiskVitals(volumes: [], readBytesPerSecond: .unavailable(reason), writeBytesPerSecond: .unavailable(reason))
    }
}

// MARK: Battery and power

public struct BatteryVitals: Sendable, Codable, Equatable {
    public var isPresent: Bool
    public var chargeFraction: Reading<Double>
    public var isCharging: Reading<Bool>
    public var isOnACPower: Reading<Bool>
    /// Time until empty while on battery.
    public var timeRemainingSeconds: Reading<Double>
    /// Time until full while charging.
    public var timeToFullSeconds: Reading<Double>
    public var cycleCount: Reading<Int>
    public var healthFraction: Reading<Double>
    public var adapterWatts: Reading<Double>
    public var adapterName: String?
    /// Total power the whole machine draws right now.
    public var systemPowerWatts: Reading<Double>

    public static func unavailable(_ reason: String) -> BatteryVitals {
        BatteryVitals(isPresent: false, chargeFraction: .unavailable(reason), isCharging: .unavailable(reason),
                      isOnACPower: .unavailable(reason), timeRemainingSeconds: .unavailable(reason),
                      timeToFullSeconds: .unavailable(reason), cycleCount: .unavailable(reason), healthFraction: .unavailable(reason),
                      adapterWatts: .unavailable(reason), adapterName: nil, systemPowerWatts: .unavailable(reason))
    }
}

// MARK: Thermal

public enum ThermalPressure: String, Sendable, Codable, Equatable {
    case nominal, fair, serious, critical
}

public struct TemperatureSensor: Sendable, Codable, Equatable, Identifiable {
    public var name: String
    public var celsius: Double
    public init(name: String, celsius: Double) { self.name = name; self.celsius = celsius }
    public var id: String { name }
}

public struct Fan: Sendable, Codable, Equatable, Identifiable {
    public var index: Int
    public var rpm: Double
    public var minimumRPM: Double?
    public var maximumRPM: Double?
    public var id: Int { index }
    public init(index: Int, rpm: Double, minimumRPM: Double?, maximumRPM: Double?) {
        self.index = index; self.rpm = rpm; self.minimumRPM = minimumRPM; self.maximumRPM = maximumRPM
    }
}

public struct ThermalVitals: Sendable, Codable, Equatable {
    /// Mean of every plausible CPU core sensor (performance and efficiency); the hottest
    /// sensor is listed separately in `sensors`.
    public var cpuTemperatureCelsius: Reading<Double>
    public var gpuTemperatureCelsius: Reading<Double>
    public var sensors: [TemperatureSensor]
    public var fans: Reading<[Fan]>
    public var pressure: Reading<ThermalPressure>
    public var lowPowerMode: Bool = false

    public static func unavailable(_ reason: String) -> ThermalVitals {
        ThermalVitals(cpuTemperatureCelsius: .unavailable(reason), gpuTemperatureCelsius: .unavailable(reason),
                      sensors: [], fans: .unavailable(reason), pressure: .unavailable(reason))
    }
}

// MARK: Machine

public struct MachineInfo: Sendable, Codable, Equatable {
    public var modelIdentifier: String      // "Mac15,6"
    public var modelName: String            // "MacBook Pro"
    public var chip: String                 // "Apple M3 Pro"
    public var osVersion: String            // "27.2.1"
    public var memoryBytes: UInt64
    public var performanceCores: Int
    public var efficiencyCores: Int
    public var bootTime: Date?

    public var coreCount: Int { performanceCores + efficiencyCores }

    /// "M3 Pro": the chip name without the vendor, for tight places.
    public var shortChip: String {
        chip.hasPrefix("Apple ") ? String(chip.dropFirst(6)) : chip
    }
}

/// What the monitor itself costs, measured the same way as any other process.
public struct SelfCost: Sendable, Codable, Equatable {
    /// Share of ONE core, 0...n.
    public var cpu: Reading<Double>
    public var footprintBytes: Reading<UInt64>
    public var energyWatts: Reading<Double>

    public static let unknown = SelfCost(cpu: .unavailable(String(localized: "Waiting for a second sample", bundle: .sightglass)),
                                         footprintBytes: .unavailable(String(localized: "Not read yet", bundle: .sightglass)),
                                         energyWatts: .unavailable(String(localized: "Waiting for a second sample", bundle: .sightglass)))
}
