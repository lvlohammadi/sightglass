import Foundation
import SightglassEngine
@testable import SightglassNetwork
import Testing

@Suite struct TrafficPeriodTests {
    let app = AppRef(key: "app:a", name: "A", kind: .app)
    let other = AppRef(key: "app:b", name: "B", kind: .app)
    func site(_ host: String) -> Site {
        Site(key: "host:\(host)", label: host, hostName: host, address: nil, nameSource: nil, role: nil, isEstimated: false)
    }
    func batch(_ at: Date, _ app: AppRef, _ host: String, _ bytes: UInt64) -> TrafficBatch {
        TrafficBatch(start: at, end: at.addingTimeInterval(5),
                     slices: [TrafficSlice(app: app, site: site(host), interface: "en0", interfaceKind: .physical, transport: .tcp,
                                           isIPv6: false, amount: TrafficAmount(rxBytes: bytes, txBytes: 0))],
                     interfaces: [InterfaceAmount(interface: "en0", displayName: "Wi-Fi", kind: .physical, rxBytes: bytes, txBytes: 0)],
                     attributionAvailable: true)
    }

    @Test func usageByDayWeekAndMonthAndSiteSightings() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)          // 2027-01-15, a Friday, 08:00 UTC
        let history = InMemoryTrafficHistory()
        await history.record(batch(now.addingTimeInterval(-13 * 86_400), app, "old.example", 1_000))   // this month, not this week
        await history.record(batch(now.addingTimeInterval(-2 * 86_400), app, "mid.example", 2_000))    // this week, not today
        await history.record(batch(now.addingTimeInterval(-3_600), other, "new.example", 3_000))       // today
        await history.record(batch(now.addingTimeInterval(-600), app, "mid.example", 500))             // today, seen again
        let periods = await history.periods(now: now, calendar: calendar)
        #expect(periods.today.apps.map(\.app.key).sorted() == ["app:a", "app:b"])
        #expect(periods.today.apps.first { $0.app == app }?.amount.rxBytes == 500)
        #expect(periods.week.apps.first { $0.app == app }?.amount.rxBytes == 2_500)
        #expect(periods.month.apps.first { $0.app == app }?.amount.rxBytes == 3_500)

        let seen = await history.sightings()
        #expect(seen.map(\.site.label) == ["mid.example", "new.example", "old.example"])
        let mid = seen[0]
        #expect(mid.firstSeen == now.addingTimeInterval(-2 * 86_400))
        #expect(mid.lastSeen == now.addingTimeInterval(-595))
        #expect(mid.amount.rxBytes == 2_500)
        await history.clearSites()
        #expect(await history.sightings().isEmpty)                  // cleared detail is not shown as a site
    }
}
