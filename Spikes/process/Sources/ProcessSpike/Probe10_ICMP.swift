import Darwin
import Foundation
import SystemConfiguration

/// Default IPv4 gateway from the routing table: sysctl [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_GATEWAY].
func defaultGatewayViaSysctl() -> (gateway: String, interface: String)? {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_GATEWAY]
    var size = 0
    guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 6, &buf, &size, nil, 0) == 0 else { return nil }
    var best: (String, String)?
    buf.withUnsafeBytes { raw in
        var off = 0
        while off + MemoryLayout<rt_msghdr>.size <= size {
            let hdr = raw.loadUnaligned(fromByteOffset: off, as: rt_msghdr.self)
            let msgLen = Int(hdr.rtm_msglen)
            guard msgLen > 0 else { break }
            defer { off += msgLen }
            // sockaddrs follow the header in RTA_* bit order, each padded to a multiple of 4 bytes.
            var p = off + MemoryLayout<rt_msghdr>.size
            var dst: in_addr?, gw: in_addr?
            for bit in 0..<Int(RTAX_MAX) where hdr.rtm_addrs & (1 << Int32(bit)) != 0 {
                guard p < off + msgLen else { break }
                let saLen = Int(raw[p]), family = raw[p + 1]
                if family == UInt8(AF_INET), saLen >= MemoryLayout<sockaddr_in>.size || saLen >= 8 {
                    let sin = raw.loadUnaligned(fromByteOffset: p, as: sockaddr_in.self)
                    if bit == Int(RTAX_DST) { dst = sin.sin_addr }
                    if bit == Int(RTAX_GATEWAY) { gw = sin.sin_addr }
                }
                p += saLen == 0 ? 4 : (1 + ((saLen - 1) | 3))
            }
            // default route = destination 0.0.0.0, a real gateway, not interface-scoped
            if let dst, dst.s_addr == 0, let gw, hdr.rtm_flags & RTF_GATEWAY != 0, hdr.rtm_flags & RTF_IFSCOPE == 0, best == nil {
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                if_indextoname(UInt32(hdr.rtm_index), &name)
                best = (String(cString: inet_ntoa(gw)), String(decoding: name.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
        }
    }
    return best
}

/// Default IPv4 gateway from configd: key State:/Network/Global/IPv4 -> Router, PrimaryInterface.
func defaultGatewayViaSCDynamicStore() -> (gateway: String, interface: String)? {
    guard let v = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
          let router = v["Router"] as? String else { return nil }
    return (router, v["PrimaryInterface"] as? String ?? "?")
}

private func checksum(_ bytes: [UInt8]) -> UInt16 {
    var sum: UInt32 = 0
    var i = 0
    while i + 1 < bytes.count { sum += UInt32(bytes[i]) << 8 | UInt32(bytes[i + 1]); i += 2 }
    if i < bytes.count { sum += UInt32(bytes[i]) << 8 }
    while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
    return ~UInt16(truncatingIfNeeded: sum)
}

enum PingResult { case reply(ms: Double, ttl: UInt8, bytes: Int), timeout, error(String) }

/// One ICMP echo over an unprivileged datagram ICMP socket.
func icmpEcho(fd: Int32, to host: String, sequence: UInt16, identifier: UInt16) -> PingResult {
    var dst = sockaddr_in()
    dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    dst.sin_family = sa_family_t(AF_INET)
    guard inet_pton(AF_INET, host, &dst.sin_addr) == 1 else { return .error("bad address") }

    // type 8 (echo request), code 0, checksum, identifier, sequence (all big-endian) + 56 payload bytes
    var pkt = [UInt8](repeating: 0, count: 8 + 56)
    pkt[0] = 8
    pkt[4] = UInt8(identifier >> 8); pkt[5] = UInt8(identifier & 0xff)
    pkt[6] = UInt8(sequence >> 8); pkt[7] = UInt8(sequence & 0xff)
    for i in 8..<pkt.count { pkt[i] = UInt8(truncatingIfNeeded: i) }
    let ck = checksum(pkt)
    pkt[2] = UInt8(ck >> 8); pkt[3] = UInt8(ck & 0xff)

    let clock = ContinuousClock()
    let start = clock.now
    let sent = withUnsafePointer(to: &dst) { p in
        p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            sendto(fd, pkt, pkt.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard sent == pkt.count else { return .error("sendto: \(errnoString())") }

    var buf = [UInt8](repeating: 0, count: 1500)
    while true {
        let n = recv(fd, &buf, buf.count, 0)
        let elapsed = ms(clock.now - start)
        if n < 0 { return errno == EAGAIN || errno == EWOULDBLOCK ? .timeout : .error("recv: \(errnoString())") }
        // macOS hands back the IPv4 header in front of the ICMP message on SOCK_DGRAM ICMP sockets.
        var off = 0
        var ttl: UInt8 = 0
        if n >= 20, buf[0] >> 4 == 4 { off = Int(buf[0] & 0x0f) * 4; ttl = buf[8] }
        guard n >= off + 8 else { continue }
        let type = buf[off], id = UInt16(buf[off + 4]) << 8 | UInt16(buf[off + 5]), seq = UInt16(buf[off + 6]) << 8 | UInt16(buf[off + 7])
        if type == 0, id == identifier, seq == sequence { return .reply(ms: elapsed, ttl: ttl, bytes: n - off) }
        if elapsed > 2000 { return .timeout }
        // anything else (other replies, unreachable): keep reading until timeout
    }
}

/// 10. Unprivileged ICMP echo + default gateway discovery.
func probeICMP() {
    header("10. Unprivileged ICMP (socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP))")
    let viaSysctl = defaultGatewayViaSysctl()
    let viaSC = defaultGatewayViaSCDynamicStore()
    print("default gateway via sysctl NET_RT_FLAGS/RTF_GATEWAY: \(viaSysctl.map { "\($0.gateway) on \($0.interface)" } ?? "not found")")
    print("default gateway via SCDynamicStore State:/Network/Global/IPv4: \(viaSC.map { "\($0.gateway) on \($0.interface)" } ?? "not found")")
    let t1 = measure(runs: 20) { _ = defaultGatewayViaSysctl() }
    let t2 = measure(runs: 20) { _ = defaultGatewayViaSCDynamicStore() }
    print("  cost sysctl route dump: \(t1)")
    print("  cost SCDynamicStoreCopyValue: \(t2)")

    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
    guard fd >= 0 else { unavailable("ICMP datagram socket", errnoString()); return }
    defer { close(fd) }
    var tv = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    print("socket() ok without privileges (fd \(fd), euid \(geteuid()))")

    let ident = UInt16(truncatingIfNeeded: getpid())
    var targets: [(String, String)] = []
    if let gw = viaSysctl?.gateway ?? viaSC?.gateway { targets.append(("default gateway", gw)) }
    targets.append(("1.1.1.1", "1.1.1.1"))
    for (label, host) in targets {
        var rtts: [Double] = []
        var notes: [String] = []
        for seq in 0..<3 {
            switch icmpEcho(fd: fd, to: host, sequence: UInt16(seq), identifier: ident) {
            case .reply(let m, let ttl, let bytes): rtts.append(m); notes.append("seq \(seq): \(f(m, 2)) ms ttl \(ttl) \(bytes) B")
            case .timeout: notes.append("seq \(seq): timeout (2 s)")
            case .error(let e): notes.append("seq \(seq): error \(e)")
            }
            sleepMs(200)
        }
        let avg = rtts.isEmpty ? "n/a" : f(rtts.reduce(0, +) / Double(rtts.count), 2) + " ms"
        print("  \(label) \(host): \(rtts.count)/3 replies, avg \(avg) | \(notes.joined(separator: "; "))")
        if rtts.isEmpty { unavailable("ICMP echo to \(label)", "no reply within 2 s (host may drop ICMP, or a VPN/filter is in the path)") }
    }
}
