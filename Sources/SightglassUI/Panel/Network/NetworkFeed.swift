import Foundation
import SightglassEngine
import SightglassNetwork

/// Where the network views get their data. The live source reads flows, probes and link details only
/// while a view is open; tests and renders use fixed data.
protocol NetworkFeedSource: Sendable {
    func sample() async -> NetworkSample
    func link() async -> LinkDetails
    func tunnel() async -> Reading<TunnelState>
    func report(_ query: TrafficQuery) async -> TrafficReport
    /// One probe round to the router; nil when it could not run.
    func qualityRound() async -> QualityRound?
    func qualityReport() async -> QualityReport
    func speedTest() async -> Reading<SpeedTestResult>
    func setPrivacy(_ settings: PrivacySettings) async
    func clearSites() async
}

/// The live source over the network module.
final class LiveNetworkSource: NetworkFeedSource {
    private let monitor: NetworkMonitor
    private let quality: QualityMonitor

    init() {
        let link = LinkReader.read()
        let tunnel = TunnelDetector.detect(TunnelDetector.currentInputs())
        monitor = NetworkMonitor(roles: LinkReader.roles(link: link, tunnel: tunnel.value),
                                 mediumInterfaces: LinkReader.mediumInterfaces(link))
        quality = QualityMonitor(settings: QualitySettings(probeRouter: true))
    }

    func sample() async -> NetworkSample { await monitor.sample() }
    func link() async -> LinkDetails { await Task.detached { LinkReader.read() }.value }
    func tunnel() async -> Reading<TunnelState> {
        let state = await Task.detached { TunnelDetector.detect(TunnelDetector.currentInputs()) }.value
        if let s = state.value, s.active, let owner = s.owner {
            // The tunnel app's busiest far end is its server: label it so sites read correctly.
            let server = await monitor.busiestRemote(of: owner.pid, excludingInterface: s.interface)
            let link = await self.link()
            await monitor.updateRoles(LinkReader.roles(link: link, tunnel: s, tunnelServerAddresses: Set([server].compactMap { $0 })))
        }
        return state
    }
    func report(_ query: TrafficQuery) async -> TrafficReport { await monitor.store.report(query) }
    func qualityRound() async -> QualityRound? { await quality.runRound() }
    func qualityReport() async -> QualityReport { await quality.report() }
    func speedTest() async -> Reading<SpeedTestResult> { await Task.detached { SpeedTestRunner().run() }.value }
    func setPrivacy(_ settings: PrivacySettings) async { await monitor.updatePrivacy(settings) }
    func clearSites() async { await monitor.store.clearSites() }
}

/// Totals for one period, split by interface (display name → bytes).
struct UsagePeriod: Equatable, Identifiable {
    var label: String
    var total: TrafficAmount
    var byInterface: [(name: String, amount: TrafficAmount)]
    /// When the recorded data in this period starts; earlier than this nothing was recorded.
    var since: Date?
    var id: String { label }

    static func == (a: UsagePeriod, b: UsagePeriod) -> Bool {
        a.label == b.label && a.total == b.total && a.since == b.since
            && a.byInterface.map(\.name) == b.byInterface.map(\.name) && a.byInterface.map(\.amount) == b.byInterface.map(\.amount)
    }

    /// Usage from a report: what crossed the physical and tunnel interfaces (interface counters, exact).
    static func from(_ label: String, _ report: TrafficReport) -> UsagePeriod {
        let rows = report.interfaces.filter { $0.kind == .physical }
            .map { (name: $0.displayName, amount: TrafficAmount(rxBytes: $0.measuredRx, txBytes: $0.measuredTx)) }
            .sorted { $0.amount.totalBytes > $1.amount.totalBytes }
        let total = rows.reduce(TrafficAmount.zero) { $0 + $1.amount }
        return UsagePeriod(label: label, total: total, byInterface: rows, since: report.covered?.start)
    }
}
