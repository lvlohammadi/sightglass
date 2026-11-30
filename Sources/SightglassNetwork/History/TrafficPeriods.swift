import Foundation

/// When a site was first and last seen in the recorded traffic, and how much it carried.
public struct SiteSighting: Sendable, Codable, Equatable, Identifiable {
    /// The site, grouped as asked.
    public var site: Site
    /// Start of the earliest recorded window with traffic to it.
    public var firstSeen: Date
    /// End of the latest recorded window with traffic to it.
    public var lastSeen: Date
    /// Every byte to and from it in the recorded traffic.
    public var amount: TrafficAmount
    /// The site's key.
    public var id: String { site.key }
}

/// Network use by app for today, this week and this month (DESIGN 8.2), from recorded traffic.
public struct TrafficPeriods: Sendable, Equatable {
    /// From local midnight to now.
    public var today: TrafficReport
    /// From the start of the calendar week to now.
    public var week: TrafficReport
    /// From the first of the month to now.
    public var month: TrafficReport
}

extension TrafficHistory {
    /// Totals by app (and by site) for today, this week and this month.
    public func periods(now: Date = Date(), calendar: Calendar = .current, scope: InterfaceScope = .external,
                        grouping: SiteGrouping = .fullName) async -> TrafficPeriods {
        TrafficPeriods(
            today: await report(TrafficQuery(range: TrafficRange.today(now: now, calendar: calendar), scope: scope, grouping: grouping)),
            week: await report(TrafficQuery(range: TrafficRange.thisWeek(now: now, calendar: calendar), scope: scope, grouping: grouping)),
            month: await report(TrafficQuery(range: TrafficRange.thisMonth(now: now, calendar: calendar), scope: scope, grouping: grouping)))
    }
}

extension InMemoryTrafficHistory {
    /// First and last seen per site over everything recorded, most recently seen first. Sites
    /// whose detail was cleared or aged out show as "not recorded" and are left out.
    public func sightings(scope: InterfaceScope = .external, grouping: SiteGrouping = .fullName) -> [SiteSighting] {
        var found: [String: SiteSighting] = [:]
        for window in windows() {
            for slice in window.slices where scope.includes(slice.interface, kind: slice.interfaceKind) && slice.amount.totalBytes > 0 {
                let site = grouping.group(slice.site)
                guard site.key != Site.notRecorded.key else { continue }
                if var known = found[site.key] {
                    known.firstSeen = min(known.firstSeen, window.first)
                    known.lastSeen = max(known.lastSeen, window.last)
                    known.amount += slice.amount
                    found[site.key] = known
                } else {
                    found[site.key] = SiteSighting(site: site, firstSeen: window.first, lastSeen: window.last, amount: slice.amount)
                }
            }
        }
        return found.values.sorted { $0.lastSeen != $1.lastSeen ? $0.lastSeen > $1.lastSeen : $0.site.key < $1.site.key }
    }
}
