import Foundation
import IOKit
import IOKit.ps

/// Public power source API. Returns one dictionary per power source (one internal battery on a laptop).
func readPowerSources() -> [[String: Any]] {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
    return list.compactMap { IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any] }
}

let smartBatteryKeys = [
    "CycleCount", "DesignCycleCount9C", "AppleRawMaxCapacity", "AppleRawCurrentCapacity", "DesignCapacity",
    "NominalChargeCapacity", "MaxCapacity", "CurrentCapacity", "Voltage", "AppleRawBatteryVoltage", "Amperage",
    "InstantAmperage", "Temperature", "VirtualTemperature", "IsCharging", "FullyCharged", "ExternalConnected",
    "TimeRemaining", "AvgTimeToEmpty", "AvgTimeToFull", "UpdateTime", "DeviceName",
]

func probeBattery() {
    section("4. Battery and power")

    let sources = readPowerSources()
    if sources.isEmpty {
        unavailable("IOPSCopyPowerSourcesInfo", "no power sources returned")
    }
    for s in sources {
        print("  IOPS power source: " + s.keys.sorted().filter { !$0.contains("Serial") }.map { "\($0)=\(s[$0]!)" }.joined(separator: "; "))
    }
    let est = IOPSGetTimeRemainingEstimate()
    print("  IOPSGetTimeRemainingEstimate=\(est) (−1 unknown, −2 unlimited/on AC, else seconds)")
    if let type = IOPSGetProvidingPowerSourceType(nil)?.takeUnretainedValue() {
        print("  IOPSGetProvidingPowerSourceType=\(type)")
    }
    if let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
        print("  IOPSCopyExternalPowerAdapterDetails: " + adapter.keys.sorted().filter { !$0.contains("Serial") && $0 != "UsbHvcMenu" }.map { "\($0)=\(adapter[$0]!)" }.joined(separator: "; "))
    } else {
        print("  IOPSCopyExternalPowerAdapterDetails: nil (no adapter)")
    }

    let battery = ioService(matchingClass: "AppleSmartBattery")
    guard battery != 0 else {
        unavailable("AppleSmartBattery", "IOServiceGetMatchingService returned 0")
        return
    }
    defer { IOObjectRelease(battery) }

    for key in smartBatteryKeys {
        if let v = ioProperty(battery, key) {
            if let n = v as? NSNumber, !(v is Bool) {
                print("  AppleSmartBattery[\(key)] = \(n.int64Value)")
            } else {
                print("  AppleSmartBattery[\(key)] = \(v)")
            }
        } else {
            print("  AppleSmartBattery[\(key)] = <absent>")
        }
    }
    if let all = ioProperties(battery) {
        print("  AppleSmartBattery top-level keys (\(all.count)): " + all.keys.sorted().joined(separator: ", "))
        let tempKeys = all.keys.filter { $0.localizedCaseInsensitiveContains("temp") }
        print("  top-level keys containing 'temp': \(tempKeys)")
    }
    if let bd = ioProperty(battery, "BatteryData") as? [String: Any] {
        print("  BatteryData: " + bd.keys.sorted().map { "\($0)=\(bd[$0]!)" }.joined(separator: "; "))
        let tempKeys = bd.keys.filter { $0.localizedCaseInsensitiveContains("temp") }
        print("  BatteryData keys containing 'temp': \(tempKeys)")
        if let raw = (bd["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue, let design = (bd["DesignCapacity"] as? NSNumber)?.doubleValue, design > 0 {
            print(String(format: "  health = AppleRawMaxCapacity / DesignCapacity = %.0f / %.0f mAh = %.1f%%", raw, design, 100 * raw / design))
        }
    }
    if let ad = ioProperty(battery, "AdapterDetails") as? [String: Any] {
        print("  AdapterDetails: Watts=\(ad["Watts"] ?? "nil") Name=\(ad["Name"] ?? "nil") AdapterVoltage=\(ad["AdapterVoltage"] ?? "nil") mV Current=\(ad["Current"] ?? "nil") mA Description=\(ad["Description"] ?? "nil") IsWireless=\(ad["IsWireless"] ?? "nil")")
    } else {
        print("  AdapterDetails: <absent>")
    }
    if let cd = ioProperty(battery, "ChargerData") as? [String: Any] {
        print("  ChargerData: " + cd.keys.sorted().map { "\($0)=\(cd[$0]!)" }.joined(separator: "; "))
    }
    if let pt = ioProperty(battery, "PowerTelemetryData") as? [String: Any] {
        func mw(_ k: String) -> Int64 { signed(pt[k]) ?? 0 }
        print("  PowerTelemetryData keys: " + pt.keys.sorted().joined(separator: ", "))
        print("  PowerTelemetryData: SystemPowerIn=\(mw("SystemPowerIn")) mW SystemLoad=\(mw("SystemLoad")) mW BatteryPower=\(mw("BatteryPower")) mW SystemVoltageIn=\(mw("SystemVoltageIn")) mV SystemCurrentIn=\(mw("SystemCurrentIn")) mA AdapterEfficiencyLoss=\(mw("AdapterEfficiencyLoss")) mW WallEnergyEstimate=\(mw("WallEnergyEstimate")) SystemEnergyConsumed=\(mw("SystemEnergyConsumed"))")
        print(String(format: "  → total system power = SystemLoad / 1000 = %.2f W (V×I check: %.2f W)",
                     Double(mw("SystemLoad")) / 1000, Double(mw("SystemVoltageIn")) * Double(mw("SystemCurrentIn")) / 1e6))
    } else {
        unavailable("PowerTelemetryData", "key absent on AppleSmartBattery")
    }
    let v = signed(ioProperty(battery, "Voltage")) ?? 0, a = signed(ioProperty(battery, "Amperage")) ?? 0
    print(String(format: "  battery V×I = %lld mV × %lld mA = %.2f W (negative = discharging)", v, a, Double(v) * Double(a) / 1e6))

    // Does telemetry move between samples?
    var series: [String] = []
    for _ in 0..<3 {
        if let pt = ioProperty(battery, "PowerTelemetryData") as? [String: Any] {
            series.append("\(signed(pt["SystemLoad"]) ?? -1)/\(signed(pt["SystemPowerIn"]) ?? -1)/\(signed(pt["BatteryPower"]) ?? -1)")
        }
        usleep(1_000_000)
    }
    print("  SystemLoad/SystemPowerIn/BatteryPower (mW) once a second: " + series.joined(separator: "  ") + "  (refreshes only when UpdateTime moves; see `hwspike power`)")

    bench("IOPSCopyPowerSourcesInfo + list + description") { _ = readPowerSources() }
    bench("AppleSmartBattery one key (PowerTelemetryData)") { _ = ioProperty(battery, "PowerTelemetryData") }
    bench("AppleSmartBattery one key (Voltage)") { _ = ioProperty(battery, "Voltage") }
    bench("AppleSmartBattery 8 single-key reads") {
        for k in ["CycleCount", "Voltage", "Amperage", "InstantAmperage", "BatteryData", "AdapterDetails", "PowerTelemetryData", "IsCharging"] {
            _ = ioProperty(battery, k)
        }
    }
    bench("AppleSmartBattery whole property table", iterations: 200) { _ = ioProperties(battery) }
    bench("IOServiceGetMatchingService(AppleSmartBattery) lookup", iterations: 200) {
        let s = ioService(matchingClass: "AppleSmartBattery")
        IOObjectRelease(s)
    }
}
