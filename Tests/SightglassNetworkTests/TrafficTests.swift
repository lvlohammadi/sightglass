import Foundation
import SightglassEngine
@testable import SightglassNetwork
import Testing

@Suite struct SiteTests {
    @Test func namesComeOnlyFromThisMacWithPrecedence() {
        let book = NameBook()
        let a = IPAddress("93.184.216.34")!
        book.record("hosts.example", for: a, source: .hostsFile)
        #expect(book.name(for: a)?.name == "hosts.example")
        book.record("Observed.Example.", for: a, source: .observedOnThisMac)
        #expect(book.name(for: a)?.name == "observed.example")
        book.record("weaker.example", for: a, source: .hostsFile)
        #expect(book.name(for: a)?.source == .observedOnThisMac)
        book.clear()
        #expect(book.name(for: a) == nil)
    }

    @Test func hostsFileParsing() {
        let book = NameBook()
        book.loadHosts("""
        ##
        # comment line
        127.0.0.1\tlocalhost
        10.0.0.5   build-box  build-box.lan  # trailing comment
        not-an-address   foo
        """)
        #expect(book.name(for: IPAddress("10.0.0.5")!)?.name == "build-box")
        #expect(book.name(for: IPAddress("127.0.0.1")!)?.name == "localhost")
        #expect(book.count == 2)
    }

    @Test func theFirstHostsLineForAnAddressNamesIt() {
        // Development names added under the stock entry must not relabel every loopback flow.
        let book = NameBook()
        book.loadHosts("""
        127.0.0.1	localhost
        127.0.0.1	shop.example.test
        127.0.0.1	api.example.test
        ::1	localhost
        """)
        #expect(book.name(for: IPAddress("127.0.0.1")!)?.name == "localhost")
        #expect(SiteResolver(names: book).site(for: meta(remote: "127.0.0.1", interface: "lo0")).label == "localhost")
        // A name this Mac resolved still replaces an earlier one of the same kind.
        let a = IPAddress("93.184.216.34")!
        book.record("old.example", for: a, source: .observedOnThisMac)
        book.record("new.example", for: a, source: .observedOnThisMac)
        #expect(book.name(for: a)?.name == "new.example")
    }

    @Test func siteFallsBackToTheAddressAndNeverGuesses() {
        let resolver = SiteResolver(names: NameBook())
        let site = resolver.site(for: meta(remote: "93.184.216.34"))
        #expect(site.label == "93.184.216.34")
        #expect(site.hostName == nil)
        #expect(site.isEstimated == false)
        #expect(site.nameSource == nil)
    }

    @Test func rolesLabelRouterDNSLocalAndProxyAssigned() {
        let roles = NetworkRoles(localAddresses: [IPAddress("192.168.50.35")!], routers: [IPAddress("192.168.50.1")!],
                                 dnsServers: [IPAddress("192.168.50.1")!], tunnelServers: [IPAddress("203.0.113.9")!],
                                 tunnelInterfaces: ["utun7"])
        let r = SiteResolver(names: NameBook(), roles: roles)
        #expect(r.site(for: meta(remote: "192.168.50.1")).role == .router)
        #expect(r.site(for: meta(remote: "192.168.50.20")).role == .localNetwork)
        #expect(r.site(for: meta(remote: "127.0.0.1", interface: "lo0")).role == .thisMac)
        let tunnelServer = r.site(for: meta(remote: "203.0.113.9"))
        #expect(tunnelServer.role == .tunnelServer && tunnelServer.isEstimated)
        // 198.18/15 through the tunnel is a stand-in address; on a physical interface it is not called that.
        #expect(r.site(for: meta(remote: "198.18.0.14", interface: "utun7")).role == .proxyAssigned)
        #expect(r.site(for: meta(remote: "198.18.0.14", interface: "en0")).role == nil)
        #expect(r.site(for: meta(remote: "0.0.0.0")).role == .unconnected)
    }

