import Foundation
import SwiftUI
import Observation
import SightglassEngine
import SightglassNetwork

/// One row of the Apps or Sites list: rate now, total in the range, share of that total, and the
/// other dimension for when the row is opened.
struct TrafficRow: Equatable, Identifiable {
    var id: String
    var name: String
    var isEstimated: Bool
    var kind: OwnerKind?
    /// The app's bundle, for its icon.
    var bundlePath: String? = nil
    var rate: TrafficRate?
    var total: TrafficAmount
    var share: Double
    var children: [TrafficChild]
}

struct TrafficChild: Equatable, Identifiable {
    var id: String
    var name: String
    var isEstimated: Bool
    var total: TrafficAmount
}

/// Turns module data into rows. Pure, so it is tested without views.
enum NetworkRows {
    /// Apps: rate from the live window, totals and sites from the range report.
    static func apps(live: [AppTraffic]?, range: TrafficReport?, limit: Int = 8) -> [TrafficRow] {
        let rates = Dictionary((live ?? []).map { ($0.app.key, $0.rate) }, uniquingKeysWith: { a, _ in a })
        // An app that moved nothing in the range has no row: "0 B" would read as a measurement of nothing.
        let source = (range?.apps ?? live ?? []).filter { $0.amount.totalBytes > 0 }
        let sum = source.reduce(UInt64(0)) { $0 + $1.amount.totalBytes }
        return source.prefix(limit).map { a in
            TrafficRow(id: a.app.key, name: a.app.name, isEstimated: false, kind: a.app.kind, bundlePath: a.app.bundlePath, rate: rates[a.app.key] ?? nil,
                       total: a.amount, share: sum > 0 ? Double(a.amount.totalBytes) / Double(sum) : 0,
                       children: a.sites.prefix(5).map { TrafficChild(id: $0.item.key, name: $0.item.label, isEstimated: $0.item.isEstimated, total: $0.amount) })
        }
    }

    /// Sites: the same, the other way round.
    static func sites(live: [SiteTraffic]?, range: TrafficReport?, limit: Int = 8) -> [TrafficRow] {
        let rates = Dictionary((live ?? []).map { ($0.site.key, $0.rate) }, uniquingKeysWith: { a, _ in a })
        let source = (range?.sites ?? live ?? []).filter { $0.amount.totalBytes > 0 }
        let sum = source.reduce(UInt64(0)) { $0 + $1.amount.totalBytes }
        return source.prefix(limit).map { s in
            TrafficRow(id: s.site.key, name: s.site.label, isEstimated: s.site.isEstimated, kind: nil, rate: rates[s.site.key] ?? nil,
                       total: s.amount, share: sum > 0 ? Double(s.amount.totalBytes) / Double(sum) : 0,
                       children: s.apps.prefix(5).map { TrafficChild(id: $0.item.key, name: $0.item.name, isEstimated: false, total: $0.amount) })
        }
    }

    /// With a full tunnel, apps' sites become stand-in addresses or the tunnel server. Returns the
    /// short label to show once, or nil.
    static func tunnelNote(_ tunnel: Reading<TunnelState>, sites: [SiteTraffic]?) -> String? {
        guard let t = tunnel.value, t.active, t.fullTunnel else { return nil }
        let name = t.serviceName ?? t.owner?.processName ?? t.interface ?? "tunnel"
        return "Sites via \(name)"
    }

    /// The usage periods worth showing: today, then the week only when recorded history reaches
    /// before today, and the month only when it reaches before this week. Otherwise the longer
    /// period repeats the shorter one's figure.
    static func visibleUsage(_ usage: [UsagePeriod], now: Date = Date(), calendar: Calendar = .current) -> [UsagePeriod] {
        guard let today = usage.first else { return [] }
        var out = [today]
        let startOfDay = calendar.startOfDay(for: now)
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? startOfDay
        if usage.count > 1, let since = usage[1].since, since < startOfDay { out.append(usage[1]) }
        if usage.count > 2, let since = usage[2].since, since < startOfWeek, usage[2].total != usage[1].total { out.append(usage[2]) }
        return out
    }

    /// Whether the usage rows need an interface column: only with more than one interface.
    static func showsInterfaces(_ usage: [UsagePeriod]) -> Bool {
        Set(usage.flatMap { $0.byInterface.filter { $0.amount.totalBytes > 0 }.map(\.name) }).count > 1
    }

