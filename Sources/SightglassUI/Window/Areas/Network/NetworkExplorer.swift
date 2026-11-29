import Foundation
import Observation
import SightglassEngine
import SightglassNetwork

/// The window's traffic explorer: one set of data, three views, a range.
@MainActor @Observable
final class NetworkExplorer {
    enum View: String, CaseIterable { case apps = "Apps", sites = "Sites", connections = "Connections" }
    enum Range: String, CaseIterable {
        case live = "Live", today = "Today", week = "Week", month = "Month"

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
    var publicSettings = PublicAddressSettings() {
        didSet {
            defaults.set(publicSettings.enabled, forKey: Self.enabledKey)
            defaults.set(publicSettings.url?.absoluteString, forKey: Self.urlKey)
            if publicSettings != oldValue { lastLookup = nil; publicAddress = .unavailable(publicSettings.enabled ? "Not looked up yet" : "Public address lookup is off") }
        }
    }
    private(set) var publicAddress: Reading<PublicAddressInfo> = .unavailable("Public address lookup is off")
    @ObservationIgnored private var lastLookup: Date?
    @ObservationIgnored private let defaults: UserDefaults
    static let enabledKey = "network.publicAddress.enabled.v1"
    static let urlKey = "network.publicAddress.url.v1"

    /// Lookup services the owner can pick; each answers a GET with JSON this module reads.
    /// None is called until the switch is on and one is chosen.
    static let services: [(name: String, url: URL)] = [
        ("ipinfo.io", URL(string: "https://ipinfo.io/json")!),
        ("ipapi.co", URL(string: "https://ipapi.co/json/")!),
        ("ifconfig.co", URL(string: "https://ifconfig.co/json")!),
    ]

    let source: any NetworkFeedSource

    init(source: any NetworkFeedSource, defaults: UserDefaults = .standard) {
        self.source = source
        self.defaults = defaults
        publicSettings = PublicAddressSettings(enabled: defaults.bool(forKey: Self.enabledKey),
                                               url: defaults.string(forKey: Self.urlKey).flatMap(URL.init(string:)))
    }

    static let shared = NetworkExplorer(source: NetworkPanelModel.sharedSource)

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
