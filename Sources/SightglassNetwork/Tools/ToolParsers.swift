import Foundation

/// Parsers for the system tools Sightglass checks itself against. They read the tools' text exactly
/// as macOS 27 prints it; each has a recorded fixture in the tests.
public enum ToolParsers {
    /// `netstat -ib`: received and sent bytes per interface, from each interface's link-level row.
    public static func netstatInterfaceBytes(_ text: String) -> [String: (rx: UInt64, tx: UInt64)] {
        var out: [String: (UInt64, UInt64)] = [:]
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard f.count >= 9, f[2].hasPrefix("<Link#"), out[f[0]] == nil else { continue }
            // From the right: Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll.
            let n = f.count
            guard let rx = UInt64(f[n - 5]), let tx = UInt64(f[n - 2]) else { continue }
            out[f[0]] = (rx, tx)
        }
        return out
    }

    /// One process row of `nettop -P -x` CSV output.
    public struct NettopRow: Sendable, Equatable {
        public var name: String
        public var pid: Int32
        public var bytesIn: UInt64
        public var bytesOut: UInt64
    }

    /// `nettop -P -L <n> -x [-n]` CSV: one array of rows per sample. Each sample starts with the header line.
    public static func nettopSamples(_ text: String) -> [[NettopRow]] {
        var samples: [[NettopRow]] = []
        var current: [NettopRow]?
        var inColumn = 4, outColumn = 5, nameColumn = 1
        for line in text.split(whereSeparator: \.isNewline) {
            let cells = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if cells.contains("bytes_in") {
                if let current { samples.append(current) }
                current = []
                inColumn = cells.firstIndex(of: "bytes_in") ?? 4
                outColumn = cells.firstIndex(of: "bytes_out") ?? 5
                // Through a pseudo-terminal the header can carry a stray control prefix ("^Dtime").
                nameColumn = cells.first?.hasSuffix("time") == true ? 1 : 0
                continue
            }
            guard current != nil, cells.count > max(inColumn, outColumn) else { continue }
            let label = cells[nameColumn]
            guard let dot = label.lastIndex(of: "."), let pid = Int32(label[label.index(after: dot)...]),
                  let bytesIn = UInt64(cells[inColumn]), let bytesOut = UInt64(cells[outColumn]) else { continue }
            current?.append(NettopRow(name: String(label[..<dot]), pid: pid, bytesIn: bytesIn, bytesOut: bytesOut))
        }
        if let current { samples.append(current) }
        return samples
    }

    /// `ping` output: each reply's round trip in seconds, in order, plus sent and received counts.
    public static func ping(_ text: String) -> (roundTrips: [Double], transmitted: Int?, received: Int?) {
        var rtts: [Double] = []
        var transmitted: Int?
        var received: Int?
        for line in text.split(whereSeparator: \.isNewline) {
            if let range = line.range(of: "time=") {
                let rest = line[range.upperBound...].split(separator: " ").first.map(String.init) ?? ""
                if let ms = Double(rest) { rtts.append(ms / 1000) }
            } else if line.contains("packets transmitted") {
                let numbers = line.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Int($0) }
                if numbers.count >= 2 { transmitted = numbers[0]; received = numbers[1] }
            }
        }
        return (rtts, transmitted, received)
    }

    /// `route -n get <dest>`: gateway and interface.
    public static func routeGet(_ text: String) -> (gateway: String?, interface: String?) {
        var gateway: String?
        var interface: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            if parts[0] == "gateway" { gateway = parts[1] }
            if parts[0] == "interface" { interface = parts[1] }
        }
        return (gateway, interface)
    }

    /// One resolver from `scutil --dns`.
    public struct Resolver: Sendable, Equatable {
        public var nameservers: [String] = []
        public var domain: String?
        public var interfaceIndex: Int?
        public var flags: String?
    }

    /// `scutil --dns`: the resolvers in the first ("DNS configuration") section.
    public static func scutilDNS(_ text: String) -> [Resolver] {
        var resolvers: [Resolver] = []
        var current: Resolver?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("DNS configuration (for scoped queries)") { break }
            if line.hasPrefix("resolver #") {
                if let current { resolvers.append(current) }
                current = Resolver()
                continue
            }
            guard current != nil else { continue }
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            if parts[0].hasPrefix("nameserver[") { current?.nameservers.append(parts[1]) }
            if parts[0] == "domain" { current?.domain = parts[1] }
            if parts[0] == "if_index" { current?.interfaceIndex = Int(parts[1].split(separator: " ").first ?? "") }
            if parts[0] == "flags" { current?.flags = parts[1] }
        }
        if let current { resolvers.append(current) }
        return resolvers
    }

    /// `scutil --nwi`: the primary IPv4 interface (first listed) and every interface in the list.
    public static func scutilNWI(_ text: String) -> (primaryIPv4: String?, interfaces: [String]) {
        var primary: String?
        var interfaces: [String] = []
        var inIPv4 = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("IPv4 network interface information") { inIPv4 = true; continue }
            if line.hasPrefix("IPv6 network interface information") { inIPv4 = false; continue }
            if line.hasPrefix("Network interfaces:") {
                interfaces = line.dropFirst("Network interfaces:".count).split(separator: " ").map(String.init)
                continue
            }
            if inIPv4, primary == nil, line.contains(" : flags"), let name = line.split(separator: " ").first {
                primary = String(name)
            }
        }
        return (primary, interfaces)
    }

    /// One interface from `ifconfig`.
    public struct IfconfigInterface: Sendable, Equatable {
        public var name: String
        public var flags: [String]
        public var addresses: [String]
        public var isPointToPoint: Bool { flags.contains("POINTOPOINT") }
        public var isUp: Bool { flags.contains("UP") }
    }

    /// `ifconfig` (no arguments): names, flags and inet/inet6 addresses.
    public static func ifconfig(_ text: String) -> [IfconfigInterface] {
        var out: [IfconfigInterface] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if !line.hasPrefix("\t") && !line.hasPrefix(" "), let colon = line.firstIndex(of: ":") {
                let name = String(line[..<colon])
                var flags: [String] = []
                if let open = line.firstIndex(of: "<"), let close = line.firstIndex(of: ">"), open < close {
                    flags = line[line.index(after: open)..<close].split(separator: ",").map(String.init)
                }
                out.append(IfconfigInterface(name: name, flags: flags, addresses: []))
                continue
            }
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if f.count >= 2, f[0] == "inet" || f[0] == "inet6", !out.isEmpty {
                let address = f[1].split(separator: "%").first.map(String.init) ?? String(f[1])
                out[out.count - 1].addresses.append(address)
            }
        }
        return out
    }
}
