import Darwin
import Foundation

struct ListeningSocket: Hashable {
    var pid: pid_t
    var proto: String      // "tcp" | "udp"
    var family: String     // "4" | "6" | "46"
    var port: UInt16
    var address: String
}

/// Local address. (insi_laddr and insi_faddr import as two DIFFERENT anonymous union types,
/// so one helper cannot take either without duplicating the body.)
private func addressString(_ ini: in_sockinfo, local: Bool) -> String {
    var addr = ini.insi_laddr
    var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
    if ini.insi_vflag & UInt8(INI_IPV4) != 0 && ini.insi_vflag & UInt8(INI_IPV6) == 0 {
        // IPv4 lives in the LAST 4 bytes of the 16-byte union (ina_46.i46a_addr4).
        inet_ntop(AF_INET, &addr.ina_46.i46a_addr4, &buf, socklen_t(buf.count))
    } else {
        inet_ntop(AF_INET6, &addr.ina_6, &buf, socklen_t(buf.count))
    }
    return String(decoding: buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

/// All TCP listeners and bound UDP sockets of one pid. Returns nil when the fd list cannot be read.
func sockets(of pid: pid_t, fdBuffer: inout [proc_fdinfo], counters: inout (fds: Int, sockets: Int)) -> [ListeningSocket]? {
    let stride = MemoryLayout<proc_fdinfo>.stride
    // First call with nil gives the needed size in BYTES (includes head-room).
    let need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard need > 0 else { return nil }
    if Int(need) / stride > fdBuffer.count { fdBuffer = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(need) / stride + 32) }
    let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fdBuffer, Int32(fdBuffer.count * stride))
    guard got > 0 else { return nil }
    let n = Int(got) / stride
    counters.fds += n
    var out: [ListeningSocket] = []
    var si = socket_fdinfo()
    let siSize = Int32(MemoryLayout<socket_fdinfo>.size)
    for i in 0..<n where fdBuffer[i].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
        counters.sockets += 1
        guard proc_pidfdinfo(pid, fdBuffer[i].proc_fd, PROC_PIDFDSOCKETINFO, &si, siSize) == siSize else { continue }
        let kind = si.psi.soi_kind
        if kind == Int32(SOCKINFO_TCP) {
            let tcp = si.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let ini = tcp.tcpsi_ini
            // insi_lport is an int holding the port in NETWORK byte order in its low 16 bits.
            let port = UInt16(truncatingIfNeeded: ini.insi_lport).bigEndian
            out.append(ListeningSocket(pid: pid, proto: "tcp", family: familyString(ini.insi_vflag), port: port, address: addressString(ini, local: true)))
        } else if kind == Int32(SOCKINFO_IN) && si.psi.soi_protocol == IPPROTO_UDP {
            let ini = si.psi.soi_proto.pri_in
            let port = UInt16(truncatingIfNeeded: ini.insi_lport).bigEndian
            guard port != 0 else { continue }
            out.append(ListeningSocket(pid: pid, proto: "udp", family: familyString(ini.insi_vflag), port: port, address: addressString(ini, local: true)))
        }
    }
    return out
}

private func familyString(_ vflag: UInt8) -> String {
    let v4 = vflag & UInt8(INI_IPV4) != 0, v6 = vflag & UInt8(INI_IPV6) != 0
    return v4 && v6 ? "46" : v6 ? "6" : v4 ? "4" : "?"
}

/// 8. Listening ports.
func probePorts() {
    header("8. Listening ports (PROC_PIDLISTFDS + PROC_PIDFDSOCKETINFO)")
    print("sizeof(proc_fdinfo) = \(MemoryLayout<proc_fdinfo>.size), sizeof(socket_fdinfo) = \(MemoryLayout<socket_fdinfo>.size)")
    let pids = listAllPids()
    let kinfo = kinfoProcAll()
    var fdBuf = [proc_fdinfo](repeating: proc_fdinfo(), count: 1024)
    var counters = (fds: 0, sockets: 0)
    var all: [ListeningSocket] = []
    var ownOK = 0, ownTotal = 0, otherOK = 0, otherTotal = 0
    var errs: [Int32: Int] = [:]
    for pid in pids where pid > 0 {
        let own = kinfo[pid]?.uid == getuid()
        if own { ownTotal += 1 } else { otherTotal += 1 }
        errno = 0
        if let s = sockets(of: pid, fdBuffer: &fdBuf, counters: &counters) {
            if own { ownOK += 1 } else { otherOK += 1 }
            all.append(contentsOf: s)
        } else { errs[errno, default: 0] += 1 }
    }
    print("fd list readable: own uid \(ownOK)/\(ownTotal), other uid/root \(otherOK)/\(otherTotal); failures \(errs.map { "\(errnoString($0.key)) x\($0.value)" })")
    print("scanned \(counters.fds) fds, \(counters.sockets) sockets")
    let tcp = all.filter { $0.proto == "tcp" }
    let udp = all.filter { $0.proto == "udp" }
    print("TCP listeners found: \(tcp.count) sockets, \(Set(tcp.map { "\($0.pid):\($0.port)" }).count) distinct pid:port; UDP bound sockets: \(udp.count)")
    for s in tcp.sorted(by: { ($0.port, $0.pid) < ($1.port, $1.pid) }) {
        print("  tcp\(s.family) \(s.address):\(s.port)  pid \(s.pid) \(procName(s.pid) ?? "?")")
    }
    print("  UDP (first 12): " + udp.sorted(by: { $0.port < $1.port }).prefix(12).map { "\(procName($0.pid) ?? "?"):\($0.port)/udp\($0.family)" }.joined(separator: ", "))

    // Compare with lsof
    if let l = run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"]) {
        var lsofSet = Set<String>()
        for line in l.out.split(separator: "\n").dropFirst() {
            let c = line.split(separator: " ", omittingEmptySubsequences: true)
            // COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME (LISTEN)
            guard c.count >= 9, let pid = Int32(c[1]) else { continue }
            let name = c[8]
            if let colon = name.lastIndex(of: ":"), let port = UInt16(name[name.index(after: colon)...]) { lsofSet.insert("\(pid):\(port)") }
        }
        let ours = Set(tcp.map { "\($0.pid):\($0.port)" })
        print("lsof -nP -iTCP -sTCP:LISTEN: \(lsofSet.count) distinct pid:port, took \(f(l.wallMs, 0)) ms (exit \(l.status))")
        print("  in both: \(ours.intersection(lsofSet).count); only ours: \(ours.subtracting(lsofSet).sorted()); only lsof: \(lsofSet.subtracting(ours).sorted())")
    } else { unavailable("lsof comparison", "/usr/sbin/lsof not runnable") }

    let t = measure(runs: 20) {
        var c = (fds: 0, sockets: 0)
        for pid in pids { _ = sockets(of: pid, fdBuffer: &fdBuf, counters: &c) }
    }
    print("cost full scan over \(pids.count) pids: \(t)")
}