    @Test(arguments: [
        ("www.example.com", "example.com"), ("example.com", "example.com"), ("a.b.c.example.co.uk", "example.co.uk"),
        ("cdn.example.com.au", "example.com.au"), ("foo.github.io", "foo.github.io"), ("x.y.foo.github.io", "foo.github.io"),
        ("api.example.co.ir", "example.co.ir"), ("WWW.Example.COM.", "example.com"),
    ])
    func registrableDomain(host: String, expected: String) {
        #expect(RegistrableDomain.of(host) == expected)
    }

    @Test func registrableDomainRejectsAddressesAndBareSuffixes() {
        #expect(RegistrableDomain.of("10.0.0.1") == nil)
        #expect(RegistrableDomain.of("co.uk") == nil)
        #expect(RegistrableDomain.of("localhost") == nil)
    }

    @Test func domainGroupingIsMarkedEstimatedAndKeepsFullNames() {
        let book = NameBook()
        book.record("www.example.com", for: IPAddress("93.184.216.34")!, source: .observedOnThisMac)
        book.record("img.example.com", for: IPAddress("93.184.216.35")!, source: .observedOnThisMac)
        let r = SiteResolver(names: book)
        let app = AppRef(key: "app:x", name: "X", kind: .app)
        let slices = ["93.184.216.34", "93.184.216.35"].map { address in
            TrafficSlice(app: app, site: r.site(for: meta(remote: address)), interface: "en0", interfaceKind: .physical,
                         transport: .tcp, isIPv6: false, amount: TrafficAmount(rxBytes: 100, txBytes: 10))
        }
        let full = TrafficReport.build(range: DateInterval(start: .distantPast, end: .distantFuture), covered: nil, windowSeconds: nil,
                                       slices: slices, interfaces: [], scope: .external, grouping: .fullName, attributionAvailable: true)
        #expect(full.sites.count == 2)
        #expect(full.sites.allSatisfy { !$0.site.isEstimated })
        let grouped = TrafficReport.build(range: DateInterval(start: .distantPast, end: .distantFuture), covered: nil, windowSeconds: nil,
                                          slices: slices, interfaces: [], scope: .external, grouping: .registrableDomain, attributionAvailable: true)
        #expect(grouped.sites.count == 1)
        #expect(grouped.sites[0].site.label == "example.com")
        #expect(grouped.sites[0].site.isEstimated)
        #expect(grouped.sites[0].memberNames == ["img.example.com", "www.example.com"])
        #expect(grouped.sites[0].amount.rxBytes == 200)
    }

    @Test func aDomainsOwnHostGroupsWithItsSubdomains() {
        let book = NameBook()
        book.record("example.com", for: IPAddress("93.184.216.34")!, source: .observedOnThisMac)
        book.record("www.example.com", for: IPAddress("93.184.216.35")!, source: .observedOnThisMac)
        let r = SiteResolver(names: book)
        let app = AppRef(key: "app:x", name: "X", kind: .app)
        let slices = ["93.184.216.34", "93.184.216.35"].map { address in
            TrafficSlice(app: app, site: r.site(for: meta(remote: address)), interface: "en0", interfaceKind: .physical,
                         transport: .tcp, isIPv6: false, amount: TrafficAmount(rxBytes: 100, txBytes: 10))
        }
        let grouped = TrafficReport.build(range: DateInterval(start: .distantPast, end: .distantFuture), covered: nil, windowSeconds: nil,
                                          slices: slices, interfaces: [], scope: .external, grouping: .registrableDomain, attributionAvailable: true)
        #expect(grouped.sites.count == 1)
        #expect(grouped.sites[0].site.key == "domain:example.com")
        #expect(grouped.sites[0].memberNames == ["example.com", "www.example.com"])
        #expect(grouped.sites[0].amount.rxBytes == 200)
        #expect(grouped.apps[0].sites.count == 1)
        let once = SiteGrouping.registrableDomain.group(slices[0].site)
        #expect(SiteGrouping.registrableDomain.group(once) == once)
    }
}

@Suite struct InvariantTests {
    static let interfaces: [(String, InterfaceKind)] = [("en0", .physical), ("utun7", .tunnel), ("lo0", .loopback), ("en5", .physical)]