    /// A period's total: a dash, with the reason, when nothing was recorded in it.
    static func periodTotal(_ p: UsagePeriod) -> Shown {
        guard p.since != nil else { return .dash(String(localized: "Nothing recorded in this period")) }
        let q = Format.bytes(p.total.totalBytes)
        return Shown(text: q.value, unit: q.unit)
    }

    /// "↓ 2.1 MB/s ↑ 40 KB/s" now, or a dash when nothing moved in the last window.
    static func rateText(_ rate: TrafficRate?) -> String {
        guard let r = rate, r.rxBytesPerSecond + r.txBytesPerSecond >= 1 else { return "—" }
        return "↓ " + Format.rate(bytesPerSecond: r.rxBytesPerSecond).text
    }

    /// Bytes of a total as text, through the engine's formatter.
    static func bytes(_ amount: TrafficAmount) -> String { Format.bytes(amount.totalBytes).panel.text }

    /// Milliseconds from seconds, two significant places.
    static func milliseconds(_ seconds: Double?) -> Shown {
        guard let seconds else { return .dash("No reply") }
        return Shown(text: Format.trimmed(seconds * 1000), unit: "ms")
    }
}

/// The newest per-app network sample of the shared network model, for owner rows. Reading it
/// never starts the network monitor: only a view that shows network does (`activate()`).
@MainActor @Observable final class OwnerNetworkFeed {
    static let shared = OwnerNetworkFeed()
    var latest: NetworkSample?
    /// The privacy settings that sample was taken with: an owner they exclude has no rate of its own.
    var privacy = PrivacySettings()
}

extension View {
    /// Keeps the shared network model reading while this view shows owners' network.
    func readsOwnerNetwork() -> some View {
        onAppear { NetworkPanelModel.shared.activateOwners() }
            .onDisappear { NetworkPanelModel.shared.deactivateOwners() }
    }
}

/// What the network panel and area show. Reads only between `activate()` and `deactivate()`.
@MainActor @Observable
final class NetworkPanelModel {
    enum ListMode: String, CaseIterable { case apps, sites }

    private(set) var sample: NetworkSample? {
        // The shared model's samples also give every owner its network rate (`OwnerNetwork`).
        didSet {
            guard publishesOwnerNetwork else { return }
            OwnerNetworkFeed.shared.privacy = privacy
            OwnerNetworkFeed.shared.latest = sample
        }
    }
    @ObservationIgnored var publishesOwnerNetwork = false
    private(set) var link: LinkDetails?
    private(set) var tunnel: Reading<TunnelState> = .unavailable("Not checked yet")
    private(set) var quality: QualityReport?
    /// Router round trips, newest last (nil = lost).
    private(set) var latencies: [Double?] = []
    private(set) var rangeReport: TrafficReport?
    private(set) var usage: [UsagePeriod] = []
    private(set) var speed = SpeedTestHistory(capacity: 10)
    private(set) var speedRunning = false
    private(set) var speedError: String?
    private(set) var isActive = false
    /// Site history and excluded apps, remembered across launches (and so in settings export).
    var privacy = PrivacySettings(siteHistory: .hours(24)) {
        didSet {
            let p = privacy
            defaults.set(try? JSONEncoder().encode(p), forKey: Self.privacyKey)
            Task { await source.setPrivacy(p) }
        }
    }
    static let privacyKey = "network.privacy.v1"

    private let source: any NetworkFeedSource
    private var loop: Task<Void, Never>?
    private var users = 0
    /// Runs once before reading starts: the app's model loads the saved per-site history here.
    @ObservationIgnored var beforeFirstRead: @MainActor () async -> Void = {}
    /// Views that show only owners' per-app network (the Overview's owner rows, the Apps area):
    /// they need the flow sample, not the quality probes, link or totals, and every 2 s.
    private var ownerUsers = 0
    /// Seconds between samples when only owner rows read.
    static let ownersOnlyInterval: Double = 2
    /// Seconds between traffic samples while open.
    let interval: Double

