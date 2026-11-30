import SwiftUI

/// Every Settings section in `--render`, at the window's default size and at its minimum,
/// so clipping shows up in the images: `settings-<section>[-min]-dark.png` and `-light.png`.
final class SettingsGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        let full = CGSize(width: 820, height: 620)
        let minimum = CGSize(width: SettingsRoot.minimumSize.width, height: SettingsRoot.minimumSize.height)
        return SettingsSection.allCases.flatMap { section in
            [full, minimum].map { size in
                let name = "settings-\(section.rawValue)" + (size == minimum ? "-min" : "")
                return GalleryEntry(name, size: size, frame: .window, title: String(localized: "Sightglass Settings")) { context in
                    SettingsRoot(settings: context.model.settings, effective: { nil }, section: section,
                                 expanded: section == .menuBar ? [.overview] : [])
                }
            }
        }
    }
}
