import CSightglassPrivate
import Foundation
import IOKit

/// The internal SSD's own health log (NVMe SMART), read through the SDK's NVMe SMART plug-in
/// (`NVMeSMARTLibExternal.h`) without elevated rights. Each figure is the drive's own report.
public struct DiskHealth: Sendable, Equatable, Codable {
    /// The model name the drive gives ("APPLE SSD AP0512Z").
    public var model: String?
    /// Share of the drive's rated endurance used, as the drive estimates it (may exceed 100%).
    public var wearFraction: Double
    /// Spare capacity left, and the level below which the drive warns.
    public var spareFraction: Double
    public var spareThresholdFraction: Double
    public var temperatureCelsius: Double?
    public var powerOnHours: UInt64
    public var powerCycles: UInt64
    public var unsafeShutdowns: UInt64
    public var mediaErrors: UInt64
    /// Bytes written and read over the drive's life (data units of 512,000 bytes).
    public var bytesWritten: UInt64
    public var bytesRead: UInt64
    /// The critical-warning bits the drive raised (spare low, temperature, reliability, read-only, backup).
    public var criticalWarnings: [String]

    public var isHealthy: Bool { criticalWarnings.isEmpty && spareFraction > spareThresholdFraction }

    /// From figures already known (demo data and tests).
    public init(model: String?, wearFraction: Double, spareFraction: Double, spareThresholdFraction: Double, temperatureCelsius: Double?,
                powerOnHours: UInt64, powerCycles: UInt64, unsafeShutdowns: UInt64, mediaErrors: UInt64,
                bytesWritten: UInt64, bytesRead: UInt64, criticalWarnings: [String] = []) {
        self.model = model; self.wearFraction = wearFraction; self.spareFraction = spareFraction
        self.spareThresholdFraction = spareThresholdFraction; self.temperatureCelsius = temperatureCelsius
        self.powerOnHours = powerOnHours; self.powerCycles = powerCycles; self.unsafeShutdowns = unsafeShutdowns
        self.mediaErrors = mediaErrors; self.bytesWritten = bytesWritten; self.bytesRead = bytesRead
        self.criticalWarnings = criticalWarnings
    }

    /// From the raw log. A temperature of 0 K means the drive did not report one.
    public init(model: String?, raw: sg_nvme_health) {
        self.model = model
        wearFraction = Double(raw.percentage_used) / 100
        spareFraction = Double(raw.available_spare) / 100
        spareThresholdFraction = Double(raw.available_spare_threshold) / 100
        temperatureCelsius = raw.temperature_kelvin > 0 ? Double(raw.temperature_kelvin) - 273.15 : nil
        powerOnHours = raw.power_on_hours
        powerCycles = raw.power_cycles
        unsafeShutdowns = raw.unsafe_shutdowns
        mediaErrors = raw.media_errors
        bytesWritten = raw.data_units_written.multipliedReportingOverflow(by: 512_000).partialValue
        bytesRead = raw.data_units_read.multipliedReportingOverflow(by: 512_000).partialValue
        criticalWarnings = Self.warnings(raw.critical_warning)
    }

    static func warnings(_ bits: UInt8) -> [String] {
        var out: [String] = []
        if bits & 0x01 != 0 { out.append("Spare capacity is below the drive's threshold") }
        if bits & 0x02 != 0 { out.append("Temperature is outside the drive's limits") }
        if bits & 0x04 != 0 { out.append("Reliability is degraded by media errors") }
        if bits & 0x08 != 0 { out.append("The drive is read-only") }
        if bits & 0x10 != 0 { out.append("The volatile memory backup failed") }
        return out
    }
}

/// One drive's health, or why it cannot be read: every internal drive, and every external one
/// with a medium attached.
public struct DriveHealth: Sendable, Equatable, Codable, Identifiable {
    public var id: String
    /// The drive's product name ("APPLE SSD AP0512Z"), or its interconnect when it gives none.
    public var name: String
    public var isInternal: Bool
    /// How it is connected, as macOS names it ("Apple Fabric", "USB", "Thunderbolt").
    public var interconnect: String?
    public var health: Reading<DiskHealth>

    public init(id: String, name: String, isInternal: Bool, interconnect: String?, health: Reading<DiskHealth>) {
        self.id = id; self.name = name; self.isInternal = isInternal; self.interconnect = interconnect; self.health = health
    }
}

