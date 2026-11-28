import Foundation

/// Memory composition from `host_statistics64`, swap from `vm.swapusage` and
/// the pressure level from `kern.memorystatus_vm_pressure_level`.
public struct SystemMemorySource: MemorySource {
    private let pageSize: UInt64
    private let totalBytes: UInt64

    public init() {
        var size: vm_size_t = 0
        host_page_size(hostPort, &size)
        pageSize = UInt64(size)
        totalBytes = UInt64(Sysctl.integer("hw.memsize") ?? 0)
    }

    public func readMemory() throws -> MemoryCounters {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, pageSize > 0, totalBytes > 0 else {
            throw SourceError("macOS did not return memory statistics (host_statistics64 error \(result))")
        }
        let swap = Sysctl.structure("vm.swapusage", xsw_usage())
        let pressure = Sysctl.integer("kern.memorystatus_vm_pressure_level").map(Int.init)
        var counters = MemoryCounters(
            pageSize: pageSize, totalBytes: totalBytes,
            freePages: UInt64(stats.free_count), activePages: UInt64(stats.active_count),
            inactivePages: UInt64(stats.inactive_count), wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count), purgeablePages: UInt64(stats.purgeable_count),
            externalPages: UInt64(stats.external_page_count), internalPages: UInt64(stats.internal_page_count),
            speculativePages: UInt64(stats.speculative_count),
            swapUsedBytes: swap?.xsu_used ?? 0, swapTotalBytes: swap?.xsu_total ?? 0,
            pressureLevel: pressure)
        counters.uncompressedPagesInCompressor = UInt64(stats.total_uncompressed_pages_in_compressor)
        counters.pageins = UInt64(stats.pageins)
        counters.pageouts = UInt64(stats.pageouts)
        counters.swapins = UInt64(stats.swapins)
        counters.swapouts = UInt64(stats.swapouts)
        return counters
    }
}
