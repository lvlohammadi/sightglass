import Darwin
import Foundation
import SightglassEngine

/// One echo request and what came back.
public struct ProbeResult: Sendable, Codable, Equatable {
    public var target: IPAddress
    public var sentAt: Date
    public var sequence: UInt16
    /// Round-trip time in seconds; nil when no reply arrived in time.
    public var roundTrip: Double?
    /// Time to live of the reply (IPv4 only).
    public var ttl: Int?
    /// Why the probe could not be sent, if it could not.
    public var error: String?

    /// Creates a result.
    public init(target: IPAddress, sentAt: Date, sequence: UInt16, roundTrip: Double?, ttl: Int?, error: String?) {
        self.target = target; self.sentAt = sentAt; self.sequence = sequence
        self.roundTrip = roundTrip; self.ttl = ttl; self.error = error
    }

    /// A reply arrived.
    public var isReply: Bool { roundTrip != nil }

    /// True when nothing could be probed at all (this Mac gives no unprivileged ICMP socket): the
    /// probe says nothing about the link. A request the network would not carry (no route, the
    /// link is down) also has `error`, and is a lost probe.
    public var wasNotProbed: Bool { error?.hasPrefix(ICMPProbe.notAvailable) ?? false }
}

/// Unprivileged ICMP echo through a datagram socket (`SOCK_DGRAM` + `IPPROTO_ICMP`), which macOS
/// allows without root. Blocking; call from a background task.
public final class ICMPProbe: Sendable {
    public let target: IPAddress
    private let identifier: UInt16

    /// How the reason starts when the echo socket could not be opened (see `ProbeResult.wasNotProbed`).
    static let notAvailable = "Unprivileged ICMP is not available"

    /// Creates a probe for one target.
    public init(target: IPAddress) {
        self.target = target
        self.identifier = UInt16(truncatingIfNeeded: getpid() ^ Int32.random(in: 0...0xffff))
    }

