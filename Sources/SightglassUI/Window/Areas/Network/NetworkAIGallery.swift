import SightglassNetwork
import SightglassAI
import SwiftUI

/// The Network and AI views in `--render`. The network ones draw fixture data only
/// (`NetworkDemoData`): in a render run the shared network model is filled from it.
final class NetworkAIGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [GalleryEntry("area-network", size: CGSize(width: 960, height: 1000), frame: .window, galleryOnly: true) { context in
            NetworkArea(model: context.model).padding(22).environment(\.isInWindow, true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        },
         // The Network area inside the main window's own chrome (sidebar, title bar).
         GalleryEntry("window-network", size: CGSize(width: 1100, height: 760), frame: .mainWindow, galleryOnly: true) { context in
            let state = WindowState()
            let _ = state.area = .network
            MainWindowView(model: context.model, coordinator: context.coordinator, state: state)
        },
         // Panel states: still reading, no connection, Wi-Fi off.
         GalleryEntry("panel-network-loading", galleryOnly: true) { context in
            NetworkPanel(model: context.model, coordinator: context.coordinator, feed: loadingModel(), demo: .normal)
        },
         GalleryEntry("panel-network-offline", galleryOnly: true) { context in
            NetworkPanel(model: context.model, coordinator: context.coordinator, feed: .demo(.noConnection), demo: .noConnection)
        },
         GalleryEntry("panel-network-wifi-off", galleryOnly: true) { context in
            NetworkPanel(model: context.model, coordinator: context.coordinator, feed: .demo(.wifiOff), demo: .wifiOff)
        },
         GalleryEntry("area-ai", size: CGSize(width: 960, height: 1000), frame: .window, galleryOnly: true, fit: true) { context in
            AIArea(model: context.model).padding(22).environment(\.isInWindow, true)
                .frame(maxWidth: .infinity, alignment: .top)
        }] + (DemoMode.isOn ? [
            // The same area once Claude Code and Codex usage files may be read (demo data only).
            GalleryEntry("area-ai-allowed", size: CGSize(width: 960, height: 1000), frame: .window, galleryOnly: true, fit: true) { context in
                AIArea(model: context.model, feed: allowedFeed).padding(22).environment(\.isInWindow, true)
                    .frame(maxWidth: .infinity, alignment: .top)
            },
        ] : [])
    }

    /// An AI feed on the demo source with Claude Code and Codex allowed, in its own defaults.
    @MainActor static let allowedFeed: AIPanelModel = {
        let suite = "sightglass.render.ai.allowed"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let feed = AIPanelModel(source: DemoMode.aiSource(), defaults: defaults)
        for tool in [CodingTool.claudeCode, .codex] { feed.consent.set(tool, allowed: true) }
        return feed
    }()

    /// Open, nothing read yet.
    @MainActor static func loadingModel() -> NetworkPanelModel {
        let model = NetworkPanelModel(source: GalleryNetworkSource(), defaults: UserDefaults(suiteName: "sightglass.render.network") ?? .standard)
        model.markShown()
        return model
    }
}
