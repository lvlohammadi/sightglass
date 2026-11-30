import SwiftUI

/// Settings controls in the states a plain render of a section does not show:
/// `settings-control-<name>-dark.png` and `-light.png`.
final class SettingsControlsGallery: GalleryEntries {
    /// Defaults that are thrown away, so a render never changes the user's choices.
    @MainActor private static func scratch(_ name: String) -> UserDefaults {
        let suite = "sightglass.render.settings.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @MainActor private static let shortcuts = GlobalShortcut(registrar: GalleryRegistrar(), defaults: scratch("shortcuts"))

    @MainActor private static func sync(_ status: SettingsSync.Status) -> SettingsSync {
        let sync = SettingsSync(defaults: scratch("sync"), domainName: "sightglass.render.settings.sync")
        sync.showForGallery(folder: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Shared/Sightglass"), status: status)
        return sync
    }

    override class var entries: [GalleryEntry] {
        let width = CGSize(width: 560, height: 120)
        return [
            GalleryEntry("settings-control-shortcut-recording", size: width, frame: .window, fit: true) { _ in
                card(String(localized: "Shortcuts")) {
                    ShortcutRecorderRow(name: .search, shortcuts: shortcuts, galleryRecording: true)
                    Hairline()
                    ShortcutRecorderRow(name: .lens, shortcuts: shortcuts, galleryRecording: false,
                                        message: String(localized: "Search already uses it"))
                }
            },
            GalleryEntry("settings-control-sync-on", size: width, frame: .window, fit: true) { _ in
                SettingsSyncGroup(sync: sync(.synced(Date().addingTimeInterval(-120)))).padding(16)
            },
            GalleryEntry("settings-control-sync-applied", size: width, frame: .window, fit: true) { _ in
                SettingsSyncGroup(sync: sync(.appliedFromOtherMac(Date()))).padding(16)
            },
        ]
    }

    @MainActor private static func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        SettingsGroup(title: title) { content() }.padding(16)
    }
}

/// Registers nothing with the system, so a render never takes a shortcut from the user.
private final class GalleryRegistrar: HotKeyRegistrar {
    func register(_ combo: KeyCombo, id: UInt32) -> AnyObject? { NSObject() }
    func unregister(_ token: AnyObject) {}
}
