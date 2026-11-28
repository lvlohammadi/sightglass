import Darwin
import Foundation

/// 1. Process list: proc_listallpids, proc_pidinfo(PROC_PIDTBSDINFO), proc_pidpath, proc_name.
func probeProcessList() {
    header("1. Process list")

    let pids = listAllPids()
    guard !pids.isEmpty else { unavailable("proc_listallpids", errnoString()); return }
    // proc_listpids returns BYTES, proc_listallpids returns a COUNT.
    let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
    print("proc_listallpids: \(pids.count) pids (min \(pids.min()!), max \(pids.max()!)), contains pid 0: \(pids.contains(0))")
    print("proc_listpids(PROC_ALL_PIDS, nil) -> \(bytes) bytes = \(Int(bytes) / MemoryLayout<pid_t>.stride) slots (upper bound, not a count)")

    struct Tally { var total = 0, bsd = 0, path = 0, pname = 0 }
    var own = Tally(), other = Tally(), unknown = 0
    var uidHistogram: [uid_t: Int] = [:]
    var sample: (pid: pid_t, bi: proc_bsdinfo)?
    var bsdErrnos: [Int32: Int] = [:]
    var pathErrnos: [Int32: Int] = [:]

    // uid for pids where BSDINFO fails comes from sysctl KERN_PROC (works for every pid).
    let kinfo = kinfoProcAll()

    for pid in pids {
        errno = 0
        let bi = bsdInfo(pid)
        if bi == nil { bsdErrnos[errno, default: 0] += 1 }
        let uid: uid_t? = bi?.pbi_uid ?? kinfo[pid]?.uid
        guard let uid else { unknown += 1; continue }
        uidHistogram[uid, default: 0] += 1
        errno = 0
        let path = procPath(pid)
        if path == nil { pathErrnos[errno, default: 0] += 1 }
        let pn = procName(pid)
        func bump(_ t: inout Tally) {
            t.total += 1
            if bi != nil { t.bsd += 1 }
            if path != nil { t.path += 1 }
            if pn != nil { t.pname += 1 }
        }
        if uid == getuid() { bump(&own) } else { bump(&other) }
        if pid == getpid(), let bi { sample = (pid, bi) }
    }

    print("our uid = \(getuid())")
    print("own uid : \(own.total) pids | bsdinfo ok \(own.bsd) | proc_pidpath ok \(own.path) | proc_name ok \(own.pname)")
    print("other   : \(other.total) pids | bsdinfo ok \(other.bsd) | proc_pidpath ok \(other.path) | proc_name ok \(other.pname)")
    print("uid unknown (no bsdinfo, no kinfo): \(unknown)")
    print("uid histogram: " + uidHistogram.sorted { $0.value > $1.value }.map { "uid \($0.key): \($0.value)" }.joined(separator: ", "))
    print("bsdinfo failures by errno: \(bsdErrnos.map { "\(errnoString($0.key)) x\($0.value)" })")
    print("proc_pidpath failures by errno: \(pathErrnos.map { "\(errnoString($0.key)) x\($0.value)" })")

    if let (pid, bi) = sample {
        let start = Double(bi.pbi_start_tvsec) + Double(bi.pbi_start_tvusec) / 1e6
        print("""
        sample (self) pid \(pid): ppid=\(bi.pbi_ppid) uid=\(bi.pbi_uid) ruid=\(bi.pbi_ruid) pgid=\(bi.pbi_pgid) status=\(bi.pbi_status)
          pbi_name='\(string(fromTuple: bi.pbi_name))' pbi_comm='\(string(fromTuple: bi.pbi_comm))'
          pbi_start_tvsec/usec=\(bi.pbi_start_tvsec)/\(bi.pbi_start_tvusec) -> \(Date(timeIntervalSince1970: start)) (unix epoch, wall clock)
          pbi_flags=0x\(String(bi.pbi_flags, radix: 16)) [\(describeFlags(bi.pbi_flags))]
          proc_pidpath=\(shortenHome(procPath(pid) ?? "nil"))
          proc_name=\(procName(pid) ?? "nil")
        """)
    }

    // pbi_flags usage across all pids
    var flagCounts: [String: Int] = [:]
    for pid in pids { if let bi = bsdInfo(pid) { for n in flagNames(bi.pbi_flags) { flagCounts[n, default: 0] += 1 } } }
    print("pbi_flags seen: " + flagCounts.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))

    // Other flavours for other-uid pids
    var shortOwn = 0, shortOther = 0, shortErr: [Int32: Int] = [:]
    for pid in pids {
        errno = 0
        if let sb = shortBsdInfo(pid) { if sb.pbsi_uid == getuid() { shortOwn += 1 } else { shortOther += 1 } }
        else { shortErr[errno, default: 0] += 1 }
    }
    print("PROC_PIDT_SHORTBSDINFO: ok own \(shortOwn), ok other-uid \(shortOther), failures \(shortErr.map { "\(errnoString($0.key)) x\($0.value)" })")
    var uidBuf = [pid_t](repeating: 0, count: 4096)
    let uidBytes = proc_listpids(UInt32(PROC_UID_ONLY), UInt32(getuid()), &uidBuf, Int32(uidBuf.count * 4))
    print("proc_listpids(PROC_UID_ONLY, our uid) -> \(uidBytes / 4) pids (returns bytes)")
    let otherPaths = pids.filter { (kinfo[$0]?.uid ?? getuid()) != getuid() }.prefix(3).map { "\($0): kinfo comm='\(kinfo[$0]?.comm ?? "?")' path=\(procPath($0) ?? "nil")" }
    print("other-uid examples (identity from sysctl + proc_pidpath): \(otherPaths)")

    // Cost
    let tList = measure(runs: 50) { _ = listAllPids() }
    let tBsd = measure(runs: 20) { for pid in pids { _ = bsdInfo(pid) } }
    let tPath = measure(runs: 20) { for pid in pids { _ = procPath(pid) } }
    let tName = measure(runs: 20) { for pid in pids { _ = procName(pid) } }
    let tKinfo = measure(runs: 20) { _ = kinfoProcAll() }
    let tShort = measure(runs: 20) { for pid in pids { _ = shortBsdInfo(pid) } }
    print("cost shortbsdinfo x\(pids.count): \(tShort)  -> \(f(tShort.avg / Double(pids.count) * 1000, 2)) us/pid")
    let n = Double(pids.count)
    print("cost proc_listallpids: \(tList)")
    print("cost bsdinfo x\(pids.count): \(tBsd)  -> \(f(tBsd.avg / n * 1000, 2)) us/pid")
    print("cost proc_pidpath x\(pids.count): \(tPath)  -> \(f(tPath.avg / n * 1000, 2)) us/pid")
    print("cost proc_name x\(pids.count): \(tName)  -> \(f(tName.avg / n * 1000, 2)) us/pid")
    print("cost sysctl KERN_PROC_ALL (one call, \(kinfo.count) entries: pid/ppid/uid/start/comm): \(tKinfo)")
}