    /// Random slices and interface counters from a fixed seed.
    static func randomWindow(_ g: inout SeededGenerator) -> ([TrafficSlice], [InterfaceAmount]) {
        let apps = (0..<6).map { AppRef(key: "app:\($0)", name: "App \($0)", kind: .app) }
        let sites = (0..<9).map { Site(key: "addr:203.0.113.\($0)", label: "203.0.113.\($0)", hostName: nil, address: IPAddress("203.0.113.\($0)"),
                                       nameSource: nil, role: nil, isEstimated: false) }
        var slices: [TrafficSlice] = []
        var perInterface: [String: (UInt64, UInt64)] = [:]
        for _ in 0..<Int.random(in: 0...40, using: &g) {
            let i = interfaces.randomElement(using: &g)!
            let rx = UInt64.random(in: 0...5_000_000, using: &g), tx = UInt64.random(in: 0...2_000_000, using: &g)
            slices.append(TrafficSlice(app: apps.randomElement(using: &g)!, site: sites.randomElement(using: &g)!, interface: i.0,
                                       interfaceKind: i.1, transport: Bool.random(using: &g) ? .tcp : .udp, isIPv6: Bool.random(using: &g),
                                       amount: TrafficAmount(rxBytes: rx, txBytes: tx, rxPackets: rx / 1400, txPackets: tx / 1400)))
            perInterface[i.0, default: (0, 0)].0 += rx
            perInterface[i.0, default: (0, 0)].1 += tx
        }
        // Interface counters: the attributed bytes plus a random, sometimes negative, remainder.
        let amounts = interfaces.map { name, kind -> InterfaceAmount in
            let a = perInterface[name] ?? (0, 0)
            let extraRx = Int64.random(in: -10_000...3_000_000, using: &g), extraTx = Int64.random(in: -10_000...1_000_000, using: &g)
            return InterfaceAmount(interface: name, displayName: name, kind: kind,
                                   rxBytes: UInt64(max(0, Int64(a.0) + extraRx)), txBytes: UInt64(max(0, Int64(a.1) + extraTx)))
        }
        return (slices, amounts)
    }

    @Test func perAppPlusRemainderEqualsInterfaceCountersExactly() {
        var g = SeededGenerator(seed: 0x5167_6c61_7373)
        for _ in 0..<500 {
            let (slices, amounts) = Self.randomWindow(&g)
            for scope in [InterfaceScope.external, .physical, .tunnel, .loopback, .all, .interface("en0")] {
                let report = TrafficReport.build(range: DateInterval(start: .distantPast, end: .distantFuture), covered: nil, windowSeconds: 1,
                                                 slices: slices, interfaces: amounts, scope: scope, grouping: .fullName, attributionAvailable: true)
                for r in report.interfaces {
                    let perApp = report.apps.reduce(UInt64(0)) { $0 + ($1.interfaces[r.interface]?.rxBytes ?? 0) }
                    let perAppTx = report.apps.reduce(UInt64(0)) { $0 + ($1.interfaces[r.interface]?.txBytes ?? 0) }
                    #expect(Int64(perApp) + r.remainderRx == Int64(r.measuredRx))
                    #expect(Int64(perAppTx) + r.remainderTx == Int64(r.measuredTx))
                    #expect(perApp == r.attributedRx)
                }
                // Every counted byte is in exactly one app row and one site row.
                let appTotal = report.apps.reduce(UInt64(0)) { $0 + $1.amount.totalBytes }
                let siteTotal = report.sites.reduce(UInt64(0)) { $0 + $1.amount.totalBytes }
                #expect(appTotal == report.attributed.totalBytes)
                #expect(siteTotal == appTotal)
                let expected = slices.filter { scope.includes($0.interface, kind: $0.interfaceKind) }.reduce(UInt64(0)) { $0 + $1.amount.totalBytes }
                #expect(appTotal == expected)
            }
        }
    }

