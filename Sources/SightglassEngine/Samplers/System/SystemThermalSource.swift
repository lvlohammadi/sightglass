import CSightglassPrivate
import Foundation
import IOKit
import Synchronization

/// Temperatures from the HID sensor services, fan speed from the SMC (read
/// only: nothing here can change a fan), and the system's thermal state.
///
/// Both sensor interfaces are private and their names differ per chip. A
/// reading counts as measured only on a chip family where it was checked
/// against fixtures (see docs/capabilities.md); elsewhere it is an estimate.
public final class SystemThermalSource: ThermalSource {
    private struct State: @unchecked Sendable {
        // IOKit handles; only touched while the mutex is held.
        var hidPrepared = false
        var dieSensors: [IOHIDServiceClient] = []
        var otherSensors: [(name: String, service: IOHIDServiceClient)] = []
        var hidClient: IOHIDEventSystemClient?
        var smcPrepared = false
        var smc: io_connect_t = 0
        var fanCount = 0
        var fanLimits: [(min: Double?, max: Double?)] = []
        var keyInfo: [UInt32: SMCKeyInfoData] = [:]
    }

    private let state = Mutex(State())
    private let verified: Bool

    private static let temperatureEvent: Int64 = 15
    private static let temperatureField: Int32 = 15 << 16
    /// Chip families whose sensor names and fan keys were checked on real hardware.
    static let verifiedChips = ["M3 Pro"]

    public init(chip: String) {
        verified = Self.verifiedChips.contains { chip.hasSuffix($0) }
    }

    deinit {
        state.withLock { if $0.smc != 0 { IOServiceClose($0.smc) } }
    }

    private func reading<T: Sendable>(_ value: T) -> Reading<T> {
        verified ? .measured(value) : .estimated(value)
    }

    public func readThermal() -> ThermalVitals {
        state.withLock { state in
            prepareHID(&state)
            prepareSMC(&state)

            var vitals = ThermalVitals.unavailable("No temperature sensor was found")
            vitals.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            vitals.pressure = switch ProcessInfo.processInfo.thermalState {
            case .nominal: .measured(.nominal)
            case .fair: .measured(.fair)
            case .serious: .measured(.serious)
            case .critical: .measured(.critical)
            @unknown default: .unavailable("Unknown thermal state")
            }
            vitals.gpuTemperatureCelsius = .unavailable("No GPU temperature sensor is verified for this chip")

            let die = state.dieSensors.compactMap(Self.celsius).filter { $0 > 0 && $0 < 130 }
            var sensors: [TemperatureSensor] = []
            if let hottest = die.max() {
                vitals.cpuTemperatureCelsius = reading(hottest)
                sensors.append(TemperatureSensor(name: "Chip, hottest point", celsius: hottest))
                sensors.append(TemperatureSensor(name: "Chip, average", celsius: die.reduce(0, +) / Double(die.count)))
            } else {
                vitals.cpuTemperatureCelsius = .unavailable("This chip's temperature sensors did not answer")
            }
            for other in state.otherSensors {
                if let value = Self.celsius(other.service), value > 0, value < 130 {
                    sensors.append(TemperatureSensor(name: other.name, celsius: value))
                }
            }
            vitals.sensors = sensors

            if state.smc == 0 {
                vitals.fans = .unavailable("The fan controller could not be opened")
            } else if state.fanCount == 0 {
                vitals.fans = reading([])     // a fanless Mac: known, and empty
            } else {
                var fans: [Fan] = []
                for index in 0..<state.fanCount {
                    guard let rpm = smcNumber("F\(index)Ac", &state), rpm >= 0, rpm < 20_000 else { continue }
                    let limits = index < state.fanLimits.count ? state.fanLimits[index] : (nil, nil)
                    fans.append(Fan(index: index, rpm: rpm, minimumRPM: limits.0, maximumRPM: limits.1))
                }
                vitals.fans = fans.isEmpty ? .unavailable("The fans did not report their speed") : reading(fans)
            }
            return vitals
        }
    }

    // MARK: HID temperature services

    private func prepareHID(_ state: inout State) {
        guard !state.hidPrepared else { return }
        state.hidPrepared = true
        guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault) else { return }
        // Apple vendor usage page 0xff00, usage 5: temperature sensors.
        let match: [String: Any] = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
        _ = IOHIDEventSystemClientSetMatching(client, match as CFDictionary)
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return }
        state.hidClient = client
        var seenOther = Set<String>()
        for service in services {
            let name = (IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String) ?? ""
            if name.contains("tdie") {
                state.dieSensors.append(service)
            } else if name.contains("battery"), seenOther.insert("Battery").inserted {
                state.otherSensors.append(("Battery", service))
            } else if name.hasPrefix("NAND"), seenOther.insert("SSD").inserted {
                state.otherSensors.append(("SSD", service))
            }
        }
    }

    private static func celsius(_ service: IOHIDServiceClient) -> Double? {
        guard let event = IOHIDServiceClientCopyEvent(service, temperatureEvent, 0, 0) else { return nil }
        let value = IOHIDEventGetFloatValue(event, temperatureField)
        return value.isFinite ? value : nil
    }

    // MARK: SMC (read only)

    private func prepareSMC(_ state: inout State) {
        guard !state.smcPrepared else { return }
        state.smcPrepared = true
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, sg_mach_task_self(), 0, &connection) == KERN_SUCCESS else { return }
        state.smc = connection
        state.fanCount = min(Int(smcNumber("FNum", &state) ?? 0), 8)
        state.fanLimits = (0..<state.fanCount).map { (smcNumber("F\($0)Mn", &state), smcNumber("F\($0)Mx", &state)) }
    }

    private func smcCall(_ input: inout SMCParamStruct, _ state: inout State) -> SMCParamStruct? {
        var output = SMCParamStruct()
        var size = MemoryLayout<SMCParamStruct>.stride
        // Selector 2 is the SMC's key-value call. Only the "read" and "key info" commands are ever sent.
        guard IOConnectCallStructMethod(state.smc, 2, &input, MemoryLayout<SMCParamStruct>.stride, &output, &size) == KERN_SUCCESS,
              output.result == 0 else { return nil }
        return output
    }

    private func smcNumber(_ key: String, _ state: inout State) -> Double? {
        guard state.smc != 0 else { return nil }
        let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let info: SMCKeyInfoData
        if let cached = state.keyInfo[code] {
            info = cached
        } else {
            var query = SMCParamStruct()
            query.key = code
            query.data8 = 9          // key info
            guard let answer = smcCall(&query, &state) else { return nil }
            info = answer.keyInfo
            state.keyInfo[code] = info
        }
        var input = SMCParamStruct()
        input.key = code
        input.keyInfo.dataSize = info.dataSize
        input.data8 = 5              // read key
        guard let output = smcCall(&input, &state) else { return nil }
        let bytes = withUnsafeBytes(of: output.bytes) { Array($0) }
        let type = String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: info.dataType >> $0) }, as: UTF8.self)
        switch (type, info.dataSize) {
        case ("flt ", 4):   // little endian on Apple silicon
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            return Double(Float(bitPattern: bits))
        case ("fpe2", 2):
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case ("ui8 ", 1...):
            return Double(bytes[0])
        default:
            return nil
        }
    }
}
