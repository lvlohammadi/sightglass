import Foundation
import SystemConfiguration

struct InterfaceCounters {
    var name: String
    var index: Int
    var flags: Int32
    var type: UInt8
    var rxBytes: UInt64
    var txBytes: UInt64
    var rxPackets: UInt64
    var txPackets: UInt64
    var baudrate: UInt64

    var isUp: Bool { flags & IFF_UP != 0 }
    var isRunning: Bool { flags & IFF_RUNNING != 0 }
    var isLoopback: Bool { flags & IFF_LOOPBACK != 0 }
    var isPointToPoint: Bool { flags & IFF_POINTOPOINT != 0 }
}

/// 32-bit counters: getifaddrs → AF_LINK → `if_data`. Wraps at 4 GiB.
func readInterfaces32() -> [InterfaceCounters] {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0 else { return [] }
    defer { freeifaddrs(head) }
    var out: [InterfaceCounters] = []
    var cur = head
    while let ifa = cur {
        defer { cur = ifa.pointee.ifa_next }
        guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
              let raw = ifa.pointee.ifa_data else { continue }
        let d = raw.assumingMemoryBound(to: if_data.self).pointee
        let name = String(cString: ifa.pointee.ifa_name)
        out.append(InterfaceCounters(
            name: name, index: Int(if_nametoindex(name)), flags: Int32(bitPattern: ifa.pointee.ifa_flags),
            type: d.ifi_type, rxBytes: UInt64(d.ifi_ibytes), txBytes: UInt64(d.ifi_obytes),
            rxPackets: UInt64(d.ifi_ipackets), txPackets: UInt64(d.ifi_opackets), baudrate: UInt64(d.ifi_baudrate)))
    }
    return out
}

/// 64-bit counters: sysctl NET_RT_IFLIST2 → `if_msghdr2.ifm_data` (`if_data64`).
/// `buffer` is reused between calls so a steady-state sample does not allocate.
func readInterfaces64(buffer: inout [UInt8], resolveNames: Bool = true) -> [InterfaceCounters] {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
    var needed = 0
    guard sysctl(&mib, UInt32(mib.count), nil, &needed, nil, 0) == 0 else { return [] }
    if buffer.count < needed { buffer = [UInt8](repeating: 0, count: needed + 1024) }
    var len = buffer.count
    guard sysctl(&mib, UInt32(mib.count), &buffer, &len, nil, 0) == 0 else { return [] }
    var out: [InterfaceCounters] = []
    buffer.withUnsafeBytes { raw in
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= len {
            let hdr = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
            guard hdr.ifm_msglen > 0 else { break }
            if Int32(hdr.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= len {
                let m = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var name = ""
                if resolveNames {
                    // A sockaddr_dl follows the header; sdl_data holds the name (sdl_nlen bytes).
                    let sdlOffset = offset + MemoryLayout<if_msghdr2>.size
                    if sdlOffset + 8 <= len {
                        let nlen = Int(raw[sdlOffset + 5])
                        if sdlOffset + 8 + nlen <= len {
                            name = String(decoding: raw[(sdlOffset + 8)..<(sdlOffset + 8 + nlen)], as: UTF8.self)
                        }
                    }
                }
                out.append(InterfaceCounters(
                    name: name, index: Int(m.ifm_index), flags: m.ifm_flags, type: m.ifm_data.ifi_type,
                    rxBytes: m.ifm_data.ifi_ibytes, txBytes: m.ifm_data.ifi_obytes,
                    rxPackets: m.ifm_data.ifi_ipackets, txPackets: m.ifm_data.ifi_opackets,
                    baudrate: m.ifm_data.ifi_baudrate))
            }
            offset += Int(hdr.ifm_msglen)
        }
    }
    return out
}

/// Third route, and the one to use: sysctl [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, ifindex, IFDATA_GENERAL]
/// → `ifmibdata.ifmd_data` (`if_data64`). Exact, true 64-bit, one interface per call.
func readInterfaceMIB(index: Int) -> InterfaceCounters? {
    var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(index), IFDATA_GENERAL]
    var data = ifmibdata()
    var len = MemoryLayout<ifmibdata>.size
    guard sysctl(&mib, UInt32(mib.count), &data, &len, nil, 0) == 0 else { return nil }
    let name = withUnsafeBytes(of: data.ifmd_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    return InterfaceCounters(
        name: name, index: index, flags: Int32(data.ifmd_flags & 0xffff), type: data.ifmd_data.ifi_type, // ifmd_flags arrives sign-extended from a short
        rxBytes: data.ifmd_data.ifi_ibytes, txBytes: data.ifmd_data.ifi_obytes,
        rxPackets: data.ifmd_data.ifi_ipackets, txPackets: data.ifmd_data.ifi_opackets, baudrate: data.ifmd_data.ifi_baudrate)
}

/// Number of interfaces (indices run 1...count): sysctl [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT].
func readInterfaceCount() -> Int? {
    var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT]
    var count: Int32 = 0
    var len = MemoryLayout<Int32>.size
    guard sysctl(&mib, UInt32(mib.count), &count, &len, nil, 0) == 0 else { return nil }
    return Int(count)
}

