import Foundation
import SightglassHelperKit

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

    /// True when only this Mac can reach it: every address is a loopback address. A row with
    /// no address is not known to be local.
    public var isLocalOnly: Bool { !addresses.isEmpty && addresses.allSatisfy(Self.isLoopback) }

    /// 127.0.0.0/8, ::1, and the IPv4 loopback as a dual-stack socket reports it ("::ffff:127.0.0.1").
    static func isLoopback(_ address: String) -> Bool {
        address == "::1" || address.hasPrefix("127.") || address.hasPrefix("::ffff:127.")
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

/// Walks each readable process's file descriptors and keeps the listening sockets. When the
/// optional privileged helper answers, the sockets of other accounts' and root's processes are
/// added, so every open port has an owner; without it they are not visible.
public struct SystemPortSource: PortSource {
    public typealias Fetch = @Sendable (HelperRequest) -> HelperResponse?
    private let fetch: Fetch

    public init(fetch: @escaping Fetch = { HelperClient.send($0, timeout: 0.5) }) { self.fetch = fetch }

    public func listeningPorts(includeUDP: Bool = false) -> [ListeningPort] {
        Self.ports(own: ListeningSocketReader.sockets(includeUDP: includeUDP), others: helperSockets(includeUDP: includeUDP))
    }

    /// The helper's answer, or nil when it is not installed (its socket is missing, which fails at
    /// once), does not answer or refuses.
    func helperSockets(includeUDP: Bool) -> [HelperListeningSocket]? {
        guard let response = fetch(HelperRequest(id: 1, operation: .otherListeningPorts, callerUID: getuid(), includeUDP: includeUDP)),
              response.error == nil else { return nil }
        return response.sockets
    }

    /// Own sockets plus the helper's for processes not already read.
    static func ports(own: [HelperListeningSocket], others: [HelperListeningSocket]?) -> [ListeningPort] {
        let seen = Set(own.map(\.pid))
        let all = own + (others ?? []).filter { !seen.contains($0.pid) }
        return ListeningPort.grouped(all.map { ($0.port, $0.proto, $0.address, $0.pid, $0.name) })
    }
}
