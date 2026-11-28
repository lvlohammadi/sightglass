import CPrivate
import Foundation
import IOKit

/// The host port. `mach_host_self()` returns a new send right on every call, so fetch it once.
let hostPort: mach_port_t = mach_host_self()

struct CoreTicks {
    var user: UInt32, system: UInt32, idle: UInt32, nice: UInt32
    var busy: UInt32 { user &+ system &+ nice }
    var total: UInt32 { busy &+ idle }
}

/// Per-core tick counters. Index = logical CPU number. Units: 1/100 s (CLK_TCK). UInt32, wraps.
func readPerCoreTicks() -> [CoreTicks]? {
    var cpuCount: natural_t = 0
    var info: processor_info_array_t?
    var infoCount: mach_msg_type_number_t = 0
    let kr = host_processor_info(hostPort, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
    guard kr == KERN_SUCCESS, let info else { return nil }
    defer {
        // The kernel vm_allocates the array into our task: it must be freed on every call.
        vm_deallocate(sg_mach_task_self(), vm_address_t(UInt(bitPattern: info)),
                      vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
    }
    var out: [CoreTicks] = []
    out.reserveCapacity(Int(cpuCount))
    for i in 0..<Int(cpuCount) {
        let base = i * Int(CPU_STATE_MAX)
        out.append(CoreTicks(
            user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
            system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
            idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
            nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])))
    }
    return out
}

/// Whole-machine tick counters (sum of all cores).
func readTotalTicks() -> CoreTicks? {
    var load = host_cpu_load_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &load) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics(hostPort, HOST_CPU_LOAD_INFO, $0, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return nil }
    let t = load.cpu_ticks
    return CoreTicks(user: t.0, system: t.1, idle: t.2, nice: t.3)
}

struct CPUTopologyEntry {
    let name: String
    let logicalCPU: Int
    let clusterType: String // "E" or "P"
    let logicalCluster: Int
}

/// IODeviceTree:/cpus children → cluster-type per logical cpu.
func readCPUTopology() -> [CPUTopologyEntry] {
    let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
    guard cpus != 0 else { return [] }
    defer { IOObjectRelease(cpus) }
    var out: [CPUTopologyEntry] = []
    for child in ioChildren(cpus, plane: "IODeviceTree") {
        defer { IOObjectRelease(child) }
        let name = ioName(child)
        var type = "?"
        if let d = ioProperty(child, "cluster-type") as? Data {
            type = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self)
        }
        let cpu = (ioProperty(child, "logical-cpu-id") as? NSNumber)?.intValue ?? -1
        let cluster = (ioProperty(child, "logical-cluster-id") as? NSNumber)?.intValue ?? -1
        out.append(CPUTopologyEntry(name: name, logicalCPU: cpu, clusterType: type, logicalCluster: cluster))
    }
    return out.sorted { $0.logicalCPU < $1.logicalCPU }
}

private func spin(seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    var x: UInt64 = 1
    while Date() < end { for _ in 0..<20_000 { x = x &* 6364136223846793005 &+ 1442695040888963407 } }
    if x == 0 { print("") }
}

/// Runs `threads` busy threads at a QoS for `seconds` and returns the per-core busy share (0...1).
private func busyShare(qos: QualityOfService, threads: Int, seconds: Double) -> [Double] {
    guard let before = readPerCoreTicks() else { return [] }
    let group = DispatchGroup()
    for _ in 0..<threads {
        group.enter()
        let t = Thread {
            spin(seconds: seconds)
            group.leave()
        }
        t.qualityOfService = qos
        t.start()
    }
    group.wait()
    guard let after = readPerCoreTicks() else { return [] }
    return zip(before, after).map { b, a in
        let total = a.total &- b.total
        return total == 0 ? 0 : Double(a.busy &- b.busy) / Double(total)
    }
}