    /// The host whose lookup time is measured. Off (nil) until the user sets one: a lookup goes out
    /// to the DNS servers.
    var dnsHost: String? {
        didSet {
            let host = dnsHost.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            defaults.set(host, forKey: Self.dnsHostKey)
            Task { await source.setDNSHost(host) }
        }
    }
    static let dnsHostKey = "network.dnsTestHost.v1"

    /// A public target probed beside the router, so a drop past the router shows. Off (nil) by
    /// default: it is an outbound connection.
    var publicTarget: String? {
        didSet {
            let target = publicTarget.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            defaults.set(target, forKey: Self.publicTargetKey)
            Task { await source.setPublicTarget(target) }
        }
    }
    static let publicTargetKey = "network.qualityTarget.v1"

    /// Latency and loss to the public target, or why there is none.
    var targetSummary: Shown {
        guard publicTarget != nil else {
            return Shown(text: String(localized: "Off"), state: .unavailable(String(localized: "Set a public target in the Network window")))
        }
        guard let stats = quality?.publicStats, let median = stats.median else { return .dash(String(localized: "No reply yet")) }
        let ms = NetworkRows.milliseconds(median)
        let loss = stats.loss.map { " · " + String(localized: "loss \(Format.percent($0))%") } ?? ""
        return Shown(text: ms.text + " ms" + loss, state: quality?.publicPathIsTunnel == true ? .estimated : .measured)
    }
    @ObservationIgnored private let defaults: UserDefaults

    init(source: any NetworkFeedSource, interval: Double = 2, defaults: UserDefaults = .standard) {
        self.source = source
        self.interval = interval
        self.defaults = defaults
        if defaults.data(forKey: Self.privacyKey) != nil {
            let saved = StoredSettings.value(Self.privacyKey, in: defaults, over: PrivacySettings())
            privacy = saved
            Task { await source.setPrivacy(saved) }
        }
        if let saved = defaults.string(forKey: Self.publicTargetKey) {
            publicTarget = saved
            Task { await source.setPublicTarget(saved) }
        }
        if let saved = defaults.string(forKey: Self.dnsHostKey) {
            dnsHost = saved
            Task { await source.setDNSHost(saved) }
        }
    }

    /// Median lookup time over the rounds kept, or why there is none.
    var dnsTime: Shown {
        guard dnsHost != nil else { return Shown(text: String(localized: "Off"), state: .unavailable("Set a DNS test host in the Network window")) }
        let values = (quality?.dnsSeconds ?? []).sorted()
        guard !values.isEmpty else { return .dash("No lookup yet") }
        return NetworkRows.milliseconds(values[values.count / 2])
    }

    /// The one live source and model shared by the panel and the window. A `--render` run fills it
    /// before the first image so the pictures show real content.
    static let sharedSource: any NetworkFeedSource =
        DemoMode.isOn ? DemoMode.networkSource() : (RenderPrefill.isRendering ? GalleryNetworkSource() as any NetworkFeedSource : LiveNetworkSource())
    static let shared: NetworkPanelModel = {
        // A render run draws fixture data, never this Mac's traffic.
        if RenderPrefill.isRendering && !DemoMode.isOn { return .demo() }
        let model = NetworkPanelModel(source: sharedSource)
        model.beforeFirstRead = { await NetworkHistoryRecorder.shared.restoreIfNeeded() }
        model.publishesOwnerNetwork = true
        if RenderPrefill.isRendering { model.apply(RenderPrefill.network(sharedSource)) }
        // The demo has one canned speed test in its history, so the card shows a result.
        if DemoMode.isOn { model.runSpeedTest() }
        return model
    }()

    /// Adds a finished speed test (from a fixture or an import).
    func addSpeedResult(_ result: SpeedTestResult) { speed.add(result) }

    /// Shows as reading (for fixtures of an open view) without starting any reads.
    func markShown() { isActive = true }

    /// Everything one fill read.
    struct Filled: Sendable {
        var sample: NetworkSample?
        var link: LinkDetails?
        var tunnel: Reading<TunnelState>
        var latencies: [Double?]
        var quality: QualityReport?
        var today: TrafficReport?
        var usage: [UsagePeriod]
    }

    func apply(_ f: Filled) {
        sample = f.sample; link = f.link; tunnel = f.tunnel; latencies = f.latencies
        quality = f.quality; rangeReport = f.today; usage = f.usage
    }

