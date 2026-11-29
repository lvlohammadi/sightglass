import Foundation
import SightglassEngine
@testable import SightglassNetwork
import Testing

@Suite struct ArchiveTests {
    @Test func archiveBoundsSitesKeepsTotalsAndRoundTrips() async throws {
        let history = InMemoryTrafficHistory()
        let app = AppRef(key: "app:a", name: "A", kind: .app)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var slices: [TrafficSlice] = []
        for n in 0..<100 {
            let site = Site(key: "addr:203.0.113.\(n)", label: "203.0.113.\(n)", hostName: nil, address: IPAddress("203.0.113.\(n)"),
                            nameSource: nil, role: nil, isEstimated: false)
            slices.append(TrafficSlice(app: app, site: site, interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                                       amount: TrafficAmount(rxBytes: UInt64(1_000 + n), txBytes: 1)))
        }
        await history.record(TrafficBatch(start: t0, end: t0.addingTimeInterval(5), slices: slices,
                                          interfaces: [InterfaceAmount(interface: "en0", displayName: "Wi-Fi", kind: .physical, rxBytes: 200_000, txBytes: 200)],
                                          attributionAvailable: true))
        let archive = await history.archive(maxSlicesPerBucket: 10)
        #expect(archive.buckets.count == 1)
        #expect(archive.buckets[0].slices.count == 11) // 10 busiest sites + one folded "not recorded"
        #expect(archive.buckets[0].slices.contains { $0.site == .notRecorded })

        let data = try JSONEncoder().encode(archive)
        let restored = InMemoryTrafficHistory()
        await restored.restore(try JSONDecoder().decode(TrafficArchive.self, from: data), now: t0.addingTimeInterval(10))
        let range = DateInterval(start: t0.addingTimeInterval(-3600), end: t0.addingTimeInterval(3600))
        let before = await history.report(TrafficQuery(range: range))
        let after = await restored.report(TrafficQuery(range: range))
        #expect(after.apps.first?.amount == before.apps.first?.amount) // per-app total exact
        #expect(after.interfaces.first?.measuredRx == 200_000)
        #expect(after.sites.count == 11)
    }
}
