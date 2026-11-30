import CSightglassPrivate
import Foundation
import IOKit
import Synchronization

/// Temperatures and fan speed from the SMC (read only), the SSD temperature
/// from the HID sensor service, and the system's thermal state.
///
/// Sensor keys are private and differ per chip. On a chip family where they
/// were checked under load (see docs/capabilities.md) the readings are
/// measured; on any other chip they are shown as estimates.
public final class SystemThermalSource: ThermalSource {
    private struct Groups: Sendable {
        var performance: [String] = []
        var efficiency: [String] = []
        var gpu: [String] = []
        var battery: [String] = []
        /// Nil when the controller did not answer for `FNum`: unknown is not "no fans".
        var fanCount: Int?
        var fanLimits: [(min: Double?, max: Double?)] = []
    }

    private struct HID: @unchecked Sendable {
        // IOHIDServiceClient references; only touched while the mutex is held.
        var prepared = false
        var client: IOHIDEventSystemClient?
        var ssd: IOHIDServiceClient?
    }

    private let smc = SMCReader.shared
    private let groups: Mutex<Groups?> = Mutex(nil)
    private let hid = Mutex(HID())
    private let verified: Bool

    /// Chip families whose sensor keys were checked on real hardware.
    static let verifiedChips = ChipVerification.verifiedChips

    public init(chip: String) {
        verified = Self.verifiedChips.contains { chip.hasSuffix($0) }
    }

    private func reading<T: Sendable>(_ value: T) -> Reading<T> {
        verified ? .measured(value) : .estimated(value)
    }

    public func readThermal() -> ThermalVitals {
        var vitals = ThermalVitals.unavailable(String(localized: "The temperature sensors could not be read", bundle: .sightglass))
        vitals.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        vitals.pressure = switch ProcessInfo.processInfo.thermalState {
        case .nominal: .measured(.nominal)
        case .fair: .measured(.fair)
        case .serious: .measured(.serious)
        case .critical: .measured(.critical)
        @unknown default: .unavailable(String(localized: "Unknown thermal state", bundle: .sightglass))
        }

        guard let g = prepareGroups() else {
            vitals.fans = .unavailable(String(localized: "The fan controller could not be opened", bundle: .sightglass))
            return vitals
        }
        let fanKeys = (0..<(g.fanCount ?? 0)).map { "F\($0)Ac" }
        let values = smc.numbers(g.performance + g.efficiency + g.gpu + g.battery + fanKeys)
        func plausible(_ keys: [String]) -> [Double] {
            keys.compactMap { values[$0] }.filter { $0 > 10 && $0 < 120 }
        }

        let p = plausible(g.performance), e = plausible(g.efficiency), gpu = plausible(g.gpu), battery = plausible(g.battery)
        var sensors: [TemperatureSensor] = []
        // The CPU figure is the average over every core sensor, as other monitors report it;
        // the hottest single sensor is listed beside it so a hot spot is not hidden.
        let cores = p + e
        if !cores.isEmpty {
            vitals.cpuTemperatureCelsius = reading(cores.reduce(0, +) / Double(cores.count))
        } else {
            vitals.cpuTemperatureCelsius = .unavailable(String(localized: "This chip's CPU temperature sensors are not known yet", bundle: .sightglass))
        }
        if !p.isEmpty { sensors.append(TemperatureSensor(name: "Performance cores", celsius: p.reduce(0, +) / Double(p.count))) }
        if !e.isEmpty { sensors.append(TemperatureSensor(name: "Efficiency cores", celsius: e.reduce(0, +) / Double(e.count))) }
        if let hottest = cores.max() { sensors.append(TemperatureSensor(name: "Hottest core sensor", celsius: hottest)) }
        if !gpu.isEmpty {
            let average = gpu.reduce(0, +) / Double(gpu.count)
            vitals.gpuTemperatureCelsius = reading(average)
            sensors.append(TemperatureSensor(name: "GPU", celsius: average))
        } else {
            vitals.gpuTemperatureCelsius = .unavailable(String(localized: "This chip's GPU temperature sensors are not known yet", bundle: .sightglass))
        }
        if let ssd = ssdTemperature() { sensors.append(TemperatureSensor(name: "SSD", celsius: ssd)) }
        if let hottest = battery.max() { sensors.append(TemperatureSensor(name: "Battery", celsius: hottest)) }
        vitals.sensors = sensors

        if g.fanCount == nil {
            vitals.fans = .unavailable(String(localized: "The fan controller did not report how many fans this Mac has", bundle: .sightglass))
        } else if g.fanCount == 0 {
            vitals.fans = reading([])     // a fanless Mac: known, and empty
        } else {
            let fans: [Fan] = (0..<(g.fanCount ?? 0)).compactMap { index in
                guard let rpm = values["F\(index)Ac"], rpm >= 0, rpm < 20_000 else { return nil }
                let limits = index < g.fanLimits.count ? g.fanLimits[index] : (nil, nil)
                return Fan(index: index, rpm: rpm, minimumRPM: limits.0, maximumRPM: limits.1)
            }
            vitals.fans = fans.isEmpty ? .unavailable(String(localized: "The fans did not report their speed", bundle: .sightglass)) : reading(fans)
        }
        return vitals
    }

    /// Lists the temperature keys once: Tp* performance cores, Te* efficiency cores,
    /// Tg* GPU, TB*T battery. Enumeration takes about 18 ms, off the main thread.
    private func prepareGroups() -> Groups? {
        if let ready = groups.withLock({ $0 }) { return ready }
        guard smc.isAvailable else { return nil }
        var g = Groups()
        for key in smc.allKeys() {
            if key.hasPrefix("Tp") { g.performance.append(key) }
            else if key.hasPrefix("Te") { g.efficiency.append(key) }
            else if key.hasPrefix("Tg") { g.gpu.append(key) }
            else if key.hasPrefix("TB"), key.hasSuffix("T") { g.battery.append(key) }
        }
        // Every sensor is read: a subset of eight per group averaged 3 to 5 °C cooler than
        // all of them on an M3 Pro (checked 2026-11-28), so the cost (about 3 ms of CPU every
        // 5 s) buys a correct number.
        g.fanCount = smc.number("FNum").map { min(Int($0), 8) }
        g.fanLimits = (0..<(g.fanCount ?? 0)).map { (smc.number("F\($0)Mn"), smc.number("F\($0)Mx")) }
        groups.withLock { $0 = g }
        return g
    }

    /// The SSD's own sensor ("NAND CH0 temp"), one HID read of about 1.4 ms.
    private func ssdTemperature() -> Double? {
        hid.withLock { hid in
            if !hid.prepared {
                hid.prepared = true
                guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault) else { return nil }
                let match: [String: Any] = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
                _ = IOHIDEventSystemClientSetMatching(client, match as CFDictionary)
                let services = (IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient]) ?? []
                hid.client = client
                hid.ssd = services.first {
                    ((IOHIDServiceClientCopyProperty($0, "Product" as CFString) as? String) ?? "").hasPrefix("NAND")
                }
            }
            guard let ssd = hid.ssd, let event = IOHIDServiceClientCopyEvent(ssd, 15, 0, 0) else { return nil }
            let value = IOHIDEventGetFloatValue(event, 15 << 16)
            return value > 0 && value < 120 ? value : nil
        }
    }
}
