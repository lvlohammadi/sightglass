import Foundation
import SightglassEngine
@testable import SightglassNetwork
import Testing

@Suite struct OwnerNetworkTests {
    let browser = Owner(id: OwnerID(kind: .app, key: "com.example.browser"), name: "Browser", bundlePath: nil)
    let editor = Owner(id: OwnerID(kind: .app, key: "com.example.editor"), name: "Editor", bundlePath: nil)
    let now = Date(timeIntervalSince1970: 1_000)

    func sample(_ apps: Reading<[AppTraffic]>, at: Date) -> NetworkSample {
        NetworkSample(takenAt: at, windowSeconds: 1, interfaces: [], apps: apps, sites: .measured([]), connections: .measured([]),
                      reconciliation: [], unboundAttributed: .zero, sampleCPUSeconds: 0, flowCount: 1)
    }

    func traffic(_ owner: Owner, rx: Double, tx: Double) -> AppTraffic {
        AppTraffic(app: AppRef(owner), amount: .zero, rate: TrafficRate(rxBytesPerSecond: rx, txBytesPerSecond: tx), sites: [], interfaces: [:])
    }

    @Test func ownersGetTheirAppsRateAndZeroWithoutFlows() {
        let owners = [OwnerUsage.empty(owner: browser), .empty(owner: editor)]
        let merged = OwnerNetwork.merge(owners, sample: sample(.measured([traffic(browser, rx: 1_000, tx: 250)]), at: now), now: now)
        #expect(merged[0].networkBytesPerSecond == .measured(1_250))
        #expect(merged[1].networkBytesPerSecond == .measured(0))
        // Nothing else changes.
        #expect(merged.map(\.cpu) == owners.map(\.cpu) && merged.map(\.memoryBytes) == owners.map(\.memoryBytes))
    }

    @Test func noCurrentSampleSaysWhy() {
        let owners = [OwnerUsage.empty(owner: browser)]
        #expect(OwnerNetwork.merge(owners, sample: nil, now: now)[0].networkBytesPerSecond == .unavailable(OwnerNetwork.notRead))
        let old = sample(.measured([traffic(browser, rx: 1, tx: 1)]), at: now.addingTimeInterval(-60))
        #expect(OwnerNetwork.merge(owners, sample: old, now: now)[0].networkBytesPerSecond == .unavailable(OwnerNetwork.notRead))
        let refused = sample(.unavailable("Statistics are not available"), at: now)
        #expect(OwnerNetwork.merge(owners, sample: refused, now: now)[0].networkBytesPerSecond == .unavailable("Statistics are not available"))
    }

    @Test func keyMatchesTheEnginesOwner() {
        #expect(OwnerNetwork.key(browser) == "app:com.example.browser")
    }
}

@Suite struct NetworkScopeTests {
    @Test func unknownScopeIsAnError() throws {
        #expect(throws: (any Error).self) { try NetworkCLI.parse(["--scope", "bogus"]) }
        #expect(throws: Never.self) { try NetworkCLI.parse(["--scope", "lo0"]) }
        #expect(throws: Never.self) { try NetworkCLI.parse(["--scope", "external"]) }
    }
}
