import Foundation
import Synchronization
import SystemConfiguration

/// Interface byte counters from the interface MIB (`IFMIB_IFDATA`).
///
/// On macOS 27 the two better-known routes, `getifaddrs` and `NET_RT_IFLIST2`,
/// return counters truncated to 32 bits and rounded down to a multiple of 1024.
/// The MIB route returns the exact 64-bit values and is also the cheapest.
public final class SystemNetworkSource: NetworkRouteSource {
    private struct Names: Sendable {
        var display: [String: String] = [:]
        var primary: String?
        var router: String?
        var dns: [String] = []
        var namesReadAt: UInt64 = 0
        var primaryReadAt: UInt64 = 0
    }

    private let names = Mutex(Names())
    /// Port names change only when hardware is added (2.9 ms to read); the default route
    /// changes with a network switch and is re-read every 10 s from one long-lived store.
    private static let namesMaxAge: UInt64 = 300_000_000_000
    private static let primaryMaxAge: UInt64 = 10_000_000_000
    private let store = StoreBox()

    /// The SystemConfiguration store, created once. Safe to share: it is only read.
    private final class StoreBox: @unchecked Sendable {
        let store = SCDynamicStoreCreate(nil, "sightglass" as CFString, nil, nil)
    }

    public init() {}

    public func readInterfaces() throws -> [InterfaceCounters] {
        var countMIB: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT]
        var count: Int32 = 0
        var length = MemoryLayout<Int32>.size
        guard sysctl(&countMIB, UInt32(countMIB.count), &count, &length, nil, 0) == 0, count > 0 else {
            throw SourceError("macOS did not return the list of network interfaces")
        }

        let (display, primary) = currentNames()
        var interfaces: [InterfaceCounters] = []
        interfaces.reserveCapacity(Int(count))
        for index in 1...count {
            var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL]
            var data = ifmibdata()
            var size = MemoryLayout<ifmibdata>.size
            // An index can be missing after an interface went away; skip it.
            guard sysctl(&mib, UInt32(mib.count), &data, &size, nil, 0) == 0 else { continue }
            let name = withUnsafeBytes(of: data.ifmd_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard !name.isEmpty else { continue }
            let flags = Int32(data.ifmd_flags & 0xffff)
            let kind = Self.kind(name: name, flags: flags, type: Int32(data.ifmd_data.ifi_type), isHardwarePort: display[name] != nil)
            interfaces.append(InterfaceCounters(
                name: name, displayName: display[name] ?? name, kind: kind, isPrimary: name == primary,
                receivedBytes: data.ifmd_data.ifi_ibytes, sentBytes: data.ifmd_data.ifi_obytes))
        }
        return interfaces
    }

    static func kind(name: String, flags: Int32, type: Int32, isHardwarePort: Bool) -> InterfaceKind {
        if flags & IFF_LOOPBACK != 0 || type == IFT_LOOP { return .loopback }
        if flags & IFF_POINTOPOINT != 0 || name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") { return .tunnel }
        if type == IFT_CELLULAR { return .physical }
        // Ethernet-type interfaces include internal links (awdl0, llw0, anpi0, ap1); only real
        // ports are named en*, and the bridge carries traffic already counted on its members.
        if type == IFT_ETHER, name.hasPrefix("en") { return .physical }
        _ = isHardwarePort
        return .other
    }

    private func currentNames() -> (display: [String: String], primary: String?) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return names.withLock { cache in
            if cache.namesReadAt == 0 || now - cache.namesReadAt > Self.namesMaxAge {
                cache.display = Self.readDisplayNames()
                cache.namesReadAt = now
            }
            if cache.primaryReadAt == 0 || now - cache.primaryReadAt > Self.primaryMaxAge {
                let route = Self.readRoute(store.store)
                cache.primary = route.interface
                cache.router = route.router
                cache.dns = route.dns
                cache.primaryReadAt = now
            }
            return (cache.display, cache.primary)
        }
    }

    /// "en0" -> "Wi-Fi". About 3 ms, which is why it is cached.
    static func readDisplayNames() -> [String: String] {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var names: [String: String] = [:]
        for interface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String?,
                  let display = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? else { continue }
            names[bsd] = display
        }
        return names
    }

    /// The router and DNS servers the default route uses, from the same cache as the primary interface.
    public func routeDetails() -> (router: String?, dns: [String]) { // NetworkRouteSource
        names.withLock { ($0.router, $0.dns) }
    }

    /// The interface and router the default route uses, and the DNS servers. Nil when offline.
    static func readRoute(_ store: SCDynamicStore?) -> (interface: String?, router: String?, dns: [String]) {
        guard let store else { return (nil, nil, []) }
        let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let dns = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any]
        return (global?["PrimaryInterface"] as? String, global?["Router"] as? String,
                (dns?["ServerAddresses"] as? [String]) ?? [])
    }
}
