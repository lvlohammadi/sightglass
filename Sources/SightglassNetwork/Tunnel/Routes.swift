import Darwin
import Foundation

/// One routing table entry.
public struct Route: Sendable, Codable, Equatable {
    /// Network or host; nil for the default route.
    public var destination: IPAddress?
    public var prefixLength: Int
    public var family: IPAddress.Family
    /// As `netstat -rn` prints it: an address, "link#14", or a hardware address.
    public var gateway: String
    public var interface: String
    /// Flag letters as `netstat -rn` prints them ("UGScg").
    public var flags: String

    /// Creates a route.
    public init(destination: IPAddress?, prefixLength: Int, family: IPAddress.Family, gateway: String, interface: String, flags: String) {
        self.destination = destination; self.prefixLength = prefixLength; self.family = family
        self.gateway = gateway; self.interface = interface; self.flags = flags
    }

    public var isDefault: Bool { destination == nil || prefixLength == 0 }
    /// Bound to one interface (`I`): used only by sockets scoped to it, not by ordinary traffic.
    public var isInterfaceScoped: Bool { flags.contains("I") }
    public var isUp: Bool { flags.contains("U") }

    /// True when `address` falls inside this route.
    public func matches(_ address: IPAddress) -> Bool {
        guard address.family == family else { return false }
        guard let destination else { return true }
        return address.isInside(destination, prefixLength: prefixLength)
    }
}

/// The route the kernel picks for one destination.
public struct RouteLookup: Sendable, Codable, Equatable {
    public var destination: IPAddress
    public var interface: String
    public var gateway: String?
    /// The interface is point-to-point (a tunnel).
    public var isTunnel: Bool
}

/// Reading and searching the routing table.
public enum RouteTable {
    /// The best route for `address` among `routes`: longest prefix, ignoring interface-scoped and
    /// down routes, as ordinary (unscoped) traffic is routed.
    public static func bestRoute(for address: IPAddress, in routes: [Route]) -> Route? {
        var best: Route?
        for r in routes where r.isUp && !r.isInterfaceScoped && r.matches(address) {
            if best == nil || r.prefixLength > best!.prefixLength { best = r }
        }
        return best
    }