/// `State:/Network/Interface/<bsd>/Link` → Active (cable plugged / Wi-Fi associated).
func readLinkActive(_ bsdNames: [String]) -> [String: Bool] {
    guard let store = SCDynamicStoreCreate(nil, "sightglass-spike" as CFString, nil, nil) else { return [:] }
    var out: [String: Bool] = [:]
    for n in bsdNames {
        if let d = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(n)/Link" as CFString) as? [String: Any] {
            out[n] = (d["Active"] as? Bool) ?? false
        }
    }
    return out
}

func ifTypeName(_ t: UInt8) -> String {
    switch Int32(t) {
    case IFT_ETHER: return "IFT_ETHER(6)"
    case IFT_LOOP: return "IFT_LOOP(24)"
    case IFT_OTHER: return "IFT_OTHER(1)"
    case IFT_GIF: return "IFT_GIF(55)"
    case IFT_STF: return "IFT_STF(57)"
    case IFT_BRIDGE: return "IFT_BRIDGE(209)"
    case IFT_CELLULAR: return "IFT_CELLULAR(255)"
    case IFT_L2VLAN: return "IFT_L2VLAN(135)"
    case IFT_IEEE8023ADLAG: return "IFT_IEEE8023ADLAG(136)"
    case IFT_IEEE1394: return "IFT_IEEE1394(144)"
    case IFT_PPP: return "IFT_PPP(23)"
    default: return "type(\(t))"
    }
}

/// Primary interface (default route) from the dynamic store. nil when offline.
func readPrimaryInterface() -> (interface: String?, service: String?, router: String?) {
    guard let store = SCDynamicStoreCreate(nil, "sightglass-spike" as CFString, nil, nil),
          let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
    else { return (nil, nil, nil) }
    return (dict["PrimaryInterface"] as? String, dict["PrimaryService"] as? String, dict["Router"] as? String)
}

struct HardwarePort {
    let bsdName: String
    let displayName: String
    let type: String
}

/// Hardware ports with user-facing names ("Wi-Fi", "Thunderbolt Bridge" ...).
func readHardwarePorts() -> [HardwarePort] {
    guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [] }
    return all.compactMap { nif in
        guard let bsd = SCNetworkInterfaceGetBSDName(nif) as String? else { return nil }
        return HardwarePort(
            bsdName: bsd,
            displayName: (SCNetworkInterfaceGetLocalizedDisplayName(nif) as String?) ?? "?",
            type: (SCNetworkInterfaceGetInterfaceType(nif) as String?) ?? "?")
    }
}

