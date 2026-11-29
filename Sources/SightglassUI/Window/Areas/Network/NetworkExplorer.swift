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
    var publicSettings = PublicAddressSettings()
    private(set) var publicAddress: Reading<PublicAddressInfo> = .unavailable("Public address lookup is off")

    let source: any NetworkFeedSource

    init(source: any NetworkFeedSource) { self.source = source }

    static let shared = NetworkExplorer(source: NetworkPanelModel.sharedSource)

    func refresh(now: Date = Date()) async {
        guard let interval = range.interval(now: now) else { report = nil; return }
        report = await source.report(TrafficQuery(range: interval, scope: .external, grouping: grouping))
    }

    func lookUpPublicAddress() async {
        publicAddress = await PublicAddressClient(settings: publicSettings).lookup()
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