    /// The 16-bit ones'-complement checksum over `bytes`.
    public static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count {
            sum += UInt32(bytes[i]) << 8 | UInt32(bytes[i + 1])
            i += 2
        }
        if i < bytes.count { sum += UInt32(bytes[i]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
        return ~UInt16(truncatingIfNeeded: sum)
    }

    /// An echo request: type 8 (v4) or 128 (v6), code 0, checksum, identifier, sequence, 56 payload bytes.
    public static func echoRequest(identifier: UInt16, sequence: UInt16, v6: Bool) -> [UInt8] {
        var packet: [UInt8] = [v6 ? 128 : 8, 0, 0, 0,
                               UInt8(identifier >> 8), UInt8(identifier & 0xff),
                               UInt8(sequence >> 8), UInt8(sequence & 0xff)]
        packet.append(contentsOf: (0..<56).map { UInt8(truncatingIfNeeded: $0) })
        if !v6 {
            // The kernel fills in the ICMPv6 checksum; ICMPv4 needs ours.
            let sum = checksum(packet)
            packet[2] = UInt8(sum >> 8); packet[3] = UInt8(sum & 0xff)
        }
        return packet
    }

    /// Parses a reply. IPv4 datagram sockets deliver the IP header in front; it is skipped.
    /// Returns the TTL (v4) when the packet is an echo reply with this identifier and sequence.
    public static func matchReply(_ packet: [UInt8], identifier: UInt16, sequence: UInt16, v6: Bool) -> (matched: Bool, ttl: Int?) {
        var offset = 0
        var ttl: Int?
        if !v6, let first = packet.first, first >> 4 == 4 {
            offset = Int(first & 0x0f) * 4
            if packet.count > 8 { ttl = Int(packet[8]) }
        }
        guard packet.count >= offset + 8 else { return (false, nil) }
        let type = packet[offset]
        let id = UInt16(packet[offset + 4]) << 8 | UInt16(packet[offset + 5])
        let seq = UInt16(packet[offset + 6]) << 8 | UInt16(packet[offset + 7])
        let isReply = v6 ? type == 129 : type == 0
        return (isReply && seq == sequence && (id == identifier || v6), ttl)
    }

    /// True when a reply that matched may be this probe's, judged by where it came from. An
    /// ICMPv6 reply carries no identifier to compare (the kernel sets it), so any echo reply with
    /// the same sequence would match: it must come from the target. A source that could not be
    /// read rules nothing out.
    static func isFromTarget(source: IPAddress?, target: IPAddress, v6: Bool) -> Bool {
        guard v6, let source else { return true }
        return source == target
    }

    /// Sends one echo request and waits up to `timeout` seconds for its reply.
    public func send(sequence: UInt16, timeout: Double = 2) -> ProbeResult {
        let v6 = target.family == .v6
        let sentAt = Date()
        let fd = socket(v6 ? AF_INET6 : AF_INET, SOCK_DGRAM, v6 ? IPPROTO_ICMPV6 : IPPROTO_ICMP)
        guard fd >= 0 else {
            return ProbeResult(target: target, sentAt: sentAt, sequence: sequence, roundTrip: nil, ttl: nil,
                               error: "\(Self.notAvailable) (\(String(cString: strerror(errno))))")
        }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let packet = Self.echoRequest(identifier: identifier, sequence: sequence, v6: v6)
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let sent: Int = target.bytes.withUnsafeBytes { raw -> Int in
            if v6 {
                var addr = sockaddr_in6()
                addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                addr.sin6_family = sa_family_t(AF_INET6)
                withUnsafeMutableBytes(of: &addr.sin6_addr) { $0.copyMemory(from: raw) }
                return withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                    }
                }
            } else {
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                withUnsafeMutableBytes(of: &addr.sin_addr) { $0.copyMemory(from: raw) }
                return withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
        guard sent == packet.count else {
            return ProbeResult(target: target, sentAt: sentAt, sequence: sequence, roundTrip: nil, ttl: nil,
                               error: "The echo request could not be sent (\(String(cString: strerror(errno))))")
        }
        var buffer = [UInt8](repeating: 0, count: 1500)
        let deadline = start + UInt64(timeout * 1e9)
        while true {
            let nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            guard nowNs < deadline else { break }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let waitMs = Int32(max(1, (deadline - nowNs) / 1_000_000))
            let ready = poll(&pfd, 1, waitMs)
            // A signal ends the wait early; the reply may still come, so wait out the time left.
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { break }
            var from = sockaddr_storage()
            var fromLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let got = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &fromLength)
                }
            }
            guard got > 0 else { break }
            let end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let sender = withUnsafeBytes(of: &from) { Array($0.prefix(Int(fromLength))) }
            let source = FlowEndpoint(sockaddr: sender)?.address
            let match = Self.matchReply(Array(buffer[0..<got]), identifier: identifier, sequence: sequence, v6: v6)
            if match.matched && Self.isFromTarget(source: source, target: target, v6: v6) {
                return ProbeResult(target: target, sentAt: sentAt, sequence: sequence,
                                   roundTrip: Double(end - start) / 1e9, ttl: match.ttl, error: nil)
            }
        }
        return ProbeResult(target: target, sentAt: sentAt, sequence: sequence, roundTrip: nil, ttl: nil, error: nil)
    }
}

/// Time to resolve a host name through the system resolver (`getaddrinfo`). A cached answer
/// comes back in well under a millisecond; that is reported as measured, with the addresses.
public struct DNSTiming: Sendable, Codable, Equatable {
    public var host: String
    public var seconds: Double?
    public var addresses: [IPAddress]
    public var error: String?

    /// Resolves `host` and times it. Blocking.
    public static func measure(_ host: String) -> DNSTiming {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let status = getaddrinfo(host, nil, &hints, &result)
        let elapsed = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9
        defer { if let result { freeaddrinfo(result) } }
        guard status == 0 else {
            return DNSTiming(host: host, seconds: nil, addresses: [], error: String(cString: gai_strerror(status)))
        }
        var addresses: [IPAddress] = []
        var cursor = result
        while let info = cursor {
            if let sa = info.pointee.ai_addr {
                let length = Int(info.pointee.ai_addrlen)
                let raw = [UInt8](UnsafeRawBufferPointer(start: UnsafeRawPointer(sa), count: length))
                if let endpoint = FlowEndpoint(sockaddr: raw), let address = endpoint.address, !addresses.contains(address) {
                    addresses.append(address)
                }
            }
            cursor = info.pointee.ai_next
        }
        return DNSTiming(host: host, seconds: elapsed, addresses: addresses, error: nil)
    }
}
