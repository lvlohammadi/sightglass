import Foundation
import Observation
import SightglassEngine
import SightglassNetwork

/// The window's traffic explorer: one set of data, three views, a range.
@MainActor @Observable
final class NetworkExplorer {
    enum View: String, CaseIterable {
        case apps = "Apps", sites = "Sites", connections = "Connections"

        /// The name the switch shows.
        var label: String {
            switch self {
            case .apps: String(localized: "Apps")
            case .sites: String(localized: "Sites")
            case .connections: String(localized: "Connections")
            }
        }
    }
    enum Range: String, CaseIterable {
        case live = "Live", today = "Today", week = "Week", month = "Month"

        /// The name the range control shows.
        var label: String {
            switch self {
            case .live: String(localized: "Live")
            case .today: String(localized: "Today")
            case .week: String(localized: "Week")
            case .month: String(localized: "Month")
            }
        }

        func interval(now: Date) -> DateInterval? {
            switch self {
            case .live: nil
            case .today: TrafficRange.today(now: now)
            case .week: TrafficRange.thisWeek(now: now)
            case .month: TrafficRange.thisMonth(now: now)
            }
        }
    }

    var view: View = .apps
    var range: Range = .today
    var grouping: SiteGrouping = .fullName
    private(set) var report: TrafficReport?
    /// Public address: off by default; only the URL the user typed is called.
    /// The lookup switch is the one in Settings › Privacy › Connections and first run
    /// (`OutboundConnections`, one stored value); the Network window changes the same value.
    var publicSettings: PublicAddressSettings {
        get { PublicAddressSettings(enabled: outbound.isOn(.publicAddress), url: lookupURL) }
        set {
            let old = publicSettings
            outbound.set(.publicAddress, newValue.enabled)
            lookupURL = newValue.url
            defaults.set(newValue.url?.absoluteString, forKey: Self.urlKey)
            if newValue != old { lastLookup = nil; publicAddress = .unavailable(newValue.enabled ? String(localized: "Not looked up yet") : String(localized: "Public address lookup is off")) }
        }
    }
    private var lookupURL: URL?
    @ObservationIgnored private let outbound: OutboundConnections
    private(set) var publicAddress: Reading<PublicAddressInfo> = .unavailable(String(localized: "Public address lookup is off"))
    @ObservationIgnored private var lastLookup: Date?
    @ObservationIgnored private let defaults: UserDefaults
    /// The key an earlier build kept its own switch under; adopted once, then removed.
    static let legacyEnabledKey = "network.publicAddress.enabled.v1"
    static let urlKey = "network.publicAddress.url.v1"

    /// Lookup services the owner can pick; each answers a GET with JSON this module reads.
    /// None is called until the switch is on and one is chosen.
    static let services: [(name: String, url: URL)] = [
        ("ipinfo.io", URL(string: "https://ipinfo.io/json")!),
        ("ipapi.co", URL(string: "https://ipapi.co/json/")!),
        ("ifconfig.co", URL(string: "https://ifconfig.co/json")!),
    ]

    let source: any NetworkFeedSource

    init(source: any NetworkFeedSource, defaults: UserDefaults = .standard, outbound: OutboundConnections? = nil) {
        self.source = source
        self.defaults = defaults
        let connections = outbound ?? (defaults === UserDefaults.standard ? .shared : OutboundConnections(defaults: defaults))
        self.outbound = connections
        lookupURL = defaults.string(forKey: Self.urlKey).flatMap(URL.init(string:))
        if defaults.object(forKey: Self.legacyEnabledKey) != nil {
            if defaults.object(forKey: OutboundConnections.key(.publicAddress)) == nil {
                connections.set(.publicAddress, defaults.bool(forKey: Self.legacyEnabledKey))
            }
            defaults.removeObject(forKey: Self.legacyEnabledKey)
        }
        if connections.isOn(.publicAddress) { publicAddress = .unavailable(String(localized: "Not looked up yet")) }
    }

    static let shared: NetworkExplorer = {
        let explorer = NetworkExplorer(source: NetworkPanelModel.sharedSource)
        // A render run draws views offscreen, where the range read in `.task` never starts.
        // Under --demo it is the app's demo traffic, the one the panel and its Usage totals read.
        if RenderPrefill.isRendering {
            explorer.report = DemoMode.isOn ? DemoFixtures.report(range: TrafficRange.today(), now: Date(), scope: .external)
                                            : NetworkDemoData.report(range: TrafficRange.today())
        }
        return explorer
    }()

    func refresh(now: Date = Date()) async {
        guard let interval = range.interval(now: now) else { report = nil; return }
        report = await source.report(TrafficQuery(range: interval, scope: .external, grouping: grouping))
    }

    func lookUpPublicAddress() async {
        guard !DemoMode.isOn else { return }   // demo shows no address of this Mac
        lastLookup = Date()
        publicAddress = await PublicAddressClient(settings: publicSettings).lookup()
    }

    /// Looks up again when on and the last answer is older than `maxAge` (the address rarely changes).
    func lookUpIfDue(maxAge: TimeInterval = 600, now: Date = Date()) async {
        guard publicSettings.enabled, publicSettings.url != nil else { return }
        if let lastLookup, now.timeIntervalSince(lastLookup) < maxAge { return }
        await lookUpPublicAddress()
    }

    /// Rows for the chosen view and range; Live uses the last sample.
    func rows(sample: NetworkSample?) -> [TrafficRow] {
        switch view {
        case .apps: NetworkRows.apps(live: sample?.apps.value, range: range == .live ? nil : report, limit: 50)
        case .sites: NetworkRows.sites(live: sample?.sites.value, range: range == .live ? nil : report, limit: 50)
        case .connections: []
        }
    }
}
