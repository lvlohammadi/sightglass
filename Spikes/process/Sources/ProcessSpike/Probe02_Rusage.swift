import Darwin
import Foundation

/// Fields of rusage_info_v6 we care about. KeyPaths to imported C struct fields work fine.
/// (nonisolated(unsafe): KeyPath is not Sendable in Swift 6; this table is immutable.)
nonisolated(unsafe) let rusageFields: [(String, KeyPath<rusage_info_v6, UInt64>)] = [
    ("ri_user_time", \.ri_user_time), ("ri_system_time", \.ri_system_time),
    ("ri_pkg_idle_wkups", \.ri_pkg_idle_wkups), ("ri_interrupt_wkups", \.ri_interrupt_wkups),
    ("ri_pageins", \.ri_pageins), ("ri_wired_size", \.ri_wired_size),
    ("ri_resident_size", \.ri_resident_size), ("ri_phys_footprint", \.ri_phys_footprint),
    ("ri_proc_start_abstime", \.ri_proc_start_abstime), ("ri_proc_exit_abstime", \.ri_proc_exit_abstime),
    ("ri_child_user_time", \.ri_child_user_time), ("ri_child_system_time", \.ri_child_system_time),
    ("ri_diskio_bytesread", \.ri_diskio_bytesread), ("ri_diskio_byteswritten", \.ri_diskio_byteswritten),
    ("ri_cpu_time_qos_default", \.ri_cpu_time_qos_default),
    ("ri_cpu_time_qos_background", \.ri_cpu_time_qos_background),
    ("ri_cpu_time_qos_utility", \.ri_cpu_time_qos_utility),
    ("ri_cpu_time_qos_user_initiated", \.ri_cpu_time_qos_user_initiated),
    ("ri_cpu_time_qos_user_interactive", \.ri_cpu_time_qos_user_interactive),
    ("ri_billed_system_time", \.ri_billed_system_time), ("ri_serviced_system_time", \.ri_serviced_system_time),
    ("ri_logical_writes", \.ri_logical_writes),
    ("ri_lifetime_max_phys_footprint", \.ri_lifetime_max_phys_footprint),
    ("ri_interval_max_phys_footprint", \.ri_interval_max_phys_footprint),
    ("ri_instructions", \.ri_instructions), ("ri_cycles", \.ri_cycles),
    ("ri_billed_energy", \.ri_billed_energy), ("ri_serviced_energy", \.ri_serviced_energy),
    ("ri_runnable_time", \.ri_runnable_time), ("ri_flags", \.ri_flags),
    ("ri_user_ptime", \.ri_user_ptime), ("ri_system_ptime", \.ri_system_ptime),
    ("ri_pinstructions", \.ri_pinstructions), ("ri_pcycles", \.ri_pcycles),
    ("ri_energy_nj", \.ri_energy_nj), ("ri_penergy_nj", \.ri_penergy_nj),
    ("ri_secure_time_in_system", \.ri_secure_time_in_system),
    ("ri_neural_footprint", \.ri_neural_footprint),
    ("ri_lifetime_max_neural_footprint", \.ri_lifetime_max_neural_footprint),
    ("ri_conclave_footprint", \.ri_conclave_footprint),
    ("ri_page_wait_time_mach", \.ri_page_wait_time_mach), ("ri_page_cache_hits", \.ri_page_cache_hits),
]