func probeNetwork() {
    section("3. Network")
    let a32 = readInterfaces32()
    var buf: [UInt8] = []
    let a64 = readInterfaces64(buffer: &buf)
    print("  NET_RT_IFLIST2 buffer size: \(buf.count) bytes, \(a64.count) interfaces; getifaddrs AF_LINK: \(a32.count) interfaces")
    if a64.isEmpty { unavailable("sysctl NET_RT_IFLIST2", errnoString()) }
    if a32.isEmpty { unavailable("getifaddrs AF_LINK", errnoString()) }

    let ports = readHardwarePorts()
    let portByName = Dictionary(ports.map { ($0.bsdName, $0) }, uniquingKeysWith: { a, _ in a })
    let primary = readPrimaryInterface()
    print("  SCDynamicStore State:/Network/Global/IPv4 → PrimaryInterface=\(primary.interface ?? "nil") PrimaryService=\(primary.service == nil ? "nil" : "<uuid present>") Router=\(primary.router == nil ? "nil" : "<present>")")
    print("  SCNetworkInterfaceCopyAll: " + ports.map { "\($0.bsdName)=\"\($0.displayName)\"(\($0.type))" }.joined(separator: ", "))

    let by32 = Dictionary(a32.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    print("  " + pad("name", 9) + pad("idx", 4) + pad("flags up/run/loop/p2p", 23) + pad("type", 19) + pad("rxBytes64", 14) + pad("txBytes64", 14) + pad("rxBytes32", 12) + pad("txBytes32", 12) + pad("rxPkts", 10) + pad("64vs32", 7) + pad("rx%1024", 8) + "port name")
    for i in a64 {
        let o = by32[i.name]
        let differs = o.map { $0.rxBytes != i.rxBytes || $0.txBytes != i.txBytes } ?? false
        let wrapOK = o.map { UInt64(UInt32(truncatingIfNeeded: i.rxBytes)) == $0.rxBytes } ?? false
        let flags = String(format: "0x%04x %d/%d/%d/%d", i.flags, i.isUp ? 1 : 0, i.isRunning ? 1 : 0, i.isLoopback ? 1 : 0, i.isPointToPoint ? 1 : 0)
        print("  " + pad(i.name, 9) + pad("\(i.index)", 4) + pad(flags, 23) + pad(ifTypeName(i.type), 19) + pad("\(i.rxBytes)", 14) + pad("\(i.txBytes)", 14)
              + pad("\(o?.rxBytes ?? 0)", 12) + pad("\(o?.txBytes ?? 0)", 12) + pad("\(i.rxPackets)", 10)
              + pad(differs ? (wrapOK ? "wrap" : "DIFF") : "same", 7) + pad("\(i.rxBytes % 1024)", 8)
              + (portByName[i.name].map { "\"\($0.displayName)\"" } ?? "-"))
    }
    let quantised = a64.filter { $0.rxBytes > 0 }.allSatisfy { $0.rxBytes % 1024 == 0 && $0.txBytes % 1024 == 0 }
    print("  every non-zero byte counter is a multiple of 1024: \(quantised)")

    // Throughput over 1 s for the primary interface.
    if let p = primary.interface, let before = a64.first(where: { $0.name == p }) {
        usleep(1_000_000)
        if let after = readInterfaces64(buffer: &buf).first(where: { $0.name == p }) {
            print("  \(p) over 1 s: rx \(after.rxBytes &- before.rxBytes) B/s, tx \(after.txBytes &- before.txBytes) B/s, baudrate=\(after.baudrate)")
        }
    }

    bench("getifaddrs AF_LINK (32-bit)") { _ = readInterfaces32() }
    bench("sysctl NET_RT_IFLIST2 (64-bit, names)") { _ = readInterfaces64(buffer: &buf) }
    bench("sysctl NET_RT_IFLIST2 (64-bit, no names)") { _ = readInterfaces64(buffer: &buf, resolveNames: false) }
    let links = readLinkActive(ports.map(\.bsdName))
    print("  SCDynamicStore State:/Network/Interface/<bsd>/Link Active: " + ports.map { "\($0.bsdName)=\(links[$0.bsdName].map(String.init) ?? "no key")" }.joined(separator: " "))
    print("  IFMIB_IFCOUNT = \(readInterfaceCount().map(String.init) ?? "UNAVAILABLE")")
    print("  IFMIB_IFDATA per interface (exact 64-bit) vs IFLIST2 (rounded, 32-bit):")
    for i in a64 where i.rxBytes > 0 || i.txBytes > 0 {
        if let m = readInterfaceMIB(index: i.index) {
            print("    " + pad(m.name, 8) + "mib rx=\(m.rxBytes) tx=\(m.txBytes) pkts=\(m.rxPackets) flags=\(String(format: "0x%04x", m.flags)) type=\(m.type) rx%1024=\(m.rxBytes % 1024) | iflist2 rx=\(i.rxBytes) tx=\(i.txBytes)")
        } else {
            unavailable("sysctl IFMIB_IFDATA \(i.name)", errnoString())
        }
    }
    if let lo = a64.first(where: { $0.name == "lo0" }) {
        bench("sysctl IFMIB_IFDATA one interface") { _ = readInterfaceMIB(index: lo.index) }
        let n = readInterfaceCount() ?? 0
        bench("sysctl IFMIB_IFDATA all \(n) interfaces") { for i in 1...max(n, 1) { _ = readInterfaceMIB(index: i) } }
    }
    bench("SCDynamicStore primary interface (new store each call)", iterations: 200) { _ = readPrimaryInterface() }
    bench("SCNetworkInterfaceCopyAll + names", iterations: 200) { _ = readHardwarePorts() }
}
