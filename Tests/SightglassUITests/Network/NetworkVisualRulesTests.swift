import Foundation
import SightglassEngine
@testable import SightglassNetwork
@testable import SightglassUI
import Testing

@MainActor @Suite struct NetworkVisualRulesTests {
    func period(_ label: String, _ bytes: UInt64, since: Date?, interfaces: [(String, UInt64)] = [("Wi-Fi", 1)]) -> UsagePeriod {
        UsagePeriod(label: label, total: TrafficAmount(rxBytes: bytes), byInterface: interfaces.map { ($0.0, TrafficAmount(rxBytes: $0.1)) }, since: since)
    }

    @Test func usageHidesPeriodsWithoutOlderHistory() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000) // Friday
        let todayOnly = calendar.startOfDay(for: now).addingTimeInterval(3_600)
        // Everything recorded today: week and month would repeat today's figure.
        let fresh = [period("Today", 10, since: todayOnly), period("Week", 10, since: todayOnly), period("Month", 10, since: todayOnly)]
        #expect(NetworkRows.visibleUsage(fresh, now: now, calendar: calendar).map(\.label) == ["Today"])
        // History from three days ago: the week adds something, the month does not yet.
        let threeDays = now.addingTimeInterval(-3 * 86_400)
        let week = [period("Today", 10, since: todayOnly), period("Week", 30, since: threeDays), period("Month", 30, since: threeDays)]
        let shownWeek = NetworkRows.visibleUsage(week, now: now, calendar: calendar).map(\.label)
        #expect(shownWeek.first == "Today" && shownWeek.contains("Week"))
        // Older history: all three.
        let old = now.addingTimeInterval(-20 * 86_400)
        let all = [period("Today", 10, since: todayOnly), period("Week", 30, since: old), period("Month", 90, since: old)]
        #expect(NetworkRows.visibleUsage(all, now: now, calendar: calendar).map(\.label) == ["Today", "Week", "Month"])
    }

    @Test func interfaceColumnOnlyWithMoreThanOneInterface() {
        #expect(!NetworkRows.showsInterfaces([period("Today", 10, since: nil)]))
        #expect(NetworkRows.showsInterfaces([period("Today", 10, since: nil, interfaces: [("Wi-Fi", 5), ("Ethernet", 5)])]))
    }

    @Test func rowFigureIsTheBarsMeasureAndRateIsSecondary() {
        #expect(NetworkRows.rateText(nil) == "—")
        #expect(NetworkRows.rateText(TrafficRate(rxBytesPerSecond: 0, txBytesPerSecond: 0)) == "—")
        #expect(NetworkRows.rateText(TrafficRate(rxBytesPerSecond: 2_000_000, txBytesPerSecond: 0)).hasPrefix("↓ "))
        let rows = NetworkRows.apps(live: nil, range: NetworkDemoData.report(range: TrafficRange.today()))
        // The bar (share) and the main figure (total) are the same measure: shares follow totals.
        #expect(rows == rows.sorted { $0.total.totalBytes > $1.total.totalBytes })
        #expect(rows.first?.share ?? 0 > rows.last?.share ?? 1)
    }

    @Test func appRowsCarryTheBundleForTheIcon() {
        let owner = Owner(id: OwnerID(kind: .app, key: "com.apple.Safari"), name: "Safari", bundlePath: "/Applications/Safari.app")
        #expect(AppRef(owner).bundlePath == "/Applications/Safari.app")
        let rows = NetworkRows.apps(live: nil, range: NetworkDemoData.report(range: TrafficRange.today()))
        #expect(rows.first { $0.name == "Safari" }?.bundlePath == "/Applications/Safari.app")
        #expect(AppRef.process(named: "curl").bundlePath == nil)
    }

    @Test func demoStatesAreFixtureOnly() {
        let normal = NetworkPanelModel.demo(.normal)
        #expect(normal.rows(.apps).count == 5)
        #expect(normal.link?.routerIPv4 == IPAddress("192.168.1.1"))
        #expect(normal.quality?.routerStats?.rating == .good)
        let offline = NetworkPanelModel.demo(.noConnection)
        #expect(offline.listState(.apps) == "No network connection")
        #expect(offline.link?.primaryInterface == nil)
        let wifiOff = NetworkPanelModel.demo(.wifiOff)
        #expect(wifiOff.link?.wifi?.powerOn == false)
        #expect(NetworkAIGallery.entries.map(\.name).contains("window-network"))
        #expect(NetworkAIGallery.entries.map(\.name).contains("panel-network-wifi-off"))
    }
}