public enum DiskHealthReader {
    /// What the registry says about one block storage device, and the result of reading its log.
    public struct Device: Sendable {
        public var id: String
        public var productName: String?
        /// "Internal" or "External".
        public var location: String?
        public var interconnect: String?
        public var smartCapable: Bool
        public var hasMedia: Bool
        /// The health log: nil when not read (not capable), otherwise the status and figures.
        public var log: (status: Int32, health: DiskHealth?)?

        public init(id: String, productName: String?, location: String?, interconnect: String?, smartCapable: Bool, hasMedia: Bool,
                    log: (status: Int32, health: DiskHealth?)?) {
            self.id = id; self.productName = productName; self.location = location; self.interconnect = interconnect
            self.smartCapable = smartCapable; self.hasMedia = hasMedia; self.log = log
        }
    }

    /// Every internal drive and every external drive with a medium, internal first. Disk images
    /// and empty card readers are left out.
    public static func readAll() -> [DriveHealth] { drives(from: devices()) }

    /// The first internal drive's health, or unavailable with the reason.
    public static func read() -> Reading<DiskHealth> {
        let all = readAll()
        return all.first(where: \.isInternal)?.health ?? all.first?.health
            ?? .unavailable(String(localized: "macOS did not list the internal drive", bundle: .sightglass))
    }

    /// Which devices are shown and what each shows. Pure, so every case is tested.
    public static func drives(from devices: [Device]) -> [DriveHealth] {
        devices.compactMap { d -> DriveHealth? in
            if d.interconnect == "Virtual Interface" { return nil }
            let isInternal = d.location == "Internal"
            guard d.smartCapable || d.hasMedia else { return nil }
            let name = d.productName.flatMap { $0.isEmpty ? nil : $0 } ?? d.interconnect ?? (isInternal ? "Internal drive" : "External drive")
            let health: Reading<DiskHealth>
            if let log = d.log, log.status == 0, let h = log.health {
                health = .measured(h)
            } else if let log = d.log {
                health = .unavailable("The drive's health log could not be read (error \(String(format: "0x%08x", UInt32(bitPattern: log.status))))")
            } else if isInternal {
                health = .unavailable("This drive does not offer an NVMe health log")
            } else {
                let link = d.interconnect.map { " over \($0)" } ?? ""
                health = .unavailable("Connected\(link): macOS does not pass this drive's health log through to apps")
            }
            return DriveHealth(id: d.id, name: name, isInternal: isInternal, interconnect: d.interconnect, health: health)
        }
        .enumerated().sorted { ($0.element.isInternal ? 0 : 1, $0.offset) < ($1.element.isInternal ? 0 : 1, $1.offset) }.map(\.element)
    }

    /// Every block storage device macOS lists, with the health log read where the drive offers one.
    static func devices() -> [Device] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [Device] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            let protocolInfo = property("Protocol Characteristics") as? [String: Any]
            let deviceInfo = property("Device Characteristics") as? [String: Any]
            let capable = property("NVMe SMART Capable") as? Bool ?? false
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            var log: (Int32, DiskHealth?)?
            if capable {
                var raw = sg_nvme_health()
                let status = sg_nvme_smart_read(service, &raw)
                log = (status, status == 0 ? DiskHealth(model: model(of: service), raw: raw) : nil)
            }
            let name = (deviceInfo?["Product Name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? model(of: service)
            out.append(Device(id: String(entryID), productName: name, location: protocolInfo?["Physical Interconnect Location"] as? String,
                              interconnect: protocolInfo?["Physical Interconnect"] as? String, smartCapable: capable,
                              hasMedia: hasMedia(service), log: log))
        }
        return out
    }

    /// True when an IOMedia sits below the device: a disk is inserted or attached.
    static func hasMedia(_ service: io_service_t) -> Bool {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(service, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while case let child = IOIteratorNext(iterator), child != 0 {
            defer { IOObjectRelease(child) }
            if IOObjectConformsTo(child, "IOMedia") != 0 { return true }
        }
        return false
    }

    /// The controller's "Model Number", from the device or one of its parents.
    static func model(of service: io_service_t) -> String? {
        let value = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Model Number" as CFString, kCFAllocatorDefault,
                                                    IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
        return (value as? String)?.trimmingCharacters(in: .whitespaces)
    }
}