/// 2. proc_pid_rusage(RUSAGE_INFO_V6): coverage, populated fields, units, energy, thread count.
func probeRusage() {
    header("2. proc_pid_rusage (RUSAGE_INFO_V6 = \(RUSAGE_INFO_V6), RUSAGE_INFO_CURRENT = \(RUSAGE_INFO_CURRENT))")
    print("sizeof(rusage_info_v6) = \(MemoryLayout<rusage_info_v6>.size) bytes; mach timebase = \(machTimebase.numer)/\(machTimebase.denom)")

    let pids = listAllPids()
    let kinfo = kinfoProcAll()

    // --- coverage
    struct Cov { var total = 0, ok = 0; var errs: [Int32: Int] = [:]; var failed: [String] = [] }
    var own = Cov(), root = Cov(), others = Cov()
    var tiOwn = Cov(), tiRoot = Cov(), tiOthers = Cov()
    var readable: [rusage_info_v6] = []

    for pid in pids {
        guard let uid = bsdInfo(pid)?.pbi_uid ?? kinfo[pid]?.uid else { continue }
        errno = 0
        let ri = rusageV6(pid)
        let e1 = errno
        errno = 0
        let ti = taskInfo(pid)
        let e2 = errno
        func bump(_ c: inout Cov, ok: Bool, err: Int32) {
            c.total += 1
            if ok { c.ok += 1 } else {
                c.errs[err, default: 0] += 1
                if c.failed.count < 6 { c.failed.append("\(pid):\(kinfo[pid]?.comm ?? "?")") }
            }
        }
        if uid == getuid() { bump(&own, ok: ri != nil, err: e1); bump(&tiOwn, ok: ti != nil, err: e2) }
        else if uid == 0 { bump(&root, ok: ri != nil, err: e1); bump(&tiRoot, ok: ti != nil, err: e2) }
        else { bump(&others, ok: ri != nil, err: e1); bump(&tiOthers, ok: ti != nil, err: e2) }
        if let ri { readable.append(ri) }
    }
    func show(_ label: String, _ c: Cov) {
        let errs = c.errs.map { "\(errnoString($0.key)) x\($0.value)" }.joined(separator: ", ")
        print("  \(label): \(c.ok)/\(c.total) ok" + (c.errs.isEmpty ? "" : " | failures: \(errs) e.g. \(c.failed)"))
    }
    print("proc_pid_rusage coverage:")
    show("own uid          ", own); show("root (uid 0)     ", root); show("other non-root   ", others)
    print("proc_pidinfo(PROC_PIDTASKINFO) coverage (thread count pti_threadnum):")
    show("own uid          ", tiOwn); show("root (uid 0)     ", tiRoot); show("other non-root   ", tiOthers)

    // --- populated fields across every readable pid
    print("field population over \(readable.count) readable pids (count with non-zero value, max value):")
    for (name, kp) in rusageFields {
        let nonzero = readable.filter { $0[keyPath: kp] != 0 }.count
        let mx = readable.map { $0[keyPath: kp] }.max() ?? 0
        print("  \(name.padding(toLength: 34, withPad: " ", startingAt: 0)) nonzero \(String(nonzero).padding(toLength: 5, withPad: " ", startingAt: 0)) max \(mx)")
    }

    // --- units: a busy child we own
    guard let child = spawnChild("/usr/bin/yes", []) else { unavailable("unit test", "cannot spawn /usr/bin/yes"); return }
    defer { child.terminate(); child.waitUntilExit() }
    let cpid = child.processIdentifier
    sleepMs(300)
    let clock = ContinuousClock()
    guard let a = rusageV6(cpid) else { unavailable("unit test", "rusage on child failed: \(errnoString())"); return }
    let ta = clock.now
    let tiA = taskInfo(cpid)
    sleepMs(2000)
    guard let b = rusageV6(cpid) else { unavailable("unit test", "rusage on child failed: \(errnoString())"); return }
    let tb = clock.now
    let tiB = taskInfo(cpid)
    let wallNs = ms(tb - ta) * 1e6
    let rawDelta = Double((b.ri_user_time + b.ri_system_time) - (a.ri_user_time + a.ri_system_time))
    print("\nUNITS (busy child `yes`, pid \(cpid), window \(f(wallNs / 1e6, 1)) ms):")
    print("  raw delta(ri_user_time + ri_system_time) = \(Int(rawDelta))")
    print("  raw / wall_ns = \(f(rawDelta / wallNs, 4))   (1.0 => nanoseconds; \(f(Double(machTimebase.denom) / Double(machTimebase.numer), 4)) => mach ticks)")
    let convNs = Double(machToNs(UInt64(rawDelta)))
    print("  as mach ticks -> \(f(convNs / 1e6, 1)) ms CPU = \(f(convNs / wallNs * 100, 1))% of one core")
    print("  as nanoseconds -> \(f(rawDelta / 1e6, 1)) ms CPU = \(f(rawDelta / wallNs * 100, 1))% of one core")
    if let tiA, let tiB {
        let d = Double((tiB.pti_total_user + tiB.pti_total_system) - (tiA.pti_total_user + tiA.pti_total_system))
        print("  proc_taskinfo.pti_total_user+system raw delta = \(Int(d)); raw / wall_ns = \(f(d / wallNs, 4))")
        print("  pti_threadnum = \(tiB.pti_threadnum), pti_resident_size = \(tiB.pti_resident_size), pti_virtual_size = \(tiB.pti_virtual_size)")
    }
    // total-since-start vs ps
    if let c = rusageV6(cpid), let ps = run("/bin/ps", ["-o", "time=,utime=,stime=", "-p", "\(cpid)"]) {
        let u = Double(machToNs(c.ri_user_time)) / 1e9, s = Double(machToNs(c.ri_system_time)) / 1e9
        print("  cumulative: ri_user(ticks->s)=\(f(u, 2)) ri_system(ticks->s)=\(f(s, 2)) total=\(f(u + s, 2)) s | raw-as-ns total=\(f(Double(c.ri_user_time + c.ri_system_time) / 1e9, 2)) s")
        print("  ps -o time,utime,stime: \(ps.out.trimmingCharacters(in: .whitespacesAndNewlines))")
    }

    // --- energy
    let dE = Double(b.ri_energy_nj - a.ri_energy_nj), dPE = Double(b.ri_penergy_nj - a.ri_penergy_nj)
    let dBilled = Double(b.ri_billed_energy - a.ri_billed_energy)
    let secs = wallNs / 1e9
    print("ENERGY (same window):")
    print("  delta ri_energy_nj = \(Int(dE)) -> \(f(dE / 1e9 / secs, 3)) W if nanojoules")
    print("  delta ri_penergy_nj = \(Int(dPE)) -> \(f(dPE / 1e9 / secs, 3)) W (P-core share)")
    print("  delta ri_billed_energy = \(Int(dBilled)) -> \(f(dBilled / 1e9 / secs, 3)) W if nanojoules")
    print("  delta ri_serviced_energy = \(b.ri_serviced_energy - a.ri_serviced_energy)")
    print("P/E split (same window):")
    let dP = Double((b.ri_user_ptime + b.ri_system_ptime) - (a.ri_user_ptime + a.ri_system_ptime))
    print("  delta (ri_user_ptime+ri_system_ptime) raw = \(Int(dP)) = \(f(dP / rawDelta * 100, 1))% of total CPU time -> E-core time = total - ptime")
    print("  delta ri_instructions = \(b.ri_instructions - a.ri_instructions), ri_pinstructions = \(b.ri_pinstructions - a.ri_pinstructions)")
    print("  delta ri_cycles = \(b.ri_cycles - a.ri_cycles), ri_pcycles = \(b.ri_pcycles - a.ri_pcycles)")
    let cyc = Double(b.ri_cycles - a.ri_cycles)
    print("  cycles / cpu-second = \(f(cyc / (convNs / 1e9) / 1e9, 2)) GHz effective, IPC = \(f(Double(b.ri_instructions - a.ri_instructions) / cyc, 2))")
    print("  delta ri_runnable_time raw = \(b.ri_runnable_time - a.ri_runnable_time)")
    print("  wakeups delta: pkg_idle=\(b.ri_pkg_idle_wkups - a.ri_pkg_idle_wkups) interrupt=\(b.ri_interrupt_wkups - a.ri_interrupt_wkups)")
    print("  child memory: phys_footprint=\(b.ri_phys_footprint) resident=\(b.ri_resident_size) lifetime_max=\(b.ri_lifetime_max_phys_footprint) neural=\(b.ri_neural_footprint)")
    print("  ri_proc_start_abstime=\(b.ri_proc_start_abstime) (mach ticks since boot; now=\(mach_absolute_time())) -> age \(f(Double(machToNs(mach_absolute_time() - b.ri_proc_start_abstime)) / 1e9, 2)) s")
    print("  ri_uuid = \(UUID(uuid: b.ri_uuid))  (Mach-O UUID of the main executable)")

    // --- same loop pinned to the efficiency cores (background QoS) as a sanity check of energy and P/E split
    if let bg = spawnChild("/usr/sbin/taskpolicy", ["-b", "/usr/bin/yes"]) {
        defer { bg.terminate(); bg.waitUntilExit() }
        sleepMs(400)
        if let x = rusageV6(bg.processIdentifier) {
            let t0 = clock.now
            sleepMs(2000)
            if let y = rusageV6(bg.processIdentifier) {
                let w = ms(clock.now - t0) / 1e3
                let cpu = Double(machToNs((y.ri_user_time + y.ri_system_time) - (x.ri_user_time + x.ri_system_time))) / 1e9
                let pt = Double(machToNs((y.ri_user_ptime + y.ri_system_ptime) - (x.ri_user_ptime + x.ri_system_ptime))) / 1e9
                let e = Double(y.ri_energy_nj - x.ri_energy_nj) / 1e9
                print("E-CORE CHECK (`taskpolicy -b yes`, \(f(w, 2)) s): CPU \(f(cpu / w * 100, 1))%, P-core time \(f(pt / max(cpu, 1e-9) * 100, 1))% of it, energy \(f(e / w, 3)) W, penergy \(f(Double(y.ri_penergy_nj - x.ri_penergy_nj) / 1e9 / w, 3)) W, \(f(Double(y.ri_cycles - x.ri_cycles) / max(cpu, 1e-9) / 1e9, 2)) GHz, qos_background time delta \(y.ri_cpu_time_qos_background - x.ri_cpu_time_qos_background)")
            }
        }
    } else { unavailable("E-core check", "cannot spawn /usr/sbin/taskpolicy") }

    // --- older flavours still accepted?
    for flavor in [RUSAGE_INFO_V0, RUSAGE_INFO_V4, RUSAGE_INFO_V5, RUSAGE_INFO_V6, 7] {
        var ri = rusage_info_v6()
        let r = withUnsafeMutablePointer(to: &ri) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), flavor, $0) }
        }
        print("  flavor \(flavor): \(r == 0 ? "ok" : "fails \(errnoString())")")
    }
}
