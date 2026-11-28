import Darwin
import Foundation

/// 3. Cost of a full sweep over every pid. Budget: 0.5% of one core at one sweep per 5 s = 25 ms CPU per sweep.
func probeSweepCost() {
    header("3. Full sweep cost (20 sweeps each)")
    let n = listAllPids().count
    print("pids: \(n)")

    var okRusage = 0
    let full = measure(runs: 20) {
        okRusage = 0
        for pid in listAllPids() {
            if rusageV6(pid) != nil { okRusage += 1 }
            _ = bsdInfo(pid)
        }
    }
    let cheap = measure(runs: 20) {
        for pid in listAllPids() { _ = rusageV6(pid) }
    }
    let withThreads = measure(runs: 20) {
        for pid in listAllPids() { _ = rusageV6(pid); _ = taskInfo(pid) }
    }
    let everything = measure(runs: 20) {
        for pid in listAllPids() { _ = rusageV6(pid); _ = bsdInfo(pid); _ = taskInfo(pid); _ = procPath(pid) }
    }
    // Reuse one buffer for the pid list and one rusage struct: what the engine would really do.
    var pidBuf = [pid_t](repeating: 0, count: 4096)
    var ri = rusage_info_v6()
    let tight = measure(runs: 20) {
        let got = proc_listallpids(&pidBuf, Int32(pidBuf.count * MemoryLayout<pid_t>.stride))
        for i in 0..<Int(max(got, 0)) {
            _ = withUnsafeMutablePointer(to: &ri) { p in
                p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pidBuf[i], RUSAGE_INFO_V6, $0) }
            }
        }
    }

    func line(_ label: String, _ t: Timing) {
        // share of one core if this sweep runs every 5 s
        let pct = t.cpuAvg / 5000 * 100
        print("  \(label): \(t) | \(f(t.avg / Double(n) * 1000, 2)) us/pid | \(f(pct, 4))% of one core at 1 sweep / 5 s")
    }
    line("list + rusage + bsdinfo          ", full)
    line("list + rusage only               ", cheap)
    line("list + rusage only (reused bufs) ", tight)
    line("list + rusage + taskinfo         ", withThreads)
    line("list + rusage+bsd+taskinfo+path  ", everything)
    print("  rusage succeeded for \(okRusage)/\(n) pids in the last full sweep")
    print("  budget check: 0.5% of one core over 5 s = 25 ms CPU per sweep")

    // Fallback for pids we cannot read (root / other users): /bin/ps is setuid root.
    // Gives cumulative CPU time at 10 ms resolution and RSS (KiB), not footprint.
    var ru0 = rusage(); getrusage(RUSAGE_CHILDREN, &ru0)
    var walls: [Double] = []
    var rows = 0, otherRows = 0, otherWithTime = 0
    let kinfo = kinfoProcAll()
    for i in 0..<10 {
        guard let r = run("/bin/ps", ["-axo", "pid=,time=,rss="]) else { unavailable("ps fallback", "/bin/ps not runnable"); return }
        walls.append(r.wallMs)
        if i == 0 {
            for line in r.out.split(separator: "\n") {
                let c = line.split(separator: " ", omittingEmptySubsequences: true)
                guard c.count >= 3, let pid = pid_t(c[0]) else { continue }
                rows += 1
                if kinfo[pid]?.uid != getuid() { otherRows += 1; if c[1] != "0:00.00" { otherWithTime += 1 } }
            }
        }
    }
    var ru1 = rusage(); getrusage(RUSAGE_CHILDREN, &ru1)
    func cpuMs(_ r: rusage) -> Double { Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1e3 + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e3 }
    let psCPU = (cpuMs(ru1) - cpuMs(ru0)) / 10
    print("  fallback `/bin/ps -axo pid=,time=,rss=` (setuid root): \(rows) rows, \(otherRows) for root/other users (\(otherWithTime) with non-zero CPU time); avg \(f(walls.reduce(0, +) / 10, 1)) ms wall, \(f(psCPU, 1)) ms child CPU per run -> \(f(psCPU / 5000 * 100, 3))% of one core at 1 run / 5 s")
}