private let flagTable: [(Int32, String)] = [
    (PROC_FLAG_SYSTEM, "SYSTEM"), (PROC_FLAG_TRACED, "TRACED"), (PROC_FLAG_INEXIT, "INEXIT"),
    (PROC_FLAG_PPWAIT, "PPWAIT"), (PROC_FLAG_LP64, "LP64"), (PROC_FLAG_SLEADER, "SLEADER"),
    (PROC_FLAG_CTTY, "CTTY"), (PROC_FLAG_CONTROLT, "CONTROLT"), (PROC_FLAG_THCWD, "THCWD"),
    (PROC_FLAG_PSUGID, "PSUGID"), (PROC_FLAG_EXEC, "EXEC"),
]

func flagNames(_ flags: UInt32) -> [String] {
    flagTable.filter { flags & UInt32($0.0) != 0 }.map(\.1)
}

func describeFlags(_ flags: UInt32) -> String { flagNames(flags).joined(separator: "|") }

struct KinfoLite { var ppid: pid_t; var uid: uid_t; var comm: String; var startSec: Int }

/// Alternative bulk source: one sysctl returns kinfo_proc for every process, no permission checks.
func kinfoProcAll() -> [pid_t: KinfoLite] {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [:] }
    size += size / 8  // head-room: the table can grow between the two calls
    let count = size / MemoryLayout<kinfo_proc>.stride
    var buf = [kinfo_proc](repeating: kinfo_proc(), count: count)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [:] }
    let got = size / MemoryLayout<kinfo_proc>.stride
    var out: [pid_t: KinfoLite] = [:]
    out.reserveCapacity(got)
    for k in buf.prefix(got) {
        out[k.kp_proc.p_pid] = KinfoLite(
            ppid: k.kp_eproc.e_ppid,
            uid: k.kp_eproc.e_ucred.cr_uid,
            comm: string(fromTuple: k.kp_proc.p_comm),
            startSec: k.kp_proc.p_un.__p_starttime.tv_sec)
    }
    return out
}
