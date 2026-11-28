import Foundation

func readBootTime() -> Date? {
    guard let tv = sysctlStruct("kern.boottime", timeval()) else { return nil }
    return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6)
}

func probeSystemFacts() {
    section("10. System facts")
    if let boot = readBootTime() {
        let up = Date().timeIntervalSince(boot)
        print(String(format: "  kern.boottime = %@ → uptime %.0f s (%.2f h)", boot.description, up, up / 3600))
    } else {
        unavailable("kern.boottime", errnoString())
    }
    print(String(format: "  ProcessInfo.systemUptime = %.0f s (excludes time asleep)", ProcessInfo.processInfo.systemUptime))
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC, &ts)
    print("  clock_gettime(CLOCK_MONOTONIC) = \(ts.tv_sec) s (includes sleep)")
    for key in ["machdep.cpu.brand_string", "hw.model", "hw.machine", "hw.targettype", "kern.osproductversion", "kern.osversion", "kern.ostype", "kern.osrelease", "kern.hostname"] {
        if key == "kern.hostname" {
            print("  \(key) = \(sysctlString(key) == nil ? "UNAVAILABLE" : "<readable, not printed>")")
        } else {
            print("  \(key) = \(sysctlString(key) ?? "UNAVAILABLE")")
        }
    }
    for key in ["hw.memsize", "hw.ncpu", "hw.physicalcpu", "hw.logicalcpu", "hw.cpufrequency", "hw.tbfrequency", "hw.pagesize"] {
        print("  \(key) = \(sysctlInt(key).map(String.init) ?? "UNAVAILABLE (\(errnoString()))")")
    }
    let v = ProcessInfo.processInfo.operatingSystemVersion
    print("  ProcessInfo.operatingSystemVersion = \(v.majorVersion).\(v.minorVersion).\(v.patchVersion); operatingSystemVersionString = \(ProcessInfo.processInfo.operatingSystemVersionString)")
    print("  ProcessInfo.physicalMemory = \(ProcessInfo.processInfo.physicalMemory) processorCount=\(ProcessInfo.processInfo.processorCount) activeProcessorCount=\(ProcessInfo.processInfo.activeProcessorCount)")
    bench("sysctl kern.boottime") { _ = readBootTime() }
    bench("sysctl machdep.cpu.brand_string") { _ = sysctlString("machdep.cpu.brand_string") }
}
