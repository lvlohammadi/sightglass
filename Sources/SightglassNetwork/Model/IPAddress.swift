import Darwin
import Foundation

/// An IPv4 or IPv6 address, stored as its network-order bytes.
public struct IPAddress: Hashable, Sendable, Comparable, CustomStringConvertible {
    /// Address family.
    public enum Family: String, Sendable, Codable { case v4, v6 }

    /// IPv4 or IPv6.
    public let family: Family
    /// Four bytes for IPv4, sixteen for IPv6, in network order.
    public let bytes: [UInt8]

    /// Builds an address from raw bytes; nil unless there are exactly 4 or 16.
    public init?(bytes: [UInt8]) {
        switch bytes.count {
        case 4: family = .v4
        case 16: family = .v6
        default: return nil
        }
        self.bytes = bytes
    }

    /// Parses dotted IPv4 or textual IPv6 ("::1", "fe80::1%en0" with the zone dropped).
    public init?(_ text: String) {
        let plain = text.split(separator: "%", maxSplits: 1).first.map(String.init) ?? text
        var v4 = in_addr()
        if inet_pton(AF_INET, plain, &v4) == 1 {
            self.init(bytes: withUnsafeBytes(of: &v4) { Array($0) })
            return
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, plain, &v6) == 1 {
            self.init(bytes: withUnsafeBytes(of: &v6) { Array($0) })
            return
        }
        return nil
    }

    /// Text form, as `inet_ntop` writes it.
    public var description: String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let ok: Bool = bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            return inet_ntop(family == .v4 ? AF_INET : AF_INET6, base, &buffer, socklen_t(buffer.count)) != nil
        }
        guard ok else { return "?" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The embedded IPv4 address of an IPv4-mapped IPv6 address (`::ffff:a.b.c.d`), else self.
    public var unmapped: IPAddress {
        guard family == .v6, bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff,
              let v4 = IPAddress(bytes: Array(bytes[12..<16])) else { return self }
        return v4
    }

    /// True for 0.0.0.0 and ::.
    public var isUnspecified: Bool { bytes.allSatisfy { $0 == 0 } }

    /// What kind of address this is. Facts from the address alone; nothing is looked up.
    public var scope: AddressScope {
        let a = unmapped
        let b = a.bytes
        if a.isUnspecified { return .unspecified }
        switch a.family {
        case .v4:
            switch (b[0], b[1]) {
            case (127, _): return .loopback
            case (10, _), (192, 168): return .privateNetwork
            case (172, 16...31): return .privateNetwork
            case (169, 254): return .linkLocal
            case (100, 64...127): return .sharedCGNAT
            // RFC 2544 benchmarking range; proxy apps hand these out as stand-ins for host names.
            case (198, 18...19): return .benchmarkRange
            case (224...239, _): return .multicast
            case (255, 255) where b[2] == 255 && b[3] == 255: return .broadcast
            default: return .publicInternet
            }
        case .v6:
            if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return .loopback }
            if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return .linkLocal }
            if (b[0] & 0xfe) == 0xfc { return .privateNetwork }
            if b[0] == 0xff { return .multicast }
            return .publicInternet
        }
    }

    public static func < (lhs: IPAddress, rhs: IPAddress) -> Bool {
        if lhs.family != rhs.family { return lhs.family == .v4 }
        return lhs.bytes.lexicographicallyPrecedes(rhs.bytes)
    }

    /// True when the first `prefixLength` bits equal those of `network`.
    public func isInside(_ network: IPAddress, prefixLength: Int) -> Bool {
        guard network.family == family else { return false }
        var remaining = max(0, min(prefixLength, bytes.count * 8))
        var i = 0
        while remaining >= 8 {
            if bytes[i] != network.bytes[i] { return false }
            remaining -= 8; i += 1
        }
        if remaining == 0 { return true }
        let mask = UInt8(truncatingIfNeeded: 0xff << (8 - remaining))
        return bytes[i] & mask == network.bytes[i] & mask
    }
}

extension IPAddress: Codable {
    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let address = IPAddress(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an IP address: \(text)"))
        }
        self = address
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

/// What an address is, judged from its value alone.
public enum AddressScope: String, Sendable, Codable {
    case unspecified, loopback, linkLocal, privateNetwork, sharedCGNAT
    /// 198.18.0.0/15. Proxy and tunnel apps use it for stand-in ("fake IP") addresses.
    case benchmarkRange
    case multicast, broadcast, publicInternet
}

/// An address and port at one end of a flow.
public struct FlowEndpoint: Hashable, Sendable, Codable, CustomStringConvertible {
    /// Nil when the socket is not bound or connected to an address.
    public var address: IPAddress?
    /// Zero when there is no port.
    public var port: UInt16

    /// Creates an endpoint.
    public init(address: IPAddress?, port: UInt16) {
        self.address = address; self.port = port
    }

    /// "1.2.3.4:443", "[2001:db8::1]:443", "*:*" when unbound.
    public var description: String {
        let host: String
        if let address, !address.isUnspecified {
            host = address.family == .v6 ? "[\(address)]" : address.description
        } else {
            host = "*"
        }
        return "\(host):\(port == 0 ? "*" : String(port))"
    }

    /// Decodes a `sockaddr_in` or `sockaddr_in6` as the statistics interface hands it over.
    public init?(sockaddr data: [UInt8]) {
        guard data.count >= 4 else { return nil }
        let family = Int32(data[1])
        let port = UInt16(data[2]) << 8 | UInt16(data[3])
        switch family {
        case AF_INET where data.count >= 8:
            self.init(address: IPAddress(bytes: Array(data[4..<8])), port: port)
        case AF_INET6 where data.count >= 24:
            self.init(address: IPAddress(bytes: Array(data[8..<24]))?.unmapped, port: port)
        case AF_UNSPEC:
            self.init(address: nil, port: port)
        default:
            return nil
        }
    }
}
