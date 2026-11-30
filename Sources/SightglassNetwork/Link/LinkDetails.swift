import CoreWLAN
import Darwin
import Foundation
import SightglassEngine
import SystemConfiguration

/// Wi-Fi link details from CoreWLAN.
public struct WiFiDetails: Sendable, Codable, Equatable {
    public var interface: String
    /// Received signal strength, dBm.
    public var rssi: Reading<Int>
    /// Noise floor, dBm.
    public var noise: Reading<Int>
    public var channel: Reading<Int>
    /// "2.4 GHz", "5 GHz", "6 GHz".
    public var band: Reading<String>
    /// Channel width in MHz.
    public var widthMHz: Reading<Int>
    /// Current transmit rate, Mbit/s.
    public var transmitRateMbps: Reading<Double>
    public var security: Reading<String>
    /// The network name. macOS hands it only to apps with Location permission.
    public var networkName: Reading<String>
    public var powerOn: Bool
}

/// One local address.
public struct LocalAddress: Sendable, Codable, Equatable {
    public var interface: String
    public var address: IPAddress
    public var prefixLength: Int
}

/// The link: Wi-Fi or Ethernet details, addresses, router and DNS servers.
public struct LinkDetails: Sendable, Codable, Equatable {
    public var primaryInterface: String?
    public var primaryDisplayName: String?
    public var wifi: WiFiDetails?
    /// Link speed of each up Ethernet-type interface (not Wi-Fi), bit/s, as the driver reports it.
    public var ethernetSpeeds: [String: UInt64]
    /// Link rate of the primary interface, bit/s: CoreWLAN's transmit rate for Wi-Fi, the driver's rate otherwise.
    public var primaryLinkRate: Reading<UInt64>
    public var addresses: [LocalAddress]
    public var routerIPv4: IPAddress?
    public var routerIPv6: IPAddress?
    /// The resolvers ordinary lookups go to (`State:/Network/Global/DNS`).
    public var dnsServers: [IPAddress]
    public var searchDomains: [String]
}

/// Reads link details. Everything here is local; nothing goes on the network.
public enum LinkReader {
    /// The router of the primary IPv4 service.
    public static func currentRouter() -> IPAddress? {
        (globalValue("State:/Network/Global/IPv4")?["Router"] as? String).flatMap(IPAddress.init)
    }

    /// The interface configd calls primary.
    public static func primaryInterface() -> String? {
        globalValue("State:/Network/Global/IPv4")?["PrimaryInterface"] as? String
            ?? globalValue("State:/Network/Global/IPv6")?["PrimaryInterface"] as? String
    }

    static func globalValue(_ key: String) -> [String: Any]? {
        guard let store = SCDynamicStoreCreate(nil, "sightglass" as CFString, nil, nil) else { return nil }
        return SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
    }

