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

public enum DiskHealthReader {
    /// The first internal NVMe drive's health, or unavailable with the reason.
    public static func read() -> Reading<DiskHealth> {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOBlockStorageDevice") as NSMutableDictionary
        matching["IOPropertyMatch"] = ["NVMe SMART Capable": true]
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return .unavailable(String(localized: "macOS did not list the internal drive", bundle: .sightglass))
        }
        defer { IOObjectRelease(iterator) }
        var lastError: Int32 = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var raw = sg_nvme_health()
            let status = sg_nvme_smart_read(service, &raw)
            if status == 0 {
                return .measured(DiskHealth(model: model(of: service), raw: raw))
            }
            lastError = status
        }
        return .unavailable(lastError == 0 ? "No drive here reports NVMe health"
                                           : "The drive's health log could not be read (error \(String(format: "0x%08x", UInt32(bitPattern: lastError))))")
    }

    /// The controller's "Model Number", from the device or one of its parents.
    static func model(of service: io_service_t) -> String? {
        let value = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Model Number" as CFString, kCFAllocatorDefault,
                                                    IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
        return (value as? String)?.trimmingCharacters(in: .whitespaces)
    }
}
