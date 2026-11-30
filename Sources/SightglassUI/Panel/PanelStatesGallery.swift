import SightglassEngine
import SwiftUI

/// Every module panel in the states a live render never shows, for review in `--render`:
/// `panel-state-<state>-<module>-dark.png` and `-light.png`.
///
/// - **loading**: before the engine's first sample (a model that has not started).
/// - **stale**: sampling paused after a few samples, so the panel shows held figures and the
///   paused status (the module stores of Developer and AI show their own "stale since" chips).
/// - **failed**: an engine with no readable source, so every figure is a dash with its reason.
final class PanelStatesGallery: GalleryEntries {
    @MainActor private static var models: [String: AppModel] = [:]

    @MainActor private static func model(_ state: String, settings: AppSettings) -> AppModel {
        if let model = models[state] { return model }
        let sampler: Sampler
        switch state {
        case "failed": sampler = Sampler(sources: EngineSources(machine: .current()))
        case "stale": sampler = Sampler(sources: .withNetwork())
        default: sampler = Sampler(sources: EngineSources(machine: .current()))
        }
        let model = AppModel(settings: settings, sampler: sampler)
        models[state] = model
        return model
    }

    override class var entries: [GalleryEntry] {
        ["loading", "stale", "failed"].flatMap { state in
            Module.allCases.map { module in
                GalleryEntry("panel-state-\(state)-\(module.rawValue)", prepare: { context in
                    let model = model(state, settings: context.model.settings)
                    guard state != "loading", !model.isStarted else { return }
                    model.start()
                    model.viewerAppeared()
                    if state == "stale" { model.developer.activate(); model.ai.activate() }
                    try? await Task.sleep(for: .seconds(4.5))
                    // The module stores (Developer, AI) say their own state: held figures for
                    // stale, no value and a reason for failed.
                    switch state {
                    case "stale":
                        model.setPaused(true)
                        for store in [model.developer.simulateHook, model.ai.simulateHook] { store(.stale(since: Date().addingTimeInterval(-600))) }
                        try? await Task.sleep(for: .seconds(0.5))
                    case "failed":
                        model.developer.simulate(.unavailable(reason: String(localized: "Docker and git could not be read")))
                        model.ai.simulate(.unavailable(reason: String(localized: "The coding tools' usage files could not be read")))
                    default: break
                    }
                }) { context in
                    PanelRoot(module: module, model: model(state, settings: context.model.settings),
                              coordinator: context.coordinator) { _ in }
                }
            }
        }
    }
}
