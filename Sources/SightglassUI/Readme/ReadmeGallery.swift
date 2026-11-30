import SwiftUI

/// The main window in every area, for the README posters and the wiki (`--gallery`):
/// `readme-window-<area>-<scheme>.png`.
final class ReadmeGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        WindowArea.allCases.map { area in
            // History areas load their lanes when they appear: the demo store is filled first,
            // and the window draws long enough for the load to land before the capture.
            GalleryEntry("readme-window-\(area.rawValue)", size: CGSize(width: 1100, height: 700), frame: .mainWindow, galleryOnly: true,
                         settle: [.timeline, .insights, .alerts, .apps].contains(area) ? 8 : nil, prepare: { context in
                let store = context.model.historyStore
                store.open()
                _ = await (store.reader as? DemoHistory)?.ready.value
                if area == .timeline {
                    let vm = TimelineViewModel(source: { store.reader })
                    await vm.load()
                    TimelineArea.preloaded = vm
                }
            }) { context in
                let state = WindowState()
                let _ = state.area = area
                MainWindowView(model: context.model, coordinator: context.coordinator, state: state)
            }
        }
    }
}
