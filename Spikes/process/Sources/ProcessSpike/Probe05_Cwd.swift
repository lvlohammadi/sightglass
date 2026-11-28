import Darwin
import Foundation

func cwd(of pid: pid_t) -> String? {
    var vi = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vi, size) == size else { return nil }
    // vip_path is a 1024-byte C array (MAXPATHLEN) imported as a tuple.
    return withUnsafeBytes(of: &vi.pvi_cdir.vip_path) { raw in
        String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
}

/// 5. Working directory through PROC_PIDVNODEPATHINFO.
func probeCwd() {
    header("5. Working directory (PROC_PIDVNODEPATHINFO -> pvi_cdir.vip_path)")
    print("sizeof(proc_vnodepathinfo) = \(MemoryLayout<proc_vnodepathinfo>.size) bytes")
    let pids = listAllPids()
    let kinfo = kinfoProcAll()
    var ownOK = 0, ownTotal = 0, otherOK = 0, otherTotal = 0
    var errs: [Int32: Int] = [:]
    var notRoot = 0
    var kinds: [String: Int] = [:]
    for pid in pids {
        guard let uid = bsdInfo(pid)?.pbi_uid ?? kinfo[pid]?.uid else { continue }
        errno = 0
        let dir = cwd(of: pid)
        if dir == nil { errs[errno, default: 0] += 1 }
        if uid == getuid() {
            ownTotal += 1
            if let dir {
                ownOK += 1
                if dir != "/" { notRoot += 1 }
                let home = NSHomeDirectory()
                let kind = dir == "/" ? "/" : dir == home ? "~" : dir.hasPrefix(home) ? "~/…" : dir.hasPrefix("/private/var") ? "/private/var/…" : "other"
                kinds[kind, default: 0] += 1
            }
        } else {
            otherTotal += 1
            if dir != nil { otherOK += 1 }
        }
    }
    print("own uid: \(ownOK)/\(ownTotal) readable (\(notRoot) with cwd other than '/')")
    print("other uid/root: \(otherOK)/\(otherTotal) readable")
    print("failures by errno: \(errs.map { "\(errnoString($0.key)) x\($0.value)" })")
    print("own-uid cwd kinds: \(kinds.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
    print("self: \(shortenHome(cwd(of: getpid()) ?? "nil"))")
    let t = measure(runs: 20) { for pid in pids { _ = cwd(of: pid) } }
    print("cost over all \(pids.count) pids: \(t) -> \(f(t.avg / Double(pids.count) * 1000, 2)) us/pid")
}
