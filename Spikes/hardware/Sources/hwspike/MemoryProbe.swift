import Foundation

struct MemorySample {
    var pageSize: UInt64
    var physical: UInt64
    var stats: vm_statistics64_data_t

    func bytes(_ pages: UInt32) -> UInt64 { UInt64(pages) * pageSize }
    func bytes(_ pages: UInt64) -> UInt64 { pages * pageSize }

    // Activity Monitor terms (see FINDINGS.md for how these were checked).
    var appMemory: UInt64 { bytes(UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)) }
    var wired: UInt64 { bytes(stats.wire_count) }
    var compressed: UInt64 { bytes(stats.compressor_page_count) }
    var used: UInt64 { appMemory + wired + compressed }
    var cachedFiles: UInt64 { bytes(UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) }
    var free: UInt64 { bytes(UInt64(stats.free_count) &- UInt64(stats.speculative_count)) }
}

/// Kernel page size as seen by host_statistics64 (16384 on Apple Silicon).
let hostPageSize: UInt64 = {
    var size: vm_size_t = 0
    host_page_size(hostPort, &size)
    return UInt64(size)
}()

let physicalMemory: UInt64 = UInt64(sysctlInt("hw.memsize") ?? 0)

func readVMStatistics() -> vm_statistics64_data_t? {
    var stats = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
        }
    }
    return kr == KERN_SUCCESS ? stats : nil
}

func readSwap() -> xsw_usage? {
    sysctlStruct("vm.swapusage", xsw_usage())
}

func probeMemory() {
    section("2. Memory")
    print("  host_page_size=\(hostPageSize) hw.pagesize=\(sysctlInt("hw.pagesize") ?? -1) vm.pagesize=\(sysctlInt("vm.pagesize") ?? -1) hw.memsize=\(physicalMemory) (\(fmtBytes(physicalMemory)))")
    guard let s = readVMStatistics() else {
        unavailable("host_statistics64(HOST_VM_INFO64)", "call failed")
        return
    }
    let m = MemorySample(pageSize: hostPageSize, physical: physicalMemory, stats: s)
    print("  vm_statistics64 (pages): free=\(s.free_count) active=\(s.active_count) inactive=\(s.inactive_count) wire=\(s.wire_count) speculative=\(s.speculative_count) purgeable=\(s.purgeable_count) throttled=\(s.throttled_count)")
    print("                           compressor_page_count=\(s.compressor_page_count) total_uncompressed_pages_in_compressor=\(s.total_uncompressed_pages_in_compressor) external_page_count=\(s.external_page_count) internal_page_count=\(s.internal_page_count)")
    print("                  counters: pageins=\(s.pageins) pageouts=\(s.pageouts) swapins=\(s.swapins) swapouts=\(s.swapouts) compressions=\(s.compressions) decompressions=\(s.decompressions) faults=\(s.faults)")
    print("  derived: App Memory=\(fmtBytes(m.appMemory)) Wired=\(fmtBytes(m.wired)) Compressed=\(fmtBytes(m.compressed)) → Memory Used=\(fmtBytes(m.used)); Cached Files=\(fmtBytes(m.cachedFiles)); free(excl. speculative)=\(fmtBytes(m.free))")
    let sumAll = m.bytes(UInt64(s.free_count) + UInt64(s.active_count) + UInt64(s.inactive_count) + UInt64(s.wire_count) + UInt64(s.compressor_page_count))
    print("  sanity: free+active+inactive+wire+compressor=\(fmtBytes(sumAll)) vs physical \(fmtBytes(physicalMemory)); used+cached+free=\(fmtBytes(m.used + m.cachedFiles + m.free))")
    print("  sanity: internal+external=\(UInt64(s.internal_page_count) + UInt64(s.external_page_count)) pages vs active+inactive+speculative=\(UInt64(s.active_count) + UInt64(s.inactive_count) + UInt64(s.speculative_count)) pages")

    if let sw = readSwap() {
        print("  vm.swapusage: total=\(fmtBytes(sw.xsu_total)) used=\(fmtBytes(sw.xsu_used)) avail=\(fmtBytes(sw.xsu_avail)) pagesize=\(sw.xsu_pagesize) encrypted=\(sw.xsu_encrypted)")
    } else {
        unavailable("vm.swapusage", errnoString())
    }

    if let lvl = sysctlInt("kern.memorystatus_vm_pressure_level") {
        print("  kern.memorystatus_vm_pressure_level=\(lvl) (1 normal, 2 warning, 4 critical)")
    } else {
        unavailable("kern.memorystatus_vm_pressure_level", errnoString())
    }
    if let lvl = sysctlInt("kern.memorystatus_level") {
        print("  kern.memorystatus_level=\(lvl) (percent of memory considered available)")
    } else {
        unavailable("kern.memorystatus_level", errnoString())
    }

    // Dispatch memory pressure source: fires only on a level CHANGE, so we only prove it can be created.
    let src = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .global())
    let fired = DispatchSemaphore(value: 0)
    src.setEventHandler { fired.signal() }
    src.activate()
    let got = fired.wait(timeout: .now() + 0.3) == .success
    print("  DispatchSource.makeMemoryPressureSource: created, mask=\(src.mask.rawValue), event within 0.3 s=\(got), data=\(src.data.rawValue)")
    src.cancel()

    bench("host_statistics64 HOST_VM_INFO64") { _ = readVMStatistics() }
    bench("sysctl vm.swapusage") { _ = readSwap() }
    bench("sysctl kern.memorystatus_vm_pressure_level") { _ = sysctlInt("kern.memorystatus_vm_pressure_level") }
    bench("sysctl kern.memorystatus_level") { _ = sysctlInt("kern.memorystatus_level") }
}
