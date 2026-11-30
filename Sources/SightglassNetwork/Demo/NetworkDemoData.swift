import Foundation
import SightglassEngine

/// Fixed, made-up network data for gallery images and previews: system apps and documentation
/// addresses (example.com, 203.0.113.0/24), never what this Mac is doing.
public enum NetworkDemoData {
    /// The states a gallery shows.
    public enum State: String, Sendable, CaseIterable { case normal, noConnection, wifiOff }

    static let apps: [(AppRef, UInt64)] = [
        (AppRef(key: "app:com.apple.Safari", name: "Safari", kind: .app, bundlePath: "/Applications/Safari.app"), 182_000_000),
        (AppRef(key: "app:com.apple.Music", name: "Music", kind: .app, bundlePath: "/System/Applications/Music.app"), 96_000_000),
        (AppRef(key: "app:com.apple.mail", name: "Mail", kind: .app, bundlePath: "/System/Applications/Mail.app"), 24_000_000),
        (AppRef(key: "app:com.apple.MobileSMS", name: "Messages", kind: .app, bundlePath: "/System/Applications/Messages.app"), 7_400_000),
        (AppRef(key: "app:com.apple.AppStore", name: "App Store", kind: .app, bundlePath: "/System/Applications/App Store.app"), 3_100_000),
    ]

    static func site(_ n: Int, _ name: String?) -> Site {
        let address = IPAddress("203.0.113.\(n)")
        if let name {
            return Site(key: "name:\(name)", label: name, hostName: name, address: address, nameSource: .observedOnThisMac, role: nil, isEstimated: false)
        }
        return Site(key: "addr:203.0.113.\(n)", label: "203.0.113.\(n)", hostName: nil, address: address, nameSource: nil, role: nil, isEstimated: false)
    }

    /// Today's slices: each app with two or three sites.
    public static func slices(scale: Double = 1) -> [TrafficSlice] {
        let names: [String?] = ["www.example.com", "media.example.org", nil, "mail.example.net", nil]
        var out: [TrafficSlice] = []
        for (i, (app, bytes)) in apps.enumerated() {
            for (j, share) in [0.6, 0.3, 0.1].enumerated() where !(i > 2 && j == 2) {
                let rx = UInt64(Double(bytes) * share * scale)
                out.append(TrafficSlice(app: app, site: site(i * 3 + j + 10, names[(i + j) % names.count]), interface: "en0",
                                        interfaceKind: .physical, transport: .tcp, isIPv6: false,
                                        amount: TrafficAmount(rxBytes: rx, txBytes: rx / 12, rxPackets: rx / 1400, txPackets: rx / 16_000)))
            }
        }
        return out
    }

    static func interfaces(scale: Double) -> [InterfaceAmount] {
        let rx = slices(scale: scale).reduce(UInt64(0)) { $0 + $1.amount.rxBytes }
        let tx = slices(scale: scale).reduce(UInt64(0)) { $0 + $1.amount.txBytes }
        return [InterfaceAmount(interface: "en0", displayName: "Wi-Fi", kind: .physical, rxBytes: rx + rx / 20, txBytes: tx + tx / 10)]
    }

    /// A report over a range: today's totals.
    public static func report(range: DateInterval, now: Date = Date()) -> TrafficReport {
        TrafficReport.build(range: range, covered: DateInterval(start: Calendar.current.startOfDay(for: now), end: now), windowSeconds: nil,
                            slices: slices(), interfaces: interfaces(scale: 1), scope: .external, grouping: .fullName, attributionAvailable: true)
    }

    /// One live window of two seconds.
    public static func sample(_ state: State = .normal, now: Date = Date()) -> NetworkSample {
        guard state == .normal else {
            let reason = state == .wifiOff ? "Wi-Fi is off" : "No network connection"
            return NetworkSample(takenAt: now, windowSeconds: 2, interfaces: [], apps: .unavailable(reason), sites: .unavailable(reason),
                                 connections: .unavailable(reason), reconciliation: [], unboundAttributed: .zero, sampleCPUSeconds: 0, flowCount: 0)
        }
        let window = TrafficReport.build(range: DateInterval(start: now.addingTimeInterval(-2), end: now), covered: nil, windowSeconds: 2,
                                         slices: slices(scale: 0.000_02), interfaces: interfaces(scale: 0.000_02), scope: .external,
                                         grouping: .fullName, attributionAvailable: true)
        return NetworkSample(takenAt: now, windowSeconds: 2, interfaces: [], apps: .measured(window.apps), sites: .measured(window.sites),
                             connections: .measured([]), reconciliation: window.interfaces, unboundAttributed: .zero, sampleCPUSeconds: 0,
                             flowCount: 42)
    }