    /// A view that shows only owners' network opened: per-app samples, nothing else.
    func activateOwners() {
        ownerUsers += 1
        startLoop()
    }

    func deactivateOwners() {
        ownerUsers = max(0, ownerUsers - 1)
        stopIfUnused()
    }

    /// Whether only owner rows read now (no network view is open).
    var ownersOnly: Bool { users == 0 && ownerUsers > 0 }

    /// A view opened. Reading starts with the first one.
    func activate() {
        users += 1
        startLoop()
    }

    private func startLoop() {
        guard loop == nil else { return }
        isActive = true
        loop = Task { [weak self] in await self?.run() }
    }

    /// A view closed. Reading stops with the last one.
    func deactivate() {
        users = max(0, users - 1)
        stopIfUnused()
    }

    private func stopIfUnused() {
        guard users == 0, ownerUsers == 0 else { return }
        loop?.cancel()
        loop = nil
        isActive = false
    }

    /// One pass of everything; the loop and tests call it.
    func refresh(tick: Int) async {
        let s = await source.sample()
        sample = s
        if tick % 15 == 0 {
            link = await source.link()
            tunnel = await source.tunnel()
        }
        if tick % 2 == 0, let round = await source.qualityRound() {
            latencies.append(round.router?.roundTrip)
            if latencies.count > 60 { latencies.removeFirst(latencies.count - 60) }
            quality = await source.qualityReport()
        }
        if tick % 5 == 0 { await refreshTotals() }
    }

    func refreshTotals(now: Date = Date()) async {
        rangeReport = await source.report(TrafficQuery(range: TrafficRange.today(now: now), scope: .external))
        usage = [
            UsagePeriod.from("Today", await source.report(TrafficQuery(range: TrafficRange.today(now: now), scope: .all))),
            UsagePeriod.from("Week", await source.report(TrafficQuery(range: TrafficRange.thisWeek(now: now), scope: .all))),
            UsagePeriod.from("Month", await source.report(TrafficQuery(range: TrafficRange.thisMonth(now: now), scope: .all))),
        ]
    }

    private func run() async {
        // The saved per-site history, so today's totals include earlier runs.
        await beforeFirstRead()
        var tick = 0
        while !Task.isCancelled {
            if ownersOnly {
                // Owner rows: the per-app sample only; quality, link and totals wait for a network view.
                sample = await source.sample()
                try? await Task.sleep(for: .seconds(Self.ownersOnlyInterval))
                continue
            }
            await refresh(tick: tick)
            tick += 1
            try? await Task.sleep(for: .seconds(interval))
        }
    }

    /// Runs the speed test now. It loads the connection for about 15 s, so only on request.
    @discardableResult
    func runSpeedTest() -> Task<Void, Never>? {
        guard !speedRunning else { return nil }
        speedRunning = true
        speedError = nil
        let source = self.source
        return Task {
            let result = await source.speedTest()
            if let r = result.value { speed.add(r) } else { speedError = result.reason }
            speedRunning = false
        }
    }

    /// Excludes an app from per-site detail, or brings it back.
    func toggleExclusion(_ appKey: String) {
        if privacy.excludedApps.contains(appKey) { privacy.excludedApps.remove(appKey) } else { privacy.excludedApps.insert(appKey) }
    }

    func clearSites() { Task { await source.clearSites(); await refreshTotals() } }

    // MARK: Derived

    func rows(_ mode: ListMode) -> [TrafficRow] {
        switch mode {
        case .apps: NetworkRows.apps(live: sample?.apps.value, range: rangeReport)
        case .sites: NetworkRows.sites(live: sample?.sites.value, range: rangeReport)
        }
    }

    /// Why the list is empty, or nil when it has rows.
    func listState(_ mode: ListMode) -> String? {
        guard let sample else { return isActive ? "Starting" : "Open to start" }
        if let reason = sample.apps.reason, rangeReport?.apps.isEmpty ?? true { return reason }
        return rows(mode).isEmpty ? "No traffic yet" : nil
    }

    var tunnelNote: String? { NetworkRows.tunnelNote(tunnel, sites: sample?.sites.value) }

    var dropsToday: Int {
        let start = Calendar.current.startOfDay(for: Date())
        return (quality?.drops ?? []).filter { $0.start >= start }.count
    }
}
