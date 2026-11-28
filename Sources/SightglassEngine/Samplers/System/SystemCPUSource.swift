import CSightglassPrivate
import Foundation
import IOKit

/// Per-core tick counters from `host_processor_info` and the core layout from the device tree.
public struct SystemCPUSource: CPUSource {
    public let coreKinds: [CoreKind]

    public init() {
        coreKinds = Self.readCoreKinds()
    }

    public func readCoreTicks() throws -> [CoreTicks] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(hostPort, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else {
            throw SourceError("macOS did not return per-core CPU counters (host_processor_info error \(result))")
        }
        // The kernel allocates the array into this task on every call; it must be freed.
        defer {
            vm_deallocate(sg_mach_task_self(), vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        var cores: [CoreTicks] = []
        cores.reserveCapacity(Int(cpuCount))
        for i in 0..<Int(cpuCount) {
            let base = i * Int(CPU_STATE_MAX)
            // 32-bit counters in 1/100 s. They wrap after about 497 days of one state; a wrap
            // makes one sample unavailable, which the calculator handles.
            cores.append(CoreTicks(
                user: UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])),
                system: UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])),
                idle: UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])),
                nice: UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))))
        }
        return cores
    }

    public func loadAverage() -> [Double] {
        var load = [Double](repeating: 0, count: 3)
        return getloadavg(&load, 3) == 3 ? load : []
    }

    /// Cluster of each logical core, by logical CPU number.
    /// Primary: `cluster-type` ("E" or "P") in IODeviceTree:/cpus. Fallback: the perflevel counts,
    /// with efficiency cores first, which is how Apple silicon numbers them.
    static func readCoreKinds() -> [CoreKind] {
        var byIndex: [Int: CoreKind] = [:]
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        if cpus != 0 {
            defer { IOObjectRelease(cpus) }
            for child in IOKitSupport.children(cpus, plane: "IODeviceTree") {
                defer { IOObjectRelease(child) }
                guard let index = (IOKitSupport.property(child, "logical-cpu-id") as? NSNumber)?.intValue,
                      let data = IOKitSupport.property(child, "cluster-type") as? Data else { continue }
                let type = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
                byIndex[index] = type == "E" ? .efficiency : .performance
            }
        }
        let logical = Int(Sysctl.integer("hw.logicalcpu") ?? 0)
        if !byIndex.isEmpty, byIndex.count >= logical {
            return (0..<byIndex.count).map { byIndex[$0] ?? .performance }
        }
        let efficiency = Int(Sysctl.integer("hw.perflevel1.logicalcpu") ?? 0)
        return (0..<logical).map { $0 < efficiency ? .efficiency : .performance }
    }
}