    @Test func historyTotalsEqualTheSumOfWindows() async {
        var g = SeededGenerator(seed: 42)
        let history = InMemoryTrafficHistory()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var expectedRx: UInt64 = 0
        var expectedInterfaceRx: [String: UInt64] = [:]
        for n in 0..<400 {
            let (slices, amounts) = Self.randomWindow(&g)
            let s = start.addingTimeInterval(Double(n) * 5)
            await history.record(TrafficBatch(start: s, end: s.addingTimeInterval(5), slices: slices, interfaces: amounts, attributionAvailable: true))
            expectedRx += slices.filter { $0.interfaceKind != .loopback }.reduce(0) { $0 + $1.amount.rxBytes }
            for a in amounts { expectedInterfaceRx[a.interface, default: 0] += a.rxBytes }
        }
        let report = await history.report(TrafficQuery(range: DateInterval(start: start, end: start.addingTimeInterval(3 * 3600))))
        #expect(report.attributed.rxBytes == expectedRx)
        for r in report.interfaces {
            #expect(r.measuredRx == expectedInterfaceRx[r.interface])
            #expect(Int64(r.attributedRx) + r.remainderRx == Int64(r.measuredRx))
        }
        #expect(report.covered?.start == start)
    }

    @Test func oldMinutesRollUpIntoHoursWithoutLosingBytes() async {
        let history = InMemoryTrafficHistory(fineSpan: 3600, maximumAge: 10 * 24 * 3600)
        let app = AppRef(key: "app:a", name: "A", kind: .app)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        for n in 0..<(6 * 60) {
            let s = t0.addingTimeInterval(Double(n) * 60)
            await history.record(TrafficBatch(start: s, end: s.addingTimeInterval(60), slices: [
                TrafficSlice(app: app, site: .notRecorded, interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                             amount: TrafficAmount(rxBytes: 1_000, txBytes: 1))],
                interfaces: [InterfaceAmount(interface: "en0", displayName: "Wi-Fi", kind: .physical, rxBytes: 1_100, txBytes: 2)],
                attributionAvailable: true))
        }
        #expect(await history.bucketCount < 6 * 60)
        let report = await history.report(TrafficQuery(range: DateInterval(start: t0.addingTimeInterval(-3600), end: t0.addingTimeInterval(7 * 3600))))
        #expect(report.attributed.rxBytes == 360_000)
        #expect(report.interfaces.first?.measuredRx == 396_000)
        #expect(report.interfaces.first?.remainderRx == 36_000)
    }

