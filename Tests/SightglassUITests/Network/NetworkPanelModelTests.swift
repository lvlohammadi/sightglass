import Foundation
import SightglassEngine
@testable import SightglassNetwork
@testable import SightglassUI
import Synchronization
import Testing

/// Fixed data in place of the live network.
final class FakeNetworkSource: NetworkFeedSource {
    let calls = Mutex(0)
    let speedResult: Reading<SpeedTestResult>
    let tunnelState: Reading<TunnelState>

    init(speed: Reading<SpeedTestResult> = .unavailable("not run"), tunnel: Reading<TunnelState> = .estimated(FakeNetworkSource.noTunnel)) {
        speedResult = speed
        tunnelState = tunnel
    }

    static let noTunnel = TunnelState(active: false, interface: nil, publicDestinationsThroughTunnel: 0, publicDestinationsTested: 16,
                                      fullTunnel: false, splitNetworks: [], serviceName: nil, owner: nil, evidence: [])
    static let fullTunnel = TunnelState(active: true, interface: "utun7", publicDestinationsThroughTunnel: 16, publicDestinationsTested: 16,
                                        fullTunnel: true, splitNetworks: [], serviceName: "Shadowrocket", owner: nil, evidence: [])

    static let browser = AppRef(key: "app:browser", name: "Browser", kind: .app)
    static let chat = AppRef(key: "app:chat", name: "Chat", kind: .app)
    static func site(_ n: Int) -> Site {
        Site(key: "addr:203.0.113.\(n)", label: "203.0.113.\(n)", hostName: nil, address: IPAddress("203.0.113.\(n)"), nameSource: nil, role: nil, isEstimated: false)
    }

    static func slices() -> [TrafficSlice] {
        [TrafficSlice(app: browser, site: site(1), interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                      amount: TrafficAmount(rxBytes: 3_000_000, txBytes: 0)),
         TrafficSlice(app: browser, site: site(2), interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                      amount: TrafficAmount(rxBytes: 1_000_000, txBytes: 0)),
         TrafficSlice(app: chat, site: site(2), interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                      amount: TrafficAmount(rxBytes: 1_000_000, txBytes: 0))]
    }

    static func report(window: Double?) -> TrafficReport {
        TrafficReport.build(range: DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 10)), covered: nil,
                            windowSeconds: window, slices: slices(),
                            interfaces: [InterfaceAmount(interface: "en0", displayName: "Wi-Fi", kind: .physical, rxBytes: 5_500_000, txBytes: 10)],
                            scope: .external, grouping: .fullName, attributionAvailable: true)
    }

    func sample() async -> NetworkSample {
        calls.withLock { $0 += 1 }
        let r = Self.report(window: 2)
        return NetworkSample(takenAt: Date(), windowSeconds: 2, interfaces: [], apps: .measured(r.apps), sites: .measured(r.sites),
                             connections: .measured([]), reconciliation: r.interfaces, unboundAttributed: .zero, sampleCPUSeconds: 0, flowCount: 3)
    }
    func link() async -> LinkDetails {
        LinkDetails(primaryInterface: "en0", primaryDisplayName: "Wi-Fi", wifi: nil, ethernetSpeeds: [:], primaryLinkRate: .measured(1_200_000_000),
                    addresses: [], routerIPv4: IPAddress("192.168.1.1"), routerIPv6: nil, dnsServers: [], searchDomains: [])
    }
    func tunnel() async -> Reading<TunnelState> { tunnelState }
    func report(_ query: TrafficQuery) async -> TrafficReport { Self.report(window: nil) }
    func qualityRound() async -> QualityRound? {
        QualityRound(at: Date(), router: ProbeResult(target: IPAddress("192.168.1.1")!, sentAt: Date(), sequence: 1, roundTrip: 0.0045, ttl: 64, error: nil),
                     publicTarget: nil, dns: nil)
    }
    func qualityReport() async -> QualityReport {
        let p = ProbeResult(target: IPAddress("192.168.1.1")!, sentAt: Date(), sequence: 1, roundTrip: 0.0045, ttl: 64, error: nil)
        return QualityReport(router: p.target, routerStats: QualityStats([p, p]), publicTarget: nil, publicAddress: nil, publicStats: nil,
                             publicPathInterface: nil, publicPathIsTunnel: false, dnsSeconds: [0.0012, 0.0018, 0.0015], drops: [], paused: nil, rounds: 1)
    }
    func speedTest() async -> Reading<SpeedTestResult> { speedResult }
    let dnsHosts = Mutex<[String?]>([])
    func setDNSHost(_ host: String?) async { dnsHosts.withLock { $0.append(host) } }
    let targets = Mutex<[String?]>([])
    func setPublicTarget(_ target: String?) async { targets.withLock { $0.append(target) } }
    let privacySet = Mutex<[PrivacySettings]>([])
    func setPrivacy(_ settings: PrivacySettings) async { privacySet.withLock { $0.append(settings) } }
    func clearSites() async {}
    let restored = Mutex<[TrafficArchive]>([])
    func archive() async -> TrafficArchive { TrafficArchive(buckets: []) }
    func restore(_ archive: TrafficArchive) async { restored.withLock { $0.append(archive) } }
}