    /// Everything at once.
    public static func read() -> LinkDetails {
        let v4 = globalValue("State:/Network/Global/IPv4")
        let v6 = globalValue("State:/Network/Global/IPv6")
        let dns = globalValue("State:/Network/Global/DNS")
        let primary = (v4?["PrimaryInterface"] as? String) ?? (v6?["PrimaryInterface"] as? String)
        let names = displayNames()
        let wifi = readWiFi()
        let rates = linkRates()
        let wifiName = wifi?.interface
        var ethernet: [String: UInt64] = [:]
        let flags = InterfaceFlags.all()
        for (name, rate) in rates where name.hasPrefix("en") && name != wifiName && names[name] != nil
            && (flags[name] ?? 0) & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING) && rate > 0 {
            ethernet[name] = rate
        }
        // For Wi-Fi the driver's ifi_baudrate is stale (359 Mbit/s here while CoreWLAN reported a
        // 1200 Mbit/s transmit rate and a test downloaded 550 Mbit/s), so CoreWLAN's rate is used.
        let primaryRate: Reading<UInt64>
        if let primary, primary == wifiName, let wifi {
            primaryRate = wifi.transmitRateMbps.map { UInt64(($0 * 1e6).rounded()) }
        } else {
            primaryRate = primary.flatMap { rates[$0] }.map { $0 > 0 ? .measured($0) : .unavailable(String(localized: "The driver reports no link rate", bundle: .sightglass)) }
                ?? .unavailable(String(localized: "No primary interface", bundle: .sightglass))
        }
        return LinkDetails(
            primaryInterface: primary, primaryDisplayName: primary.flatMap { names[$0] }, wifi: wifi,
            ethernetSpeeds: ethernet, primaryLinkRate: primaryRate, addresses: localAddresses(),
            routerIPv4: (v4?["Router"] as? String).flatMap(IPAddress.init),
            routerIPv6: (v6?["Router"] as? String).flatMap(IPAddress.init),
            dnsServers: ((dns?["ServerAddresses"] as? [String]) ?? []).compactMap(IPAddress.init),
            searchDomains: (dns?["SearchDomains"] as? [String]) ?? [])
    }

    /// "en0" → "Wi-Fi", for the hardware ports System Settings knows. About 3 ms.
    public static func displayNames() -> [String: String] {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var names: [String: String] = [:]
        for interface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String?,
                  let display = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? else { continue }
            names[bsd] = display
        }
        return names
    }

    /// Wi-Fi details for the default Wi-Fi interface, or nil when the Mac has none.
    public static func readWiFi() -> WiFiDetails? {
        guard let interface = CWWiFiClient.shared().interface(), let name = interface.interfaceName else { return nil }
        let on = interface.powerOn()
        let off = "Wi-Fi is off"
        let associated = interface.wlanChannel() != nil
        let notJoined = "Not joined to a network"
        func reading<T>(_ value: T?, unless zero: Bool = false) -> Reading<T> {
            guard on else { return .unavailable(off) }
            guard associated, let value else { return .unavailable(notJoined) }
            return .measured(value)
        }
        let channel = interface.wlanChannel()
        let band: String? = channel.map {
            switch $0.channelBand {
            case .band2GHz: "2.4 GHz"
            case .band5GHz: "5 GHz"
            case .band6GHz: "6 GHz"
            default: "unknown band"
            }
        }
        let width: Int? = channel.flatMap {
            switch $0.channelWidth {
            case .width20MHz: 20
            case .width40MHz: 40
            case .width80MHz: 80
            case .width160MHz: 160
            default: nil
            }
        }
        let security: String? = associated ? describe(interface.security()) : nil
        let ssid: Reading<String>
        if !on {
            ssid = .unavailable(off)
        } else if let name = interface.ssid() {
            ssid = .measured(name)
        } else if associated {
            ssid = .unavailable(String(localized: "The network name needs Location permission", bundle: .sightglass))
        } else {
            ssid = .unavailable(notJoined)
        }
        return WiFiDetails(
            interface: name, rssi: reading(associated ? interface.rssiValue() : nil),
            noise: reading(associated ? interface.noiseMeasurement() : nil),
            channel: reading(channel?.channelNumber), band: reading(band), widthMHz: reading(width),
            transmitRateMbps: reading(associated ? interface.transmitRate() : nil), security: reading(security),
            networkName: ssid, powerOn: on)
    }

    static func describe(_ security: CWSecurity) -> String {
        switch security {
        case .none: "Open"
        case .WEP: "WEP"
        case .wpaPersonal: "WPA Personal"
        case .wpaPersonalMixed: "WPA/WPA2 Personal"
        case .wpa2Personal: "WPA2 Personal"
        case .personal: "WPA2/WPA3 Personal"
        case .dynamicWEP: "Dynamic WEP"
        case .wpaEnterprise: "WPA Enterprise"
        case .wpaEnterpriseMixed: "WPA/WPA2 Enterprise"
        case .wpa2Enterprise: "WPA2 Enterprise"
        case .enterprise: "WPA2/WPA3 Enterprise"
        case .wpa3Personal: "WPA3 Personal"
        case .wpa3Enterprise: "WPA3 Enterprise"
        case .wpa3Transition: "WPA2/WPA3 Personal"
        case .OWE: "Enhanced Open"
        case .oweTransition: "Enhanced Open (transition)"
        default: "Unknown"
        }
    }

    /// Driver link rate per interface (`ifi_baudrate` from the interface MIB), bit/s.
    public static func linkRates() -> [String: UInt64] {
        var countMIB: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT]
        var count: Int32 = 0
        var length = MemoryLayout<Int32>.size
        guard sysctl(&countMIB, UInt32(countMIB.count), &count, &length, nil, 0) == 0, count > 0 else { return [:] }
        var out: [String: UInt64] = [:]
        for index in 1...count {
            var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL]
            var data = ifmibdata()
            var size = MemoryLayout<ifmibdata>.size
            guard sysctl(&mib, UInt32(mib.count), &data, &size, nil, 0) == 0 else { continue }
            let name = withUnsafeBytes(of: data.ifmd_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            out[name] = UInt64(data.ifmd_data.ifi_baudrate)
        }
        return out
    }

    /// Every IPv4 and IPv6 address on every interface (`getifaddrs`).
    public static func localAddresses() -> [LocalAddress] {
        var out: [LocalAddress] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return out }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let sa = entry.pointee.ifa_addr else { continue }
            let family = Int32(sa.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let length = Int(sa.pointee.sa_len)
            let raw = [UInt8](UnsafeRawBufferPointer(start: UnsafeRawPointer(sa), count: length))
            guard let address = FlowEndpoint(sockaddr: raw)?.address else { continue }
            var prefix = family == AF_INET ? 32 : 128
            if let mask = entry.pointee.ifa_netmask {
                let maskRaw = [UInt8](UnsafeRawBufferPointer(start: UnsafeRawPointer(mask), count: Int(mask.pointee.sa_len)))
                prefix = RouteTable.netmaskLength(maskRaw, family: family == AF_INET ? .v4 : .v6)
            }
            out.append(LocalAddress(interface: String(cString: entry.pointee.ifa_name), address: address, prefixLength: prefix))
        }
        return out
    }

    /// Which interface carries each medium: the Wi-Fi interface, and the wired interface when exactly one is up.
    public static func mediumInterfaces(_ link: LinkDetails) -> [FlowMedium: String] {
        var media: [FlowMedium: String] = [:]
        if let wifi = link.wifi, wifi.powerOn { media[.wifi] = wifi.interface }
        if link.ethernetSpeeds.count == 1, let wired = link.ethernetSpeeds.keys.first { media[.wired] = wired }
        return media
    }

    /// The role table for site labels: local addresses, routers, DNS servers, tunnels.
    public static func roles(link: LinkDetails, tunnel: TunnelState?, tunnelServerAddresses: Set<IPAddress> = []) -> NetworkRoles {
        var roles = NetworkRoles()
        roles.localAddresses = Set(link.addresses.map(\.address))
        roles.routers = Set([link.routerIPv4, link.routerIPv6].compactMap { $0 })
        roles.dnsServers = Set(link.dnsServers.filter { $0.scope != .loopback })
        roles.tunnelServers = tunnelServerAddresses
        if let interface = tunnel?.interface, tunnel?.active == true { roles.tunnelInterfaces = [interface] }
        return roles
    }
}
