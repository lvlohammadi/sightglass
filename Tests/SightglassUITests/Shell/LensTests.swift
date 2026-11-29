import SightglassEngine
import Testing
@testable import SightglassUI

@Suite struct LensTests {
    private func usage(_ name: String, bundle: String?, kind: OwnerKind = .app, cpu: Double = 0.2) -> OwnerUsage {
        var u = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: kind, key: bundle ?? name), name: name, bundlePath: bundle))
        u.cpu = .measured(cpu)
        return u
    }

    @Test func theFrontAppIsMatchedByBundleThenByName() {
        let owners = [usage("Code", bundle: "/Applications/Visual Studio Code.app"), usage("Safari", bundle: "/Applications/Safari.app"),
                      usage("Terminal", bundle: nil)]
        #expect(LensSummary.owner(bundlePath: "/Applications/Safari.app", name: "Safari Technology", in: owners)?.owner.name == "Safari")
        #expect(LensSummary.owner(bundlePath: "/Applications/Utilities/Terminal.app", name: "Terminal", in: owners)?.owner.name == "Terminal")
        #expect(LensSummary.owner(bundlePath: "/Applications/Mail.app", name: "Mail", in: owners) == nil)
    }

    @Test func verdictComparesNowWithTheAppsOwnHour() {
        let calm = Array(repeating: Optional(0.05), count: 30)
        #expect(LensSummary.verdict(now: 0.06, hour: calm) == .usual)
        #expect(LensSummary.verdict(now: 0.40, hour: calm) == .higher)
        #expect(LensSummary.verdict(now: 0.12, hour: calm) == .usual)   // more than double, but under 10 points
        let busy = Array(repeating: Optional(0.8), count: 30)
        #expect(LensSummary.verdict(now: 0.1, hour: busy) == .lower)
    }

    @Test func noVerdictWithoutABaselineOrANumber() {
        #expect(LensSummary.verdict(now: 0.5, hour: Array(repeating: 0.1, count: 9)) == .unknown)
        #expect(LensSummary.verdict(now: 0.5, hour: Array(repeating: nil, count: 60)) == .unknown)
        #expect(LensSummary.verdict(now: nil, hour: Array(repeating: 0.1, count: 60)) == .unknown)
    }

    @Test func withoutHistoryTheCardStillShowsNowButNoVerdict() {
        let summary = LensSummary.make(appName: "Safari", bundlePath: "/Applications/Safari.app",
                                       owners: [usage("Safari", bundle: "/Applications/Safari.app")], window: nil)
        #expect(summary.usage?.owner.name == "Safari")
        #expect(summary.hour.isEmpty)
        #expect(summary.verdict == .unknown)
    }
}
