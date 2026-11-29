import Foundation
import SightglassEngine
@testable import SightglassUI
import Testing

/// Live renders of the Network and AI areas (SG_RENDER_DIR=… swift test --filter AreaRenderTests).
/// The image renderer draws AppKit controls (switches, pickers, fields) as placeholders.
@MainActor @Suite struct AreaRenderTests {
    @Test func renderAreas() async throws {
        guard NetworkRender.directory != nil else { return }
        let settings = AppSettings(defaults: UserDefaults(suiteName: "sightglass.render.areas") ?? .standard)
        let model = AppModel(settings: settings, sampler: Sampler(sources: .withNetwork()))
        model.start()
        model.viewerAppeared()
        let feed = NetworkPanelModel(source: LiveNetworkSource())
        for tick in 0..<6 {
            await feed.refresh(tick: tick)
            try await Task.sleep(for: .seconds(2))
        }
        await feed.refreshTotals()
        let explorer = NetworkExplorer(source: NetworkPanelModel.sharedSource)
        NetworkRender.write(NetworkArea(model: model, feed: feed, explorer: explorer).environment(\.isInWindow, true), name: "area-network", width: 900)
        await model.ai.refresh()
        NetworkRender.write(AIArea(model: model).environment(\.isInWindow, true), name: "area-ai", width: 900)
    }
}