@MainActor @Suite struct NetworkPanelModelTests {
    @Test func appRowsCarryRateTotalShareAndSites() async {
        let model = NetworkPanelModel(source: FakeNetworkSource())
        #expect(model.listState(.apps) == "Open to start")
        await model.refresh(tick: 0)
        let apps = model.rows(.apps)
        #expect(apps.map(\.name) == ["Browser", "Chat"])
        #expect(apps[0].total.rxBytes == 4_000_000)
        #expect(abs(apps[0].share - 0.8) < 1e-9)
        #expect(apps[0].rate?.rxBytesPerSecond == 2_000_000)
        #expect(apps[0].children.map(\.name) == ["203.0.113.1", "203.0.113.2"])
        let sites = model.rows(.sites)
        #expect(sites.first { $0.name == "203.0.113.2" }?.children.count == 2)
        #expect(model.listState(.apps) == nil)
    }

    @Test func usageQualityAndLinkComeFromTheSource() async {
        let model = NetworkPanelModel(source: FakeNetworkSource())
        await model.refresh(tick: 0)
        #expect(model.usage.map(\.label) == ["Today", "Week", "Month"])
        #expect(model.usage[0].total.rxBytes == 5_500_000) // interface counters, not flow sums
        #expect(model.usage[0].byInterface.first?.name == "Wi-Fi")
        #expect(model.latencies == [0.0045])
        #expect(model.quality?.routerStats?.rating == .good)
        #expect(model.link?.primaryLinkRate.value == 1_200_000_000)
        #expect(model.tunnelNote == nil)
        #expect(model.dropsToday == 0)
    }

    @Test func fullTunnelSaysSoOnce() async {
        let model = NetworkPanelModel(source: FakeNetworkSource(tunnel: .estimated(FakeNetworkSource.fullTunnel)))
        await model.refresh(tick: 0)
        #expect(model.tunnelNote == "Sites via Shadowrocket")
        #expect(tunnelShown(model.tunnel) == Shown(text: "Shadowrocket · utun7", state: .estimated))
        #expect(tunnelShown(.unavailable("x")).text == "—")
    }

    @Test func readsOnlyWhileAViewIsOpen() async throws {
        let source = FakeNetworkSource()
        let model = NetworkPanelModel(source: source, interval: 0.05)
        model.activate()
        model.activate() // panel and window
        try await Task.sleep(for: .milliseconds(200))
        model.deactivate()
        #expect(model.isActive) // the window is still open
        model.deactivate()
        #expect(!model.isActive)
        let stopped = source.calls.withLock { $0 }
        #expect(stopped > 0)
        try await Task.sleep(for: .milliseconds(200))
        #expect(source.calls.withLock { $0 } <= stopped + 1)
    }

