import AppKit
import ObjectiveC
import SwiftUI

/// What a gallery entry gets to build its view: the live model the renderer runs, and the
/// colour scheme being drawn.
@MainActor
struct GalleryContext {
    let model: AppModel
    let coordinator: PanelCoordinator
    let scheme: ColorScheme
}

/// One view `--render` draws, in dark and light, to `<name>-dark.png` and `<name>-light.png`.
@MainActor
struct GalleryEntry {
    enum Frame: Sendable, Equatable {
        /// Drawn by the SwiftUI image renderer on a panel's glass over the wallpaper; the size
        /// is the view's own unless `size` is given.
        case panel
        /// On the wallpaper only, for a view that draws its own card (share card, receipt).
        case bare
        /// Hosted in a real window and captured from the window server, for views the image
        /// renderer cannot draw (forms, lists, scroll views, AppKit controls). Needs `size`.
        case window
        /// Like `window`, framed as the main window (content under a transparent title bar),
        /// to show the top edge exactly as the app does. Needs `size`.
        case mainWindow
    }

    let name: String
    let size: CGSize?
    let frame: Frame
    /// Whether this entry waits for `--gallery` (a minute of history) or is drawn on every `--render`.
    let galleryOnly: Bool
    /// `window` only: the window's title, when it shows one.
    var title: String?
    /// `window` only: the height follows the content at the entry's width.
    var fit: Bool
    /// `window` only: styles the window as the app styles that particular window.
    var configure: (@MainActor (NSWindow) -> Void)?
    /// `window` only: seconds the window draws before the capture, for views that load on appear.
    var settle: TimeInterval?
    let build: @MainActor (GalleryContext) -> AnyView
    /// Awaited before `build`, outside any capture: loads data the view needs (a history read),
    /// so the image shows the loaded view and not its loading state.
    let prepare: (@MainActor (GalleryContext) async -> Void)?

    init<V: View>(_ name: String, size: CGSize? = nil, frame: Frame = .panel, galleryOnly: Bool = false,
                  title: String? = nil, fit: Bool = false, configure: (@MainActor (NSWindow) -> Void)? = nil,
                  settle: TimeInterval? = nil, prepare: (@MainActor (GalleryContext) async -> Void)? = nil,
                  @ViewBuilder build: @escaping @MainActor (GalleryContext) -> V) {
        self.name = name
        self.size = size
        self.frame = frame
        self.galleryOnly = galleryOnly
        self.title = title
        self.fit = fit
        self.configure = configure
        self.settle = settle
        self.prepare = prepare
        self.build = { AnyView(build($0)) }
    }
}

/// Lets any file add views to `--render` without editing `SnapshotRenderer.swift`.
///
/// Subclass `GalleryEntries` in your own file and override `entries`; the renderer finds every
/// subclass at run time:
///
/// ```swift
/// final class DeveloperGallery: GalleryEntries {
///     override class var entries: [GalleryEntry] {
///         [GalleryEntry("area-developer", size: CGSize(width: 900, height: 640), frame: .window) { context in
///             DeveloperView(model: context.model)
///         }]
///     }
/// }
/// ```
///
/// Code that runs before the render can also call `GalleryRegistry.register(_:)`.
@MainActor
class GalleryEntries: NSObject {
    class var entries: [GalleryEntry] { [] }
}

@MainActor
enum GalleryRegistry {
    private static var registered: [GalleryEntry] = []

    static func register(_ entry: GalleryEntry) {
        registered.append(entry)
    }

    /// Every entry: the ones registered by call, then every `GalleryEntries` subclass's, by name.
    /// Two entries with one name keep the first, so a file never overwrites another's image.
    static var all: [GalleryEntry] {
        var seen = Set<String>()
        var out: [GalleryEntry] = []
        for entry in registered + providers.flatMap(\.entries) where seen.insert(entry.name).inserted {
            out.append(entry)
        }
        return out
    }

    /// The `GalleryEntries` subclasses in this module's image (the app executable, or the test
    /// bundle that links it), from the runtime's own subclass enumeration.
    static var providers: [GalleryEntries.Type] {
        objc_enumerateClasses(subclassing: GalleryEntries.self)
            .compactMap { $0 === GalleryEntries.self ? nil : $0 as? GalleryEntries.Type }
            .sorted { NSStringFromClass($0) < NSStringFromClass($1) }
    }
}
