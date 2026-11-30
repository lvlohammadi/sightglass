import SwiftUI

/// The main panels and every Settings section laid out right to left (DESIGN.md 11), for
/// `--render`: `rtl-panel-<module>-*.png` and `rtl-settings-<section>-*.png`.
final class RightToLeftGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        let panels = [Module.overview, .cpu, .memory, .network, .disk, .power].map { module in
            GalleryEntry("rtl-panel-\(module.rawValue)") { context in
                PanelRoot(module: module, model: context.model, coordinator: context.coordinator) { _ in }
                    .environment(\.layoutDirection, .rightToLeft)
            }
        }
        let settings = SettingsSection.allCases.map { section in
            GalleryEntry("rtl-settings-\(section.rawValue)",
                         size: CGSize(width: SettingsRoot.minimumSize.width, height: SettingsRoot.minimumSize.height), frame: .window, title: String(localized: "Sightglass Settings")) { context in
                SettingsRoot(settings: context.model.settings, effective: { nil }, section: section)
                    .environment(\.layoutDirection, .rightToLeft)
            }
        }
        return panels + settings
    }
}