    @Test func minutesThatAgeTogetherAllReachTheirHour() async {
        // Recorded only while a view shows the network, then nothing for hours: every minute of
        // the hour passes the limit in the same compaction, the hour's first minute among them.
        let history = InMemoryTrafficHistory(fineSpan: 3600, maximumAge: 10 * 24 * 3600)
        let app = AppRef(key: "app:a", name: "A", kind: .app)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000) // on the hour
        func batch(_ start: Date) -> TrafficBatch {
            TrafficBatch(start: start, end: start.addingTimeInterval(5), slices: [
                TrafficSlice(app: app, site: .notRecorded, interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                             amount: TrafficAmount(rxBytes: 1_000, txBytes: 1))],
                interfaces: [InterfaceAmount(interface: "en0", displayName: "Wi-Fi", kind: .physical, rxBytes: 1_100, txBytes: 2)],
                attributionAvailable: true)
        }
        for n in 0..<40 { await history.record(batch(t0.addingTimeInterval(Double(n) * 60))) }
        await history.record(batch(t0.addingTimeInterval(5 * 3600)))
        #expect(await history.bucketCount == 4)                     // three quarter hours and the last minute
        let report = await history.report(TrafficQuery(range: DateInterval(start: t0.addingTimeInterval(-3600), end: t0.addingTimeInterval(6 * 3600))))
        #expect(report.attributed.rxBytes == 41_000)
        #expect(report.interfaces.first?.measuredRx == 45_100)
    }

    @Test func privacyExclusionKeepsTotalsAndDropsSites() async {
        let privacy = PrivacySettings(siteHistory: .keep, excludedApps: ["Secret App"])
        let secret = AppRef(key: "app:secret", name: "Secret App", kind: .app)
        let site = Site(key: "name:private.example", label: "private.example", hostName: "private.example", address: nil,
                        nameSource: .observedOnThisMac, role: nil, isEstimated: false)
        let slice = TrafficSlice(app: secret, site: site, interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                                 amount: TrafficAmount(rxBytes: 500, txBytes: 50))
        let shown = privacy.apply(to: slice)
        #expect(shown.app == PrivacySettings.excludedApp)
        #expect(shown.site == .notRecorded)
        #expect(shown.amount == slice.amount)
        #expect(PrivacySettings(siteHistory: .off).forHistory(slice).site == .notRecorded)
        #expect(PrivacySettings(siteHistory: .off).forHistory(slice).app == secret)
    }

    @Test func clearingAndRetentionDropSitesButKeepBytes() async {
        let history = InMemoryTrafficHistory()
        let app = AppRef(key: "app:a", name: "A", kind: .app)
        let site = Site(key: "addr:203.0.113.1", label: "203.0.113.1", hostName: nil, address: IPAddress("203.0.113.1"),
                        nameSource: nil, role: nil, isEstimated: false)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for hoursAgo in [30.0, 2.0] {
            let s = now.addingTimeInterval(-hoursAgo * 3600)
            await history.record(TrafficBatch(start: s, end: s.addingTimeInterval(5), slices: [
                TrafficSlice(app: app, site: site, interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                             amount: TrafficAmount(rxBytes: 10, txBytes: 1))], interfaces: [], attributionAvailable: true))
        }
        let range = DateInterval(start: now.addingTimeInterval(-40 * 3600), end: now)
        await history.applyRetention(PrivacySettings(siteHistory: .hours(24)), now: now)
        var report = await history.report(TrafficQuery(range: range))
        #expect(report.attributed.rxBytes == 20)
        #expect(Set(report.sites.map(\.site.key)) == ["addr:203.0.113.1", "not-recorded"])
        await history.clearSites()
        report = await history.report(TrafficQuery(range: range))
        #expect(report.sites.map(\.site.key) == ["not-recorded"])
        #expect(report.attributed.rxBytes == 20)
        await history.clearAll()
        report = await history.report(TrafficQuery(range: range))
        #expect(report.attributed.rxBytes == 0)
    }

    @Test func rangesForDayWeekMonth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC
        #expect(TrafficRange.today(now: now, calendar: calendar).start == calendar.startOfDay(for: now))
        #expect(TrafficRange.thisMonth(now: now, calendar: calendar).start == Date(timeIntervalSince1970: 1_798_761_600))
        #expect(TrafficRange.thisWeek(now: now, calendar: calendar).end == now)
        #expect(TrafficRange.last(3600, now: now).duration == 3600)
    }
}

@Suite struct MonitorTests {
    @Test func endToEndAttributionAndRemainder() async throws {
        let flows = ScriptedFlowSource()
        let interfaces = ScriptedInterfaces()
        let clock = StepClock()
        let owners = FixedOwners(table: [100: owner("com.example.browser", "Browser"), 200: owner("com.example.chat", "Chat")])
        let monitor = NetworkMonitor(flows: flows, interfaces: interfaces, owners: owners, clock: clock, loadHostsFile: false)
        let browser = meta(pid: 100, name: "Browser", remote: "203.0.113.5")
        let chat = meta(pid: 200, name: "Chat", remote: "203.0.113.6", interface: "utun7", index: 26)

        flows.push([obs(1, browser, rx: 1_000, tx: 100)])
        interfaces.push([("en0", .physical, 10_000, 5_000), ("utun7", .tunnel, 0, 0), ("lo0", .loopback, 0, 0)])
        let first = await monitor.sample()
        #expect(first.apps.value == nil)
        #expect(first.apps.reason?.contains("baseline") == true)

        clock.advance(2)
        flows.push([obs(1, browser, rx: 51_000, tx: 2_100), obs(2, chat, rx: 4_000, tx: 400, closed: true)])
        interfaces.push([("en0", .physical, 63_000, 7_500), ("utun7", .tunnel, 4_300, 450), ("lo0", .loopback, 0, 0)])
        let s = await monitor.sample()
        let apps = try #require(s.apps.value)
        #expect(apps.map(\.app.name) == ["Browser", "Chat"])
        #expect(apps[0].amount.rxBytes == 50_000)
        #expect(apps[0].rate?.rxBytesPerSecond == 25_000)
        #expect(apps[1].amount.rxBytes == 4_000)
        let en0 = try #require(s.reconciliation.first { $0.interface == "en0" })
        #expect(en0.measuredRx == 53_000 && en0.attributedRx == 50_000 && en0.remainderRx == 3_000)
        let utun = try #require(s.reconciliation.first { $0.interface == "utun7" })
        #expect(utun.remainderRx == 300 && utun.remainderTx == 50)
        let connections = try #require(s.connections.value)
        #expect(connections.count == 2)
        #expect(connections.first { $0.id == FlowID(2) }?.isClosed == true)

        // The same window is in history.
        let report = await monitor.store.report(TrafficQuery(range: DateInterval(start: .distantPast, end: .distantFuture)))
        #expect(report.attributed.rxBytes == 54_000)
        #expect(report.interfaces.first { $0.interface == "en0" }?.remainderRx == 3_000)
    }

