import Foundation
import IOKit
import IOKit.ps
import Synchronization

/// Battery health as System Settings shows it ("Maximum Capacity").
///
/// macOS does not publish the formula behind that figure, and no public API returns it; System
/// Information reads it from the same private source. The gauge's own capacities give other
/// numbers (on the M3 Pro here: raw maximum ÷ design 90.2%, nominal ÷ design 92.6%, System
/// Settings 93%). So the figure is read from `system_profiler`, at most once an hour, and the
/// nominal ÷ design ratio is the estimate when that fails.
public enum BatteryHealth {
    /// "93%" from `system_profiler SPPowerDataType -json`, as a fraction.
    public static func parse(systemProfilerJSON data: Data) -> Double? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPPowerDataType"] as? [[String: Any]] else { return nil }
        for item in items {
            guard let health = item["sppower_battery_health_info"] as? [String: Any],
                  let text = health["sppower_battery_health_maximum_capacity"] as? String else { continue }
            let digits = text.trimmingCharacters(in: CharacterSet(charactersIn: "% "))
            if let percent = Double(digits), percent > 0, percent <= 100 { return percent / 100 }
        }
        return nil
    }

    /// The estimate from the gauge: nominal full-charge capacity over design capacity.
    public static func estimate(nominal: Double?, design: Double?) -> Reading<Double> {
        guard let nominal, let design, design > 0, nominal > 0 else { return .unavailable(String(localized: "The battery did not report its capacity", bundle: .sightglass)) }
        return .estimated(min(nominal / design, 1))
    }

    static func readSystemFigure() -> Double? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType", "-json", "-detailLevel", "mini"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? parse(systemProfilerJSON: data) : nil
    }
}

/// Charge and time remaining from the power-source API; cycle count, health,
/// adapter and whole-system power from the smart battery's registry entry.
public final class SystemBatterySource: BatterySource, @unchecked Sendable {
    private let battery: IOObject?
    /// System Settings' health figure and when it was read; it changes over weeks, not seconds.
    /// A nil value is a read that failed: it is remembered too, so `system_profiler` is not
    /// started again at every battery read.
    private let systemHealth = Mutex<(value: Double?, readAt: MonotonicTime)?>(nil)
    static let healthRefreshSeconds = 3_600.0
    /// A failed read is tried again after this long.
    static let healthRetrySeconds = 600.0

    public init() {
        let services = IOKitSupport.services(matchingClass: "AppleSmartBattery")
        battery = services.first.map(IOObject.init)
        services.dropFirst().forEach { IOObjectRelease($0) }
    }

    public func readBattery() -> BatteryVitals {
        var vitals = BatteryVitals.unavailable(String(localized: "This Mac has no battery", bundle: .sightglass))

        // Public API: charge, charging state, time estimates.
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                      info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                vitals.isPresent = true
                if let current = info[kIOPSCurrentCapacityKey] as? Double, let max = info[kIOPSMaxCapacityKey] as? Double, max > 0 {
                    vitals.chargeFraction = .measured(min(current / max, 1))
                } else {
                    vitals.chargeFraction = .unavailable(String(localized: "The battery did not report its charge", bundle: .sightglass))
                }
                let onAC = (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                vitals.isOnACPower = .measured(onAC)
                vitals.isCharging = (info[kIOPSIsChargingKey] as? Bool).map { .measured($0) }
                    ?? .unavailable(String(localized: "The battery did not report whether it is charging", bundle: .sightglass))
                // Minutes; -1 while macOS is still working the estimate out.
                if onAC {
                    vitals.timeRemainingSeconds = .unavailable(String(localized: "On AC power", bundle: .sightglass))
                    if let minutes = info[kIOPSTimeToFullChargeKey] as? Double, minutes > 0, vitals.isCharging.value == true {
                        vitals.timeToFullSeconds = .estimated(minutes * 60)
                    } else {
                        vitals.timeToFullSeconds = .unavailable(vitals.isCharging.value == true ? "macOS is still estimating" : "Not charging")
                    }
                } else {
                    vitals.timeToFullSeconds = .unavailable(String(localized: "On battery", bundle: .sightglass))
                    if let minutes = info[kIOPSTimeToEmptyKey] as? Double, minutes > 0 {
                        vitals.timeRemainingSeconds = .estimated(minutes * 60)
                    } else {
                        vitals.timeRemainingSeconds = .unavailable(String(localized: "macOS is still estimating", bundle: .sightglass))
                    }
                }
            }
        }

        guard let battery else {
            if vitals.isPresent {
                let reason = "The battery gauge was not found"
                vitals.cycleCount = .unavailable(reason); vitals.healthFraction = .unavailable(reason)
                vitals.adapterWatts = .unavailable(reason); vitals.systemPowerWatts = .unavailable(reason)
            } else {
                vitals.systemPowerWatts = Self.systemPower(telemetry: nil)
            }
            return vitals
        }

        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

        vitals.cycleCount = number(IOKitSupport.property(battery.handle, "CycleCount"))
            .map { .measured(Int($0)) } ?? .unavailable(String(localized: "The battery did not report its cycle count", bundle: .sightglass))

        vitals.healthFraction = health {
            let data = IOKitSupport.property(battery.handle, "BatteryData") as? [String: Any]
            return BatteryHealth.estimate(nominal: number(data?["NominalChargeCapacity"]), design: number(data?["DesignCapacity"]))
        }

        if let adapter = IOKitSupport.property(battery.handle, "AdapterDetails") as? [String: Any],
           let watts = number(adapter["Watts"]), watts > 0 {
            vitals.adapterWatts = .measured(watts)
            vitals.adapterName = (adapter["Name"] as? String)?.trimmingCharacters(in: .whitespaces)
        } else {
            vitals.adapterWatts = .unavailable(String(localized: "No power adapter is connected", bundle: .sightglass))
        }

        vitals.systemPowerWatts = Self.systemPower(telemetry: IOKitSupport.property(battery.handle, "PowerTelemetryData") as? [String: Any])
        return vitals
    }

    /// System Settings' figure, read at most once an hour; the gauge's estimate otherwise.
    private func health(fallback: () -> Reading<Double>) -> Reading<Double> {
        let now = SystemClock().now()
        if let cached = systemHealth.withLock({ $0 }) {
            let age = now.seconds(since: cached.readAt)
            if let value = cached.value, age < Self.healthRefreshSeconds { return .measured(value) }
            if cached.value == nil, age < Self.healthRetrySeconds { return fallback() }
        }
        let read = BatteryHealth.readSystemFigure()
        systemHealth.withLock { $0 = (read, now) }
        if let figure = read { return .measured(figure) }
        return fallback()
    }

    /// Whole-machine power. The SMC's `PSTR` key updates every second; the battery
    /// gauge's `SystemLoad` only every 60 seconds, so it is the fallback and marked
    /// as an estimate of the current draw.
    static func systemPower(telemetry: [String: Any]?) -> Reading<Double> {
        if let watts = SMCReader.shared.number("PSTR"), watts > 0, watts < 1_000 {
            return .measured(watts)
        }
        if let load = (telemetry?["SystemLoad"] as? NSNumber)?.doubleValue, load > 0 {
            return .estimated(load / 1000)
        }
        return .unavailable(String(localized: "This Mac did not report its total power draw", bundle: .sightglass))
    }
}