    /// The link for a state.
    public static func link(_ state: State = .normal) -> LinkDetails {
        let on = state != .wifiOff
        let joined = state == .normal
        let off = "Wi-Fi is off", notJoined = "Not joined to a network"
        func r<T>(_ v: T) -> Reading<T> { joined ? .measured(v) : .unavailable(on ? notJoined : off) }
        let wifi = WiFiDetails(interface: "en0", rssi: r(-52), noise: r(-94), channel: r(149), band: r("5 GHz"), widthMHz: r(80),
                               transmitRateMbps: r(866), security: r("WPA3 Personal"),
                               networkName: joined ? .unavailable(String(localized: "The network name needs Location permission", bundle: .sightglass)) : .unavailable(on ? notJoined : off),
                               powerOn: on)
        return LinkDetails(primaryInterface: joined ? "en0" : nil, primaryDisplayName: joined ? "Wi-Fi" : nil, wifi: wifi, ethernetSpeeds: [:],
                           primaryLinkRate: joined ? .measured(866_000_000) : .unavailable(String(localized: "No primary interface", bundle: .sightglass)),
                           addresses: joined ? [LocalAddress(interface: "en0", address: IPAddress("192.168.1.24")!, prefixLength: 24)] : [],
                           routerIPv4: joined ? IPAddress("192.168.1.1") : nil, routerIPv6: nil,
                           dnsServers: joined ? [IPAddress("192.168.1.1")!] : [], searchDomains: [])
    }

    /// Router round trips for the latency line, seconds.
    public static let latencies: [Double?] = [0.0042, 0.0045, 0.0039, 0.0051, 0.0044, 0.0048, 0.0047, 0.0043, 0.0041, 0.0046, 0.0049, 0.0044]

    /// A quality report over those probes; nil unless connected.
    public static func quality(_ state: State = .normal) -> QualityReport? {
        guard state == .normal, let router = IPAddress("192.168.1.1") else { return nil }
        let probes = latencies.enumerated().map { i, rtt in
            ProbeResult(target: router, sentAt: Date(timeIntervalSince1970: Double(i) * 5), sequence: UInt16(i), roundTrip: rtt, ttl: 64, error: nil)
        }
        return QualityReport(router: router, routerStats: QualityStats(probes), publicTarget: nil, publicAddress: nil, publicStats: nil,
                             publicPathInterface: nil, publicPathIsTunnel: false, dnsSeconds: [0.0021, 0.0018, 0.0024], drops: [],
                             paused: nil, rounds: probes.count)
    }

    /// No tunnel.
    public static let tunnel: Reading<TunnelState> = .estimated(TunnelState(
        active: false, interface: nil, publicDestinationsThroughTunnel: 0, publicDestinationsTested: 16, fullTunnel: false,
        splitNetworks: [], serviceName: nil, owner: nil, evidence: []))

    /// Two finished speed tests.
    public static var speedTests: [SpeedTestResult] {
        [SpeedTestResult(startedAt: nil, endedAt: nil, downloadBitsPerSecond: 412e6, uploadBitsPerSecond: 38e6, responsivenessRPM: 1_250,
                         baseRTTMilliseconds: 18, downloadBytes: nil, uploadBytes: nil, interface: "en0", endpoint: nil, proxied: false, osVersion: nil),
         SpeedTestResult(startedAt: nil, endedAt: nil, downloadBitsPerSecond: 436e6, uploadBitsPerSecond: 41e6, responsivenessRPM: 1_340,
                         baseRTTMilliseconds: 17, downloadBytes: nil, uploadBytes: nil, interface: "en0", endpoint: nil, proxied: false, osVersion: nil)]
    }
}