    @Test func speedTestRunsOnRequestAndKeepsHistory() async throws {
        let result = SpeedTestResult(startedAt: nil, endedAt: nil, downloadBitsPerSecond: 500e6, uploadBitsPerSecond: 100e6, responsivenessRPM: 300,
                                     baseRTTMilliseconds: 20, downloadBytes: nil, uploadBytes: nil, interface: "lo0", endpoint: nil, proxied: true, osVersion: nil)
        let model = NetworkPanelModel(source: FakeNetworkSource(speed: .measured(result)))
        #expect(model.speed.results.isEmpty)
        let task = model.runSpeedTest()
        #expect(model.speedRunning)
        #expect(model.runSpeedTest() == nil) // one test at a time
        await task?.value
        #expect(!model.speedRunning)
        #expect(model.speed.results.count == 1)
        #expect(NetworkSpeedCard.mbps(500e6) == Shown(text: "500", unit: "Mb/s"))

        let failing = NetworkPanelModel(source: FakeNetworkSource(speed: .unavailable("networkQuality is not on this Mac")))
        await failing.runSpeedTest()?.value
        #expect(failing.speedError == "networkQuality is not on this Mac")
    }

    @Test func dnsLookupTimeIsOffUntilAHostIsSetAndRemembered() async throws {
        // A fresh suite per run: removing a domain is asynchronous and can land after the first writes.
        let suite = "sightglass.test.dns.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let source = FakeNetworkSource()
        let model = NetworkPanelModel(source: source, defaults: defaults)
        await model.refresh(tick: 0)
        #expect(model.dnsTime.text == "Off")
        model.dnsHost = "example.com"
        #expect(model.dnsTime == Shown(text: "1.5", unit: "ms")) // median of 1.2, 1.5, 1.8 ms
        await waitUntil { source.dnsHosts.withLock { $0 } == ["example.com"] }
        #expect(source.dnsHosts.withLock { $0 } == ["example.com"])
        // A new model on the same defaults sets the saved host again.
        let again = FakeNetworkSource()
        let restored = NetworkPanelModel(source: again, defaults: defaults)
        #expect(restored.dnsHost == "example.com")
        await waitUntil { !again.dnsHosts.withLock { $0 }.isEmpty }
        #expect(again.dnsHosts.withLock { $0 }.contains("example.com"))
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func publicTargetIsOffByDefaultRememberedAndProbed() async throws {
        let name = "sightglass.test.target.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let source = FakeNetworkSource()
        let model = NetworkPanelModel(source: source, defaults: defaults)
        #expect(model.publicTarget == nil)
        #expect(model.targetSummary.text == String(localized: "Off"))
        model.publicTarget = "1.1.1.1"
        await waitUntil { source.targets.withLock { $0 } == ["1.1.1.1"] }
        #expect(source.targets.withLock { $0 } == ["1.1.1.1"])
        await model.refresh(tick: 0)
        #expect(model.targetSummary.text == "—") // the fake has no public probes: no reply yet, not zero
        let again = FakeNetworkSource()
        let relaunched = NetworkPanelModel(source: again, defaults: defaults)
        #expect(relaunched.publicTarget == "1.1.1.1")
        await waitUntil { !again.targets.withLock { $0 }.isEmpty }
        #expect(again.targets.withLock { $0 }.contains("1.1.1.1"))
        defaults.removePersistentDomain(forName: name)
    }

    @Test func formattingStates() {
        #expect(NetworkRows.milliseconds(0.00452) == Shown(text: "4.5", unit: "ms"))
        #expect(NetworkRows.milliseconds(nil).text == "—")
        #expect(NetworkQualityCard.label(.down) == "Down")
        #expect(NetworkQualityCard.style(.poor) == .crit)
    }
}

/// Waits up to five seconds for a condition set by a task the model started.
@MainActor func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor @Suite struct OwnersOnlyNetworkTests {
    /// The Overview's owner rows read per-app samples only: no network view, so no probes or totals.
    @Test func ownerRowsAloneRunTheLightLoop() async {
        let source = FakeNetworkSource()
        let model = NetworkPanelModel(source: source)
        #expect(!model.ownersOnly)
        model.activateOwners()
        #expect(model.ownersOnly && model.isActive)
        model.activate()                                   // a Network view opens: the full loop
        #expect(!model.ownersOnly)
        model.deactivate()
        #expect(model.ownersOnly)
        model.deactivateOwners()
        #expect(!model.ownersOnly && !model.isActive)      // nothing reads: stopped
    }
}
