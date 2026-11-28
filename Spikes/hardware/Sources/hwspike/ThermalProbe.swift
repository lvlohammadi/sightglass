import Foundation
import notify

func thermalStateName(_ s: ProcessInfo.ThermalState) -> String {
    switch s {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "unknown"
    }
}

/// Registers once for `com.apple.system.thermalpressurelevel`; `read()` is then a cheap state fetch.
final class ThermalPressureReader {
    private var token: Int32 = 0
    init?() {
        guard notify_register_check("com.apple.system.thermalpressurelevel", &token) == NOTIFY_STATUS_OK else { return nil }
    }
    deinit { notify_cancel(token) }

    /// 0 nominal, 1 moderate, 2 heavy, 3 trapping, 4 sleeping (OSThermalPressureLevel, macOS values).
    func read() -> UInt64? {
        var state: UInt64 = 0
        return notify_get_state(token, &state) == NOTIFY_STATUS_OK ? state : nil
    }
}

func probeThermal() {
    section("8. Thermal pressure")
    print("  ProcessInfo.thermalState = \(thermalStateName(ProcessInfo.processInfo.thermalState)) (raw \(ProcessInfo.processInfo.thermalState.rawValue))")
    if let r = ThermalPressureReader() {
        if let v = r.read() {
            print("  notify com.apple.system.thermalpressurelevel state = \(v)")
        } else {
            unavailable("notify_get_state", "status not OK")
        }
        bench("notify_get_state thermalpressurelevel") { _ = r.read() }
    } else {
        unavailable("notify_register_check(com.apple.system.thermalpressurelevel)", "status not OK")
    }
    for extra in ["com.apple.system.thermalpressurelevel.cold", "com.apple.thermal.cltm.level", "com.apple.system.lowpowermode"] {
        var token: Int32 = 0
        if notify_register_check(extra, &token) == NOTIFY_STATUS_OK {
            var state: UInt64 = 0
            notify_get_state(token, &state)
            print("  notify \(extra) state = \(state)")
            notify_cancel(token)
        }
    }
    print("  ProcessInfo.isLowPowerModeEnabled = \(ProcessInfo.processInfo.isLowPowerModeEnabled)")
    bench("ProcessInfo.thermalState") { _ = ProcessInfo.processInfo.thermalState }
}
