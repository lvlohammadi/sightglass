import Foundation
import IOKit

/// GPU utilisation and memory from the accelerator's `PerformanceStatistics`.
///
/// `Device Utilization %` is not a level: the driver computes it, at each read, over the time since
/// the previous read of the counter by any process (measured 2026-11-29: two reads 1 ms apart differed
/// in 192 of 200 pairs by up to 88 points; with another process reading every 1 ms, a reader 300 ms
/// apart saw 0 in 9 of 10 reads). With no other reader it covers exactly Sightglass's own interval.
/// No cumulative busy counter exists to recompute it over a chosen window: IOReport's `GPUPH` channel
/// is power-state residency (on against off), which reads far higher than busy time. Memory in use is
/// a plain level.
public final class SystemGPUSource: GPUSource {
    private let accelerator: IOObject?
    private let name: String?

    public init() {
        let services = IOKitSupport.services(matchingClass: "IOAccelerator")
        accelerator = services.first.map(IOObject.init)
        services.dropFirst().forEach { IOObjectRelease($0) }
        name = accelerator.flatMap { IOKitSupport.property($0.handle, "model") as? String }
    }

    public func readGPU() -> GPUVitals {
        guard let accelerator else { return .unavailable(String(localized: "No GPU accelerator was found", bundle: .sightglass)) }
        guard let stats = IOKitSupport.property(accelerator.handle, "PerformanceStatistics") as? [String: Any] else {
            return .unavailable(String(localized: "The GPU did not report performance statistics", bundle: .sightglass))
        }
        let utilization: Reading<Double> = (stats["Device Utilization %"] as? NSNumber)
            .map { .measured(min(max($0.doubleValue / 100, 0), 1)) }
            ?? .unavailable(String(localized: "The GPU did not report its utilisation", bundle: .sightglass))
        let memory: Reading<UInt64> = (stats["In use system memory"] as? NSNumber)
            .map { .measured($0.uint64Value) }
            ?? .unavailable(String(localized: "The GPU did not report its memory use", bundle: .sightglass))
        return GPUVitals(utilization: utilization, memoryInUseBytes: memory, name: name)
    }
}
