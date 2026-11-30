import Foundation
import SightglassEngine
import SightglassNetwork

/// Fixed data in place of the live network, for `--render` and previews: no image shows what this
/// Mac is doing.
final class GalleryNetworkSource: NetworkFeedSource {
    let state: NetworkDemoData.State
    init(_ state: NetworkDemoData.State = .normal) { self.state = state }

    func sample() async -> NetworkSample { NetworkDemoData.sample(state) }
    func link() async -> LinkDetails { NetworkDemoData.link(state) }
    func tunnel() async -> Reading<TunnelState> { NetworkDemoData.tunnel }
    func report(_ query: TrafficQuery) async -> TrafficReport { NetworkDemoData.report(range: query.range) }
    func qualityRound() async -> QualityRound? { nil }
    func qualityReport() async -> QualityReport { NetworkDemoData.quality(.normal)! }
    func setDNSHost(_ host: String?) async {}
    func setPublicTarget(_ target: String?) async {}
    func speedTest() async -> Reading<SpeedTestResult> { .unavailable("Demo data") }
    func setPrivacy(_ settings: PrivacySettings) async {}
    func clearSites() async {}
    func archive() async -> TrafficArchive { TrafficArchive(buckets: []) }
    func restore(_ archive: TrafficArchive) async {}
}

extension NetworkPanelModel {
    /// A model filled from the fixture, for one state; reads nothing.
    static func demo(_ state: NetworkDemoData.State = .normal, now: Date = Date(), calendar: Calendar = .current) -> NetworkPanelModel {
        let model = NetworkPanelModel(source: GalleryNetworkSource(state), defaults: UserDefaults(suiteName: "sightglass.render.network") ?? .standard)
        model.fillDemo(state, now: now, calendar: calendar)
        return model
    }

    func fillDemo(_ state: NetworkDemoData.State, now: Date = Date(), calendar: Calendar = .current) {
        let today = NetworkDemoData.report(range: TrafficRange.today(now: now, calendar: calendar), now: now)
        var usage: [UsagePeriod] = []
        if state == .normal {
            let day = UsagePeriod.from(String(localized: "Today"), today)
            let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
            let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
            func scaled(_ label: String, _ factor: UInt64, since: Date) -> UsagePeriod {
                UsagePeriod(label: label, total: TrafficAmount(rxBytes: day.total.rxBytes * factor, txBytes: day.total.txBytes * factor),
                            byInterface: day.byInterface.map { ($0.name, TrafficAmount(rxBytes: $0.amount.rxBytes * factor, txBytes: $0.amount.txBytes * factor)) },
                            since: since)
            }
            usage = [day, scaled(String(localized: "Week"), 5, since: weekStart.addingTimeInterval(-86_400)),
                     scaled(String(localized: "Month"), 19, since: monthStart.addingTimeInterval(-86_400))]
        }
        apply(Filled(sample: NetworkDemoData.sample(state, now: now), link: NetworkDemoData.link(state), tunnel: NetworkDemoData.tunnel,
                     latencies: state == .normal ? NetworkDemoData.latencies : [], quality: NetworkDemoData.quality(state),
                     today: state == .normal ? today : nil, usage: usage))
        if state == .normal {
            for r in NetworkDemoData.speedTests { addSpeedResult(r) }
            dnsHost = "example.com"
        }
        markShown()
    }

    /// The hero and graph a fixture state shows: rates, and two minutes of a gentle download curve.
    static func demoVitals(_ state: NetworkDemoData.State) -> (vitals: NetworkVitals, down: [Double?], up: [Double?]) {
        guard state == .normal else {
            let reason = state == .wifiOff ? String(localized: "Wi-Fi is off") : String(localized: "No network connection")
            return (NetworkVitals.unavailable(reason), Array(repeating: nil, count: 120), Array(repeating: nil, count: 120))
        }
        var v = NetworkVitals.unavailable("")
        v.downBytesPerSecond = .measured(2_400_000)
        v.upBytesPerSecond = .measured(180_000)
        v.primaryName = "en0"
        v.primaryDisplayName = "Wi-Fi"
        v.router = "192.168.1.1"
        v.dnsServers = ["192.168.1.1"]
        let down = (0..<120).map { i -> Double? in 1_600_000 + 900_000 * sin(Double(i) / 9) + Double((i * 37) % 11) * 40_000 }
        let up = (0..<120).map { i -> Double? in 140_000 + 50_000 * cos(Double(i) / 7) }
        return (v, down, up)
    }
}
