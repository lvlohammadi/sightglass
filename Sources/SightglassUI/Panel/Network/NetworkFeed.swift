import Foundation
import SightglassEngine
import SightglassNetwork
import Synchronization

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
    /// Sets the host whose lookup time each probe round measures; nil turns it off.
    func setDNSHost(_ host: String?) async
    /// Sets the public target probed beside the router (address or name); nil turns it off.
    func setPublicTarget(_ target: String?) async
    func speedTest() async -> Reading<SpeedTestResult>
    func setPrivacy(_ settings: PrivacySettings) async
    func clearSites() async
    /// The traffic history, bounded, for saving; and restoring it at start-up.
    func archive() async -> TrafficArchive
    func restore(_ archive: TrafficArchive) async
}

/// The live source over the network module.
final class LiveNetworkSource: NetworkFeedSource {
    private let monitor: NetworkMonitor
    private let quality: QualityMonitor
    private let history = InMemoryTrafficHistory()

    init() {
        let link = LinkReader.read()
        let tunnel = TunnelDetector.detect(TunnelDetector.currentInputs())
        // With the optional helper, other accounts' processes are counted too and named through
        // the helper's process list; without it both fall back to what this user can read.
        monitor = NetworkMonitor(otherAccounts: HelperNetworkSource(),
                                 owners: EngineOwnerLookup(source: HelperProcessSource(base: SystemProcessSource())),
                                 roles: LinkReader.roles(link: link, tunnel: tunnel.value), history: history,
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
    private let targets = Mutex<(dns: String?, target: String?)>((nil, nil))
    func setDNSHost(_ host: String?) async {
        let t = targets.withLock { $0.dns = host; return $0 }
        await quality.update(QualitySettings(probeRouter: true, publicTarget: t.target, dnsTestHost: t.dns))
    }
    func setPublicTarget(_ target: String?) async {
        let t = targets.withLock { $0.target = target; return $0 }
        await quality.update(QualitySettings(probeRouter: true, publicTarget: t.target, dnsTestHost: t.dns))
    }
    func speedTest() async -> Reading<SpeedTestResult> { await Task.detached { SpeedTestRunner().run() }.value }
    func setPrivacy(_ settings: PrivacySettings) async { await monitor.updatePrivacy(settings) }
    func clearSites() async { await monitor.store.clearSites() }
    func archive() async -> TrafficArchive { await history.archive() }
    func restore(_ archive: TrafficArchive) async { await history.restore(archive) }
}

extension UsagePeriod: @unchecked Sendable {}

/// Fills the shared models before a `--render` image is drawn: the renderer draws views offscreen,
/// where `onAppear` never runs, so nothing would be read otherwise. Blocks the caller up to `timeout`.
enum RenderPrefill {
    static var isRendering: Bool { CommandLine.arguments.contains("--render") }

    /// Runs `work` off the main thread and waits for it, or gives up after `timeout` seconds.
    static func wait<T: Sendable>(timeout: Double, _ work: @escaping @Sendable () async -> T) -> T? {
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        Task.detached { box.set(await work()); done.signal() }
        return done.wait(timeout: .now() + timeout) == .success ? box.get() : nil
    }

    static func network(_ source: any NetworkFeedSource, timeout: Double = 15) -> NetworkPanelModel.Filled {
        wait(timeout: timeout) {
            _ = await source.sample()
            let link = await source.link()
            let tunnel = await source.tunnel()
            var latencies: [Double?] = []
            for _ in 0..<4 {
                if let round = await source.qualityRound() { latencies.append(round.router?.roundTrip) }
                try? await Task.sleep(for: .milliseconds(500))
            }
            let sample = await source.sample()
            let now = Date()
            func usage(_ label: String, _ range: DateInterval) async -> UsagePeriod {
                UsagePeriod.from(label, await source.report(TrafficQuery(range: range, scope: .all)))
            }
            return NetworkPanelModel.Filled(
                sample: sample, link: link, tunnel: tunnel, latencies: latencies, quality: await source.qualityReport(),
                today: await source.report(TrafficQuery(range: TrafficRange.today(now: now), scope: .external)),
                usage: [await usage("Today", TrafficRange.today(now: now)), await usage("Week", TrafficRange.thisWeek(now: now)),
                        await usage("Month", TrafficRange.thisMonth(now: now))])
        } ?? NetworkPanelModel.Filled(sample: nil, link: nil, tunnel: .unavailable("Not read in time"), latencies: [], quality: nil,
                                      today: nil, usage: [])
    }
}

final class ResultBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
    func get() -> T? { lock.lock(); defer { lock.unlock() }; return value }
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
