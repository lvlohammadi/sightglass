import SwiftUI

/// The main window in every area, for the README posters and the wiki (`--gallery`):
/// `readme-window-<area>-<scheme>.png`.
final class ReadmeGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        WindowArea.allCases.map { area in
            GalleryEntry("readme-window-\(area.rawValue)", size: CGSize(width: 1100, height: 700), frame: .mainWindow, galleryOnly: true) { context in
                let state = WindowState()
                let _ = state.area = area
                MainWindowView(model: context.model, coordinator: context.coordinator, state: state)
            }
        }
    }
}
