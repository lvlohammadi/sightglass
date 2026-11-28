import Foundation
import IOKit
import IOKit.ps

/// Charge and time remaining from the power-source API; cycle count, health,
/// adapter and whole-system power from the smart battery's registry entry.
public final class SystemBatterySource: BatterySource {
    private let battery: IOObject?

    public init() {
        let services = IOKitSupport.services(matchingClass: "AppleSmartBattery")
        battery = services.first.map(IOObject.init)
        services.dropFirst().forEach { IOObjectRelease($0) }
    }

    public func readBattery() -> BatteryVitals {
        var vitals = BatteryVitals.unavailable("This Mac has no battery")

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
                    vitals.chargeFraction = .unavailable("The battery did not report its charge")
                }
                let onAC = (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                vitals.isOnACPower = .measured(onAC)
                vitals.isCharging = (info[kIOPSIsChargingKey] as? Bool).map { .measured($0) }
                    ?? .unavailable("The battery did not report whether it is charging")
                // Minutes; -1 while macOS is still working the estimate out.
                if onAC {
                    vitals.timeRemainingSeconds = .unavailable("On AC power")
                    if let minutes = info[kIOPSTimeToFullChargeKey] as? Double, minutes > 0, vitals.isCharging.value == true {
                        vitals.timeToFullSeconds = .estimated(minutes * 60)
                    } else {
                        vitals.timeToFullSeconds = .unavailable(vitals.isCharging.value == true ? "macOS is still estimating" : "Not charging")
                    }
                } else {
                    vitals.timeToFullSeconds = .unavailable("On battery")
                    if let minutes = info[kIOPSTimeToEmptyKey] as? Double, minutes > 0 {
                        vitals.timeRemainingSeconds = .estimated(minutes * 60)
                    } else {
                        vitals.timeRemainingSeconds = .unavailable("macOS is still estimating")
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
            .map { .measured(Int($0)) } ?? .unavailable("The battery did not report its cycle count")

        if let data = IOKitSupport.property(battery.handle, "BatteryData") as? [String: Any],
           let raw = number(data["AppleRawMaxCapacity"]), let design = number(data["DesignCapacity"]), design > 0 {
            vitals.healthFraction = .measured(min(raw / design, 1))
        } else {
            vitals.healthFraction = .unavailable("The battery did not report its capacity")
        }

        if let adapter = IOKitSupport.property(battery.handle, "AdapterDetails") as? [String: Any],
           let watts = number(adapter["Watts"]), watts > 0 {
            vitals.adapterWatts = .measured(watts)
            vitals.adapterName = (adapter["Name"] as? String)?.trimmingCharacters(in: .whitespaces)
        } else {
            vitals.adapterWatts = .unavailable("No power adapter is connected")
        }

        vitals.systemPowerWatts = Self.systemPower(telemetry: IOKitSupport.property(battery.handle, "PowerTelemetryData") as? [String: Any])
        return vitals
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
        return .unavailable("This Mac did not report its total power draw")
    }
}
