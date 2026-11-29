import Foundation
import SightglassEngine
@testable import SightglassUI
import Testing

/// Live render of the Network panel from this Mac (SG_RENDER_DIR=… swift test --filter NetworkRender).
@MainActor @Suite struct NetworkRenderTests {
    @Test func renderLivePanel() async throws {
        guard NetworkRender.directory != nil else { return }
        let settings = AppSettings(defaults: UserDefaults(suiteName: "sightglass.render.network") ?? .standard)
        let model = AppModel(settings: settings, sampler: Sampler(sources: .withNetwork()))
        let coordinator = PanelCoordinator(model: model)
        model.start()
        model.viewerAppeared()
        let feed = NetworkPanelModel(source: LiveNetworkSource())
        for tick in 0..<8 {
            await feed.refresh(tick: tick)
            try await Task.sleep(for: .seconds(2))
        }
        await feed.refreshTotals()
        NetworkRender.write(NetworkPanel(model: model, coordinator: coordinator, feed: feed), name: "panel-network", width: Tokens.Space.panelWidth)
    }
}
