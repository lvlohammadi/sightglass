import Foundation
import SightglassEngine
@testable import SightglassUI
import Testing

/// Live render of the AI panel from this Mac (SG_RENDER_DIR=… swift test --filter AIRenderTests).
@MainActor @Suite struct AIRenderTests {
    @Test func renderLivePanel() async throws {
        guard NetworkRender.directory != nil else { return }
        let settings = AppSettings(defaults: UserDefaults(suiteName: "sightglass.render.ai") ?? .standard)
        let model = AppModel(settings: settings, sampler: Sampler(sources: .withNetwork()))
        model.start()
        model.viewerAppeared()
        await model.ai.refresh()
        try await Task.sleep(for: .seconds(4))
        NetworkRender.write(AIPanel(model: model, coordinator: PanelCoordinator(model: model)), name: "panel-ai")
    }
}