func probeCPU() {
    section("1. CPU")
    print("  sysctl hw.ncpu=\(sysctlInt("hw.ncpu") ?? -1) hw.physicalcpu=\(sysctlInt("hw.physicalcpu") ?? -1) hw.logicalcpu=\(sysctlInt("hw.logicalcpu") ?? -1) hw.activecpu=\(sysctlInt("hw.activecpu") ?? -1) hw.nperflevels=\(sysctlInt("hw.nperflevels") ?? -1)")
    for level in 0..<Int(sysctlInt("hw.nperflevels") ?? 0) {
        let p = "hw.perflevel\(level)"
        print("  \(p): name=\(sysctlString(p + ".name") ?? "?") logicalcpu=\(sysctlInt(p + ".logicalcpu") ?? -1) physicalcpu=\(sysctlInt(p + ".physicalcpu") ?? -1) l2cachesize=\(sysctlInt(p + ".l2cachesize") ?? -1) cpusperl2=\(sysctlInt(p + ".cpusperl2") ?? -1)")
    }

    let topo = readCPUTopology()
    if topo.isEmpty {
        unavailable("IODeviceTree:/cpus", "no children")
    } else {
        print("  IODeviceTree:/cpus → " + topo.map { "\($0.name)[cpu \($0.logicalCPU)]=\($0.clusterType)(cluster \($0.logicalCluster))" }.joined(separator: " "))
        let e = topo.filter { $0.clusterType == "E" }.map(\.logicalCPU)
        let p = topo.filter { $0.clusterType == "P" }.map(\.logicalCPU)
        print("  efficiency indices: \(e)  performance indices: \(p)")
    }

    guard let a = readPerCoreTicks() else {
        unavailable("host_processor_info", "call failed")
        return
    }
    print("  host_processor_info(PROCESSOR_CPU_LOAD_INFO): \(a.count) cores, CPU_STATE_MAX=\(CPU_STATE_MAX), CLK_TCK=\(sysconf(_SC_CLK_TCK))")
    usleep(1_000_000)
    if let b = readPerCoreTicks() {
        for (i, (x, y)) in zip(a, b).enumerated() {
            let du = y.user &- x.user, ds = y.system &- x.system, di = y.idle &- x.idle, dn = y.nice &- x.nice
            let total = du + ds + di + dn
            print(String(format: "    cpu%-2d raw user=%u sys=%u idle=%u nice=%u | 1 s delta: user=%u sys=%u idle=%u nice=%u total=%u → %.1f%% busy",
                         i, y.user, y.system, y.idle, y.nice, du, ds, di, dn, total,
                         total == 0 ? 0 : 100 * Double(du + ds + dn) / Double(total)))
        }
    }

    if let t0 = readTotalTicks() {
        usleep(500_000)
        if let t1 = readTotalTicks() {
            let busy = t1.busy &- t0.busy, total = t1.total &- t0.total
            print(String(format: "  host_statistics(HOST_CPU_LOAD_INFO): user=%u sys=%u idle=%u nice=%u; 0.5 s delta total=%u ticks → %.1f%% busy",
                         t1.user, t1.system, t1.idle, t1.nice, total, total == 0 ? 0 : 100 * Double(busy) / Double(total)))
        }
    } else {
        unavailable("host_statistics(HOST_CPU_LOAD_INFO)", "call failed")
    }

    var load = [Double](repeating: 0, count: 3)
    if getloadavg(&load, 3) == 3 {
        print(String(format: "  getloadavg: %.2f %.2f %.2f", load[0], load[1], load[2]))
    } else {
        unavailable("getloadavg", "returned fewer than 3")
    }

    // Empirical check of index → cluster: background QoS threads are confined to E cores.
    let bg = busyShare(qos: .background, threads: 4, seconds: 1.5)
    print("  busy share with 4 threads at .background QoS:       " + bg.enumerated().map { String(format: "%d:%.0f%%", $0.offset, $0.element * 100) }.joined(separator: " "))
    let ui = busyShare(qos: .userInteractive, threads: 4, seconds: 1.5)
    print("  busy share with 4 threads at .userInteractive QoS:  " + ui.enumerated().map { String(format: "%d:%.0f%%", $0.offset, $0.element * 100) }.joined(separator: " "))

    bench("host_processor_info per-core") { _ = readPerCoreTicks() }
    bench("host_statistics HOST_CPU_LOAD_INFO") { _ = readTotalTicks() }
    bench("getloadavg") { var l = [Double](repeating: 0, count: 3); _ = getloadavg(&l, 3) }
    bench("IODeviceTree:/cpus topology (one-off)", iterations: 200) { _ = readCPUTopology() }
}
