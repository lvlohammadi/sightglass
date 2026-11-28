import Foundation

/// Side check for item 7: with IOReport CPU energy frozen, does the per-process energy counter still move?
/// proc_pid_rusage(RUSAGE_INFO_V6): ri_energy_nj (billed energy), ri_penergy_nj (P-core energy).
func readOwnRusage() -> rusage_info_v6? {
    var info = rusage_info_v6()
    let rc = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
    }
    return rc == 0 ? info : nil
}

func probeRusageEnergy() {
    section("7b. Per-process energy (proc_pid_rusage RUSAGE_INFO_V6), own process only")
    guard let a = readOwnRusage() else {
        unavailable("proc_pid_rusage(RUSAGE_INFO_V6)", errnoString())
        return
    }
    busyThreads(4, seconds: 2, qos: .userInteractive).wait()
    guard let b = readOwnRusage() else { return }
    let cpuNs = (b.ri_user_time &- a.ri_user_time) &+ (b.ri_system_time &- a.ri_system_time)
    print("  2 s with 4 busy threads: ri_energy_nj \(a.ri_energy_nj) → \(b.ri_energy_nj) (Δ \(b.ri_energy_nj &- a.ri_energy_nj) nJ = \(String(format: "%.3f", Double(b.ri_energy_nj &- a.ri_energy_nj) / 1e9)) J)")
    print("                           ri_penergy_nj \(a.ri_penergy_nj) → \(b.ri_penergy_nj) (Δ \(b.ri_penergy_nj &- a.ri_penergy_nj) nJ)")
    print("                           ri_billed_energy Δ \(b.ri_billed_energy &- a.ri_billed_energy), ri_serviced_energy Δ \(b.ri_serviced_energy &- a.ri_serviced_energy)")
    print("                           user+system time Δ \(cpuNs) (mach time units), ri_instructions Δ \(b.ri_instructions &- a.ri_instructions), ri_cycles Δ \(b.ri_cycles &- a.ri_cycles), ri_pcycles Δ \(b.ri_pcycles &- a.ri_pcycles)")
    bench("proc_pid_rusage(self, RUSAGE_INFO_V6)") { _ = readOwnRusage() }
}
