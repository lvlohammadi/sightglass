import Foundation

/// A socket that accepts connections or datagrams on a local port.
public struct ListeningPort: Sendable, Codable, Hashable, Identifiable {
    public var port: UInt16
    /// "tcp" or "udp".
    public var proto: String
    /// Every address this process listens on for this port: "*" for all interfaces,
    /// "127.0.0.1" or "::1" for this Mac only, or a specific interface address.
    public var addresses: [String]
    public var pid: Int32
    public var processName: String
    /// Filled in by the caller from the attribution, when known.
    public var owner: Owner?

    public var id: String { "\(proto):\(port):\(pid)" }

    /// True when only this Mac can reach it: every address is a loopback address.
    public var isLocalOnly: Bool { addresses.allSatisfy(Self.isLoopback) }

    static func isLoopback(_ address: String) -> Bool {
        address == "::1" || address.hasPrefix("127.")
    }

    public init(port: UInt16, proto: String, addresses: [String], pid: Int32, processName: String, owner: Owner? = nil) {
        self.port = port; self.proto = proto; self.addresses = addresses
        self.pid = pid; self.processName = processName; self.owner = owner
    }

    /// One row per port, protocol and process, from one socket per address. Wildcards
    /// (0.0.0.0, ::) become "*"; the addresses are sorted with "*" first, then IPv4, then IPv6.
    public static func grouped(_ sockets: [(port: UInt16, proto: String, address: String, pid: Int32, name: String)]) -> [ListeningPort] {
        var rows: [String: ListeningPort] = [:]
        for socket in sockets {
            let address = socket.address == "0.0.0.0" || socket.address == "::" ? "*" : socket.address
            let key = "\(socket.proto):\(socket.port):\(socket.pid)"
            var row = rows[key] ?? ListeningPort(port: socket.port, proto: socket.proto, addresses: [], pid: socket.pid, processName: socket.name)
            if !row.addresses.contains(address) { row.addresses.append(address) }
            rows[key] = row
        }
        func rank(_ a: String) -> Int { a == "*" ? 0 : (a.contains(":") ? 2 : 1) }
        return rows.values.map { row in
            var row = row
            row.addresses.sort { rank($0) != rank($1) ? rank($0) < rank($1) : $0 < $1 }
            return row
        }.sorted {
            if $0.port != $1.port { return $0.port < $1.port }
            if $0.proto != $1.proto { return $0.proto < $1.proto }
            return $0.pid < $1.pid
        }
    }
}

public protocol PortSource: Sendable {
    /// TCP listeners, and bound UDP sockets when `includeUDP` is true.
    func listeningPorts(includeUDP: Bool) -> [ListeningPort]
}

/// Walks each readable process's file descriptors and keeps the listening sockets.
/// Ports held by other users' processes are not visible without more privileges.
public struct SystemPortSource: PortSource {
    public init() {}

    public func listeningPorts(includeUDP: Bool = false) -> [ListeningPort] {
        let wanted = Int(proc_listallpids(nil, 0))
        var pids = [pid_t](repeating: 0, count: wanted + 256)
        let listed = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        guard listed > 0 else { return [] }

        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: 1_024)
        let stride = MemoryLayout<proc_fdinfo>.stride
        var found: [(port: UInt16, proto: String, address: String, pid: Int32, name: String)] = []

        for i in 0..<listed where pids[i] > 0 {
            let pid = pids[i]
            let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard needed > 0 else { continue }
            if Int(needed) / stride > fds.count {
                fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 64)
            }
            let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
            guard got > 0 else { continue }

            var name: String?
            var info = socket_fdinfo()
            let infoSize = Int32(MemoryLayout<socket_fdinfo>.size)
            for f in 0..<(Int(got) / stride) where fds[f].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
                guard proc_pidfdinfo(pid, fds[f].proc_fd, PROC_PIDFDSOCKETINFO, &info, infoSize) == infoSize else { continue }
                let socket: in_sockinfo
                let proto: String
                if info.psi.soi_kind == Int32(SOCKINFO_TCP) {
                    let tcp = info.psi.soi_proto.pri_tcp
                    guard tcp.tcpsi_state == TSI_S_LISTEN else { continue }
                    socket = tcp.tcpsi_ini; proto = "tcp"
                } else if includeUDP, info.psi.soi_kind == Int32(SOCKINFO_IN), info.psi.soi_protocol == IPPROTO_UDP {
                    socket = info.psi.soi_proto.pri_in; proto = "udp"
                } else {
                    continue
                }
                // The port sits in network byte order in the low 16 bits of an int.
                let port = UInt16(truncatingIfNeeded: socket.insi_lport).bigEndian
                guard port != 0 else { continue }
                if name == nil { name = Self.processName(pid) }
                found.append((port, proto, Self.address(socket), pid, name ?? "?"))
            }
        }

        return ListeningPort.grouped(found)
    }

    private static func address(_ socket: in_sockinfo) -> String {
        var local = socket.insi_laddr
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let v4 = socket.insi_vflag & UInt8(INI_IPV4) != 0, v6 = socket.insi_vflag & UInt8(INI_IPV6) != 0
        if v4 && !v6 {
            inet_ntop(AF_INET, &local.ina_46.i46a_addr4, &buffer, socklen_t(buffer.count))
        } else {
            inet_ntop(AF_INET6, &local.ina_6, &buffer, socklen_t(buffer.count))
        }
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
