import Foundation
@testable import SightglassEngine

/// Snapshots built by hand for view-model tests. Nothing here reads the machine.
enum Fixtures {
    static let machine = MachineInfo(modelIdentifier: "Mac15,6", modelName: "MacBook Pro", chip: "Apple M3 Pro", osVersion: "27.2.1",
                                     memoryBytes: 18 << 30, performanceCores: 5, efficiencyCores: 6, bootTime: Date(timeIntervalSince1970: 1_700_000_000))

    /// A snapshot where every reading is unavailable, as on the first tick.
    static func empty() -> Snapshot {
        Snapshot(sequence: 1, timestamp: Date(timeIntervalSince1970: 1_800_000_000), machine: machine,
                 cpu: .unavailable("Waiting for a second sample"),
                 memory: .unavailable("Waiting for a second sample", totalBytes: machine.memoryBytes),
                 network: .unavailable("Waiting for a second sample"), gpu: .unavailable("Waiting"),
                 disk: .unavailable("Waiting"), battery: .unavailable("Waiting"), thermal: .unavailable("Waiting"),
                 attribution: nil, selfCost: .unknown)
    }

    /// A snapshot at the extremes every display must survive.
    static func extreme(estimated: Bool = false) -> Snapshot {
        var s = empty()
        s.cpu.total = .measured(1)
        s.gpu.utilization = .measured(1)
        s.memory.usedFraction = .measured(1)
        s.memory.usedBytes = .measured(machine.memoryBytes)
        s.memory.pressure = .measured(.critical)
        let rate: Reading<Double> = estimated ? .estimated(999.4e6) : .measured(999.4e6)
        s.network.downBytesPerSecond = rate
        s.network.upBytesPerSecond = rate
        s.thermal.cpuTemperatureCelsius = estimated ? .estimated(99.6) : .measured(99.6)
        s.thermal.pressure = .measured(.critical)
        s.battery.systemPowerWatts = estimated ? .estimated(998.7) : .measured(998.7)
        s.disk.volumes = [VolumeSpace(name: "Macintosh HD", mountPoint: "/", totalBytes: 9_900_000_000_000,
                                      availableBytes: 999 * 1_073_741_824, purgeableBytes: .measured(0), isBoot: true)]
        s.cpu.cores = cores(load: 1)
        s.battery.isPresent = true
        s.battery.chargeFraction = estimated ? .estimated(1) : .measured(1)
        s.battery.isCharging = .measured(true)
        return s
    }

    /// Five performance cores then six efficiency cores, as on the M3 Pro.
    static func cores(load: Double) -> [CoreUsage] {
        (0..<11).map { i in CoreUsage(index: i, kind: i < 6 ? .efficiency : .performance, usage: .measured(load)) }
    }

    static func typical() -> Snapshot {
        var s = empty()
        s.cpu.total = .measured(0.234)
        s.cpu.user = .measured(0.15)
        s.cpu.system = .measured(0.084)
        s.memory.usedFraction = .measured(0.71)
        s.memory.usedBytes = .measured(12_800_000_000)
        s.memory.pressure = .measured(.normal)
        s.network.downBytesPerSecond = .measured(4_204_019)
        s.network.upBytesPerSecond = .measured(300_000)
        s.thermal.cpuTemperatureCelsius = .measured(61.6)
        s.thermal.pressure = .measured(.nominal)
        s.battery.systemPowerWatts = .measured(14.2)
        s.gpu.utilization = .measured(0.08)
        s.cpu.cores = cores(load: 0.3)
        s.memory.appBytes = .measured(6 << 30)
        s.memory.wiredBytes = .measured(2 << 30)
        s.memory.compressedBytes = .measured(3 << 30)
        s.memory.cachedBytes = .measured(4 << 30)
        s.memory.freeBytes = .measured(3 << 30)
        s.battery.isPresent = true
        s.battery.chargeFraction = .measured(0.64)
        s.battery.isCharging = .measured(false)
        s.disk.volumes = [VolumeSpace(name: "Macintosh HD", mountPoint: "/", totalBytes: 494_000_000_000,
                                      availableBytes: 68_000_000_000, purgeableBytes: .measured(8_000_000_000), isBoot: true)]
        return s
    }
}