    @Test func unavailableFlowSourceIsUnavailableNotZero() async throws {
        let flows = ScriptedFlowSource()
        let interfaces = ScriptedInterfaces()
        let clock = StepClock()
        let monitor = NetworkMonitor(flows: flows, interfaces: interfaces, owners: FixedOwners(table: [:]), clock: clock, loadHostsFile: false)
        flows.pushUnavailable("The system network statistics interface could not be loaded on this macOS")
        interfaces.push([("en0", .physical, 1_000, 1_000)])
        _ = await monitor.sample()
        clock.advance(1)
        flows.pushUnavailable("The system network statistics interface could not be loaded on this macOS")
        interfaces.push([("en0", .physical, 9_000, 2_000)])
        let s = await monitor.sample()
        #expect(s.apps.value == nil)
        #expect(s.sites.value == nil)
        #expect(s.connections.value == nil)
        #expect(s.apps.reason == "The system network statistics interface could not be loaded on this macOS")
        // Interface counters are still measured; nothing is attributed and that is said, not hidden.
        let en0 = try #require(s.reconciliation.first)
        #expect(en0.measuredRx == 8_000)
        #expect(en0.attributedRx == 0)
        #expect(en0.attributionAvailable == false)
        let report = await monitor.store.report(TrafficQuery(range: DateInterval(start: .distantPast, end: .distantFuture)))
        #expect(report.attributionAvailable == false)
    }

    @Test func monitorWithMissingFrameworkReportsUnavailable() async {
        let interfaces = ScriptedInterfaces()
        interfaces.push([("en0", .physical, 1, 1)])
        interfaces.push([("en0", .physical, 2, 2)])
        let monitor = NetworkMonitor(flows: NStatFlowSource(frameworkPath: "/nonexistent"), interfaces: interfaces,
                                     owners: FixedOwners(table: [:]), loadHostsFile: false)
        _ = await monitor.sample()
        let s = await monitor.sample()
        #expect(s.apps.value == nil)
        #expect(s.apps.reason?.contains("could not be loaded") == true)
    }

    @Test func unconnectedUDPIsPlacedByItsMedium() {
        let wifi = meta(transport: .udp, remote: "0.0.0.0", interface: nil, medium: .wifi)
        #expect(NetworkMonitor.interface(for: wifi, media: [.wifi: "en0"]) == "en0")
        let mixed = meta(transport: .udp, remote: "0.0.0.0", interface: nil, medium: nil)
        #expect(NetworkMonitor.interface(for: mixed, media: [.wifi: "en0"]) == NetworkMonitor.unboundInterface)
        let bound = meta(interface: "utun7")
        #expect(NetworkMonitor.interface(for: bound, media: [.wifi: "en0"]) == "utun7")
    }

    @Test func delegatedSocketIsChargedToTheEffectiveProcess() {
        var m = meta(pid: 300, name: "nsurlsessiond")
        m.effectivePid = 100
        let resolver = AppResolver(lookup: FixedOwners(table: [100: owner("com.example.app", "Example"), 300: owner("nsurlsessiond", "nsurlsessiond", kind: .system)]))
        #expect(resolver.app(for: m).name == "Example")
        m.effectivePid = 300
        #expect(resolver.app(for: m).name == "nsurlsessiond")
        let gone = meta(pid: 999, name: "curl")
        #expect(resolver.app(for: gone) == AppRef.process(named: "curl"))
    }
}
