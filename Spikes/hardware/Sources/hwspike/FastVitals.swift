import Foundation
import IOKit

/// Items 1, 2, 3 and 5 in one call, with every handle cached. This is the shape of the 1 Hz sampler.
final class FastVitalsSampler {
    private let gpu: io_service_t
    private var netBuffer: [UInt8] = []

    struct Sample {
        var cores: [CoreTicks]
        var vm: vm_statistics64_data_t?
        var interfaces: [InterfaceCounters]
        var gpu: GPUStats?
    }

    /// Interface indices worth sampling every second (hardware ports that are up; chosen once, refreshed on network change).
    let interfaceIndices: [Int]

    init() {
        gpu = ioService(matchingClass: "IOAccelerator")
        let hardware = Set(readHardwarePorts().map(\.bsdName))
        var buf: [UInt8] = []
        interfaceIndices = readInterfaces64(buffer: &buf).filter { hardware.contains($0.name) && $0.isUp && $0.isRunning }.map(\.index)
    }

    /// Same as `sample` but network counters come from IFMIB_IFDATA for the chosen interfaces only.
    func sampleMIB() -> Sample {
        Sample(
            cores: readPerCoreTicks() ?? [],
            vm: readVMStatistics(),
            interfaces: interfaceIndices.compactMap { readInterfaceMIB(index: $0) },
            gpu: gpu != 0 ? readGPUStats(gpu) : nil)
    }

    deinit { if gpu != 0 { IOObjectRelease(gpu) } }

    func sample(resolveNames: Bool = false) -> Sample {
        Sample(
            cores: readPerCoreTicks() ?? [],
            vm: readVMStatistics(),
            interfaces: readInterfaces64(buffer: &netBuffer, resolveNames: resolveNames),
            gpu: gpu != 0 ? readGPUStats(gpu) : nil)
    }
}

func probeFastVitals() {
    section("11. Combined fast vitals (items 1 + 2 + 3 + 5)")
    let sampler = FastVitalsSampler()
    let s = sampler.sample(resolveNames: true)
    print("  sample: \(s.cores.count) cores, vm=\(s.vm != nil), \(s.interfaces.count) interfaces, gpu=\(s.gpu.map { "\($0.deviceUtilization)%" } ?? "nil")")
    print("  network via IFMIB_IFDATA for \(sampler.interfaceIndices.count) hardware interfaces (indices \(sampler.interfaceIndices))")
    let tight = bench("fast vitals [IFMIB net], tight loop", iterations: 1000) { _ = sampler.sampleMIB() }
    let spaced = bench("fast vitals [IFMIB net], 100 ms apart", iterations: 200, gapMs: 100) { _ = sampler.sampleMIB() }
    let spaced1s = bench("fast vitals [IFMIB net], 1 s apart (true 1 Hz)", iterations: 30, gapMs: 1000) { _ = sampler.sampleMIB() }
    let tightL = bench("fast vitals [IFLIST2 net], tight loop", iterations: 1000) { _ = sampler.sample() }
    let spacedL = bench("fast vitals [IFLIST2 net], 100 ms apart", iterations: 200, gapMs: 100) { _ = sampler.sample() }
    print("  parts, tight loop:")
    bench("  per-core ticks") { _ = readPerCoreTicks() }
    bench("  vm statistics") { _ = readVMStatistics() }
    var buf: [UInt8] = []
    bench("  net IFLIST2") { _ = readInterfaces64(buffer: &buf, resolveNames: false) }
    let acc = ioService(matchingClass: "IOAccelerator")
    bench("  gpu PerformanceStatistics") { _ = readGPUStats(acc) }
    IOObjectRelease(acc)
    bench("  net IFMIB_IFDATA (\(sampler.interfaceIndices.count) interfaces)") { for i in sampler.interfaceIndices { _ = readInterfaceMIB(index: i) } }
    for (label, r) in [("IFMIB tight", tight), ("IFMIB 100 ms apart", spaced), ("IFMIB 1 s apart", spaced1s), ("IFLIST2 tight", tightL), ("IFLIST2 100 ms apart", spacedL)] {
        // At 1 Hz the share of one core is cost_seconds / 1 s.
        print(String(format: "  at 1 Hz (%@): wall %.1f us = %.4f%% of one core; process CPU %.1f us = %.4f%% of one core (budget 0.5%% = 5000 us)",
                     label, r.meanUs, r.meanUs / 1e6 * 100, r.cpuUs, r.cpuUs / 1e6 * 100))
    }
}
