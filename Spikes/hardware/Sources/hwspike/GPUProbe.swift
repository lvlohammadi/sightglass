import Foundation
import IOKit

struct GPUStats {
    var deviceUtilization: Int
    var rendererUtilization: Int
    var tilerUtilization: Int
    var inUseSystemMemory: UInt64
    var allocSystemMemory: UInt64
}

func readGPUStats(_ accelerator: io_service_t) -> GPUStats? {
    guard let d = ioProperty(accelerator, "PerformanceStatistics") as? [String: Any] else { return nil }
    func n(_ k: String) -> UInt64 { (d[k] as? NSNumber)?.uint64Value ?? 0 }
    return GPUStats(
        deviceUtilization: Int(n("Device Utilization %")), rendererUtilization: Int(n("Renderer Utilization %")),
        tilerUtilization: Int(n("Tiler Utilization %")), inUseSystemMemory: n("In use system memory"),
        allocSystemMemory: n("Alloc system memory"))
}

func probeGPU() {
    section("5. GPU")
    let accelerators = ioServices(matchingClass: "IOAccelerator")
    guard !accelerators.isEmpty else {
        unavailable("IOAccelerator", "no matching services")
        return
    }
    defer { accelerators.forEach { IOObjectRelease($0) } }
    for acc in accelerators {
        print("  IOAccelerator service: class=\(ioClassName(acc)) name=\(ioName(acc)) model=\(ioProperty(acc, "model") ?? "nil")")
        if let d = ioProperty(acc, "PerformanceStatistics") as? [String: Any] {
            print("  PerformanceStatistics: " + d.keys.sorted().map { "\"\($0)\"=\(d[$0]!)" }.joined(separator: ", "))
        } else {
            unavailable("PerformanceStatistics", "property absent")
        }
    }
    let acc = accelerators[0]
    var line: [String] = []
    for _ in 0..<8 {
        if let s = readGPUStats(acc) {
            line.append("dev=\(s.deviceUtilization)% rend=\(s.rendererUtilization)% tiler=\(s.tilerUtilization)% inUse=\(s.inUseSystemMemory / 1_048_576)MiB alloc=\(s.allocSystemMemory / 1_048_576)MiB")
        }
        usleep(500_000)
    }
    print("  8 samples 0.5 s apart:")
    line.forEach { print("    \($0)") }
    bench("IOAccelerator PerformanceStatistics (cached service)") { _ = readGPUStats(acc) }
    bench("IOAccelerator lookup + PerformanceStatistics", iterations: 200) {
        let s = ioService(matchingClass: "IOAccelerator")
        _ = readGPUStats(s)
        IOObjectRelease(s)
    }
}
