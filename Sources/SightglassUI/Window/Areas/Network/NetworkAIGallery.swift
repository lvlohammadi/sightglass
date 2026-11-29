import SwiftUI

/// The Network and AI areas in `--render --gallery`. The panels are drawn by the renderer's module
/// loop; both read the shared models, which a render run fills before the first image.
final class NetworkAIGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [GalleryEntry("area-network", size: CGSize(width: 960, height: 1000), frame: .window, galleryOnly: true) { context in
            NetworkArea(model: context.model).padding(22).environment(\.isInWindow, true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        },
         GalleryEntry("area-ai", size: CGSize(width: 960, height: 1000), frame: .window, galleryOnly: true) { context in
            AIArea(model: context.model).padding(22).environment(\.isInWindow, true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }]
    }
}
