import Darwin
import Foundation
import SightglassEngine
@testable import SightglassUI
import Testing

/// What the network and AI feeds cost while a view is open, 60 s each (SG_COST=1 swift test --filter FeedCostTests).
/// Process CPU from rusage; the app's own sampler runs in every phase, so phase minus baseline is the feeds' cost.
@MainActor @Suite struct FeedCostTests {
    static func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    func measure(_ seconds: Double) async -> Double {
        let c0 = Self.cpu(), t0 = Date()
        try? await Task.sleep(for: .seconds(seconds))
        return (Self.cpu() - c0) / Date().timeIntervalSince(t0) * 100
    }

    @Test func feedCost() async {
        guard ProcessInfo.processInfo.environment["SG_COST"] != nil else { return }
        let settings = AppSettings(defaults: UserDefaults(suiteName: "sightglass.cost") ?? .standard)
        let model = AppModel(settings: settings, sampler: Sampler(sources: .withNetwork()))
        model.start()
        model.viewerAppeared()
        try? await Task.sleep(for: .seconds(5))
        let base = await measure(60)
        let network = NetworkPanelModel(source: LiveNetworkSource())
        network.activate()
        let panel = await measure(60)
        model.ai.activate()
        let explorer = NetworkExplorer(source: NetworkPanelModel.sharedSource)
        let window = await measure(60)
        _ = explorer
        network.deactivate()
        model.ai.deactivate()
        print(String(format: "COST baseline %.2f%%  network panel feed %.2f%%  network+AI feeds %.2f%% (share of one core, debug build)", base, panel, window))
    }
}