    /// Parses `netstat -rn` output (both families, any order). Lines that are not routes are skipped.
    public static func parseNetstat(_ text: String) -> [Route] {
        var routes: [Route] = []
        var family: IPAddress.Family = .v4
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Internet6") { family = .v6; continue }
            if line.hasPrefix("Internet") { family = .v4; continue }
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard f.count >= 4, f[0] != "Destination" else { continue }
            guard let (destination, prefix) = parseDestination(f[0], family: family) else { continue }
            routes.append(Route(destination: destination, prefixLength: prefix, family: family, gateway: f[1], interface: f[3], flags: f[2]))
        }
        return routes
    }

    /// netstat's destination column: "default", "127", "169.254", "2/7", "128.0/1", "fe80::%en0/64".
    static func parseDestination(_ text: String, family: IPAddress.Family) -> (IPAddress?, Int)? {
        if text == "default" { return (nil, 0) }
        let parts = text.split(separator: "/", maxSplits: 1).map(String.init)
        var host = parts[0]
        if let percent = host.firstIndex(of: "%") { host = String(host[..<percent]) }
        let explicit = parts.count == 2 ? Int(parts[1]) : nil
        switch family {
        case .v4:
            let octets = host.split(separator: ".", omittingEmptySubsequences: false)
            guard (1...4).contains(octets.count), octets.allSatisfy({ UInt8($0) != nil }) else { return nil }
            let padded = octets.map(String.init) + Array(repeating: "0", count: 4 - octets.count)
            guard let address = IPAddress(padded.joined(separator: ".")) else { return nil }
            return (address, explicit ?? octets.count * 8)
        case .v6:
            guard let address = IPAddress(host) else { return nil }
            return (address, explicit ?? 128)
        }
    }

    /// The live routing table, from `sysctl NET_RT_DUMP`.
    public static func current() -> [Route] {
        var routes: [Route] = []
        for (af, family) in [(AF_INET, IPAddress.Family.v4), (AF_INET6, IPAddress.Family.v6)] {
            var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, af, NET_RT_DUMP, 0]
            var size = 0
            guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { continue }
            size += size / 4
            var buffer = [UInt8](repeating: 0, count: size)
            guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0 else { continue }
            routes.append(contentsOf: parseDump(Array(buffer[0..<size]), family: family))
        }
        return routes
    }

    static func parseDump(_ buffer: [UInt8], family: IPAddress.Family) -> [Route] {
        var routes: [Route] = []
        var offset = 0
        let headerSize = MemoryLayout<rt_msghdr>.size
        while offset + headerSize <= buffer.count {
            let header: rt_msghdr = buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: rt_msghdr.self) }
            let length = Int(header.rtm_msglen)
            guard length > 0, offset + length <= buffer.count else { break }
            let addrs = Array(buffer[(offset + headerSize)..<(offset + length)])
            let sockaddrs = splitSockaddrs(addrs, mask: header.rtm_addrs)
            let flags = Int32(header.rtm_flags)
            var destination = sockaddrs[Int(RTAX_DST)].flatMap { FlowEndpoint(sockaddr: $0)?.address }
            var prefix = family == .v4 ? 32 : 128
            if flags & RTF_HOST == 0 {
                prefix = sockaddrs[Int(RTAX_NETMASK)].map { netmaskLength($0, family: family) } ?? 0
            }
            if prefix == 0, destination?.isUnspecified ?? true { destination = nil }
            let gateway = sockaddrs[Int(RTAX_GATEWAY)].map(describeGateway) ?? ""
            var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
            let interface = if_indextoname(UInt32(header.rtm_index), &name) != nil
                ? String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : "?"
            routes.append(Route(destination: destination, prefixLength: prefix, family: family, gateway: gateway,
                                interface: interface, flags: flagLetters(flags)))
            offset += length
        }
        return routes
    }

    /// Socket addresses follow the header in RTA bit order, each padded to 4 bytes.
    static func splitSockaddrs(_ bytes: [UInt8], mask: Int32) -> [[UInt8]?] {
        var out = [[UInt8]?](repeating: nil, count: Int(RTAX_MAX))
        var offset = 0
        for i in 0..<Int(RTAX_MAX) where mask & (1 << i) != 0 {
            guard offset < bytes.count else { break }
            let length = Int(bytes[offset])
            let padded = length == 0 ? 4 : 1 + ((length - 1) | 3)
            out[i] = Array(bytes[offset..<min(bytes.count, offset + max(length, 2))])
            offset += padded
        }
        return out
    }

    /// Prefix length from a (possibly shortened) netmask sockaddr.
    static func netmaskLength(_ sa: [UInt8], family: IPAddress.Family) -> Int {
        let start = family == .v4 ? 4 : 8
        let total = family == .v4 ? 4 : 16
        var bits = 0
        for i in 0..<total {
            let index = start + i
            let byte: UInt8 = index < sa.count && index < Int(sa[0]) ? sa[index] : 0
            bits += byte.nonzeroBitCount
        }
        return bits
    }

    static func describeGateway(_ sa: [UInt8]) -> String {
        guard sa.count >= 2 else { return "" }
        if Int32(sa[1]) == AF_LINK, sa.count >= 8 {
            let index = UInt16(sa[2]) | UInt16(sa[3]) << 8
            let nameLength = Int(sa[5]), addressLength = Int(sa[6])
            if addressLength == 6, sa.count >= 8 + nameLength + 6 {
                return sa[(8 + nameLength)..<(8 + nameLength + 6)].map { String($0, radix: 16) }.joined(separator: ":")
            }
            return "link#\(index)"
        }
        return FlowEndpoint(sockaddr: sa)?.address?.description ?? ""
    }

    static func flagLetters(_ flags: Int32) -> String {
        let table: [(Int32, Character)] = [
            (RTF_UP, "U"), (RTF_GATEWAY, "G"), (RTF_HOST, "H"), (RTF_REJECT, "R"), (RTF_DYNAMIC, "D"),
            (RTF_MODIFIED, "M"), (RTF_CLONING, "C"), (RTF_PRCLONING, "c"), (RTF_LLINFO, "L"), (RTF_STATIC, "S"),
            (RTF_BLACKHOLE, "B"), (RTF_WASCLONED, "W"), (RTF_IFSCOPE, "I"), (RTF_IFREF, "i"), (RTF_PROXY, "Y"),
            (RTF_ROUTER, "r"), (RTF_GLOBAL, "g"),
        ]
        return String(table.filter { flags & $0.0 != 0 }.map(\.1))
    }

    /// Asks the kernel which route it would use for `address` (`RTM_GET`, as `route -n get` does).
    public static func lookup(_ address: IPAddress) -> RouteLookup? {
        let fd = socket(PF_ROUTE, SOCK_RAW, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let headerSize = MemoryLayout<rt_msghdr>.size
        var dst: [UInt8]
        if address.family == .v4 {
            dst = [16, UInt8(AF_INET), 0, 0] + address.bytes + [UInt8](repeating: 0, count: 8)
        } else {
            dst = [28, UInt8(AF_INET6), 0, 0, 0, 0, 0, 0] + address.bytes + [0, 0, 0, 0]
        }
        // An empty link-layer sockaddr asks for the interface (RTA_IFP).
        let ifp: [UInt8] = [UInt8(MemoryLayout<sockaddr_dl>.size), UInt8(AF_LINK)] + [UInt8](repeating: 0, count: MemoryLayout<sockaddr_dl>.size - 2)
        let ifpPadded = ifp + [UInt8](repeating: 0, count: (4 - ifp.count % 4) % 4)
        let seq = Int32.random(in: 1...Int32.max)
        var header = rt_msghdr()
        header.rtm_msglen = UInt16(headerSize + dst.count + ifpPadded.count)
        header.rtm_version = UInt8(RTM_VERSION)
        header.rtm_type = UInt8(RTM_GET)
        header.rtm_addrs = RTA_DST | RTA_IFP
        header.rtm_pid = getpid()
        header.rtm_seq = seq
        var message = withUnsafeBytes(of: &header) { Array($0) }
        message += dst + ifpPadded
        guard write(fd, message, message.count) == message.count else { return nil }
        var buffer = [UInt8](repeating: 0, count: 2048)
        for _ in 0..<8 {
            let got = read(fd, &buffer, buffer.count)
            guard got >= headerSize else { return nil }
            let reply: rt_msghdr = buffer.withUnsafeBytes { $0.loadUnaligned(as: rt_msghdr.self) }
            guard reply.rtm_pid == getpid(), reply.rtm_seq == seq else { continue }
            guard reply.rtm_errno == 0 else { return nil }
            let parts = splitSockaddrs(Array(buffer[headerSize..<got]), mask: reply.rtm_addrs)
            var interface: String?
            if let dl = parts[Int(RTAX_IFP)], dl.count >= 8 {
                let nameLength = Int(dl[5])
                if nameLength > 0, dl.count >= 8 + nameLength {
                    interface = String(decoding: dl[8..<(8 + nameLength)], as: UTF8.self)
                }
            }
            if interface == nil {
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                if if_indextoname(UInt32(reply.rtm_index), &name) != nil {
                    interface = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                }
            }
            guard let interface else { return nil }
            let gateway = parts[Int(RTAX_GATEWAY)].map(describeGateway)
            return RouteLookup(destination: address, interface: interface, gateway: gateway,
                               isTunnel: InterfaceFlags.isPointToPoint(interface))
        }
        return nil
    }
}

/// Interface flags read with `getifaddrs` (flags are right there even though the byte counters are not).
public enum InterfaceFlags {
    /// Flags per interface name.
    public static func all() -> [String: UInt32] {
        var out: [String: UInt32] = [:]
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return out }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            out[String(cString: entry.pointee.ifa_name)] = entry.pointee.ifa_flags
            cursor = entry.pointee.ifa_next
        }
        return out
    }

    /// True for an up, point-to-point interface: what tunnels look like.
    public static func isPointToPoint(_ name: String) -> Bool {
        guard let flags = all()[name] else { return false }
        return flags & UInt32(IFF_POINTOPOINT) != 0
    }
}
