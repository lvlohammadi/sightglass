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

    @Test func anExcludedOwnerIsUnavailableNotZero() {
        // The excluded app's bytes sit under the "Excluded apps" row, as the monitor folds them.
        let owners = [OwnerUsage.empty(owner: browser), .empty(owner: editor)]
        let folded = AppTraffic(app: PrivacySettings.excludedApp, amount: .zero,
                                rate: TrafficRate(rxBytesPerSecond: 4_000, txBytesPerSecond: 100), sites: [], interfaces: [:])
        let taken = sample(.measured([folded, traffic(editor, rx: 10, tx: 5)]), at: now)
        for excludedApps in [Set(["app:com.example.browser"]), Set(["Browser"])] {      // by key, by name
            let merged = OwnerNetwork.merge(owners, sample: taken, now: now, privacy: PrivacySettings(excludedApps: excludedApps))
            #expect(merged[0].networkBytesPerSecond == .unavailable(OwnerNetwork.excluded))
            #expect(merged[1].networkBytesPerSecond == .measured(15))
        }
        // Without the settings the old behaviour stands.
        #expect(OwnerNetwork.merge(owners, sample: taken, now: now)[0].networkBytesPerSecond == .measured(0))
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

@Suite struct VerifyRoundsTests {
    @Test func roundsSetTheLengthAndLatencyAllowsOneOutlier() {
        #expect(NetworkVerify.repeats(windows: 2) == (costSamples: 4, checks: 2))
        #expect(NetworkVerify.repeats(windows: 30) == (costSamples: 20, checks: 3))
        #expect(NetworkVerify.latencyPasses([0.0004, 0.0009, 0.012]))       // one slow reply in three
        #expect(!NetworkVerify.latencyPasses([0.004, 0.003, 0.0001]))       // median over 2 ms
        #expect(!NetworkVerify.latencyPasses([]))
    }
}

@Suite struct IdleFlowSourceTests {
    /// Making the source does not subscribe to flow events; the first poll does.
    @Test func theStatisticsInterfaceOpensOnTheFirstPoll() {
        let source = NStatFlowSource()
        #expect(!source.isOpen)
        _ = source.poll()
        #expect(source.isOpen)
    }
}

@Suite struct OwnerLookupCacheTests {
    /// The classifier's caches outlive a sweep, so the next sweep for a new pid reuses them.
    @Test func classifierCachesSurviveBetweenSweeps() {
        let lookup = EngineOwnerLookup()
        _ = lookup.owner(of: getpid(), processName: ProcessInfo.processInfo.processName)
        let after = lookup.classifierBundleCacheCount
        #expect(after > 0)
        _ = lookup.owner(of: 999_999, processName: "gone")      // a miss sweeps again (after 5 s) or not; never resets
        #expect(lookup.classifierBundleCacheCount >= after)
    }
}
