import AppKit
import SwiftUI

/// The app's own icon at any size, in every context: from the bundle when Sightglass runs as an
/// app (the system's rendering, with its appearance and tint), and from the copy generated from
/// `Packaging/AppIcon.icon` (`AppIconData`) when it runs outside one (`swift run`, `--render`,
/// tests), where `NSApp.applicationIconImage` is a generic folder.
struct AppIconImage: View {
    var size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let bundled = Self.bundled {
            Image(nsImage: bundled).resizable().interpolation(.high).frame(width: size, height: size)
        } else if let image = NSImage(data: scheme == .dark ? AppIconData.dark : AppIconData.light) {
            // The generated copy is full bleed; the system's icon is inset by about a tenth and
            // clipped to its rounded square.
            Image(nsImage: image).resizable().interpolation(.high)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.8 * 0.225, style: .continuous))
                .frame(width: size * 0.8, height: size * 0.8)
                .frame(width: size, height: size)
        }
    }

    /// The bundle's icon, or nil outside an app bundle or when the bundle names none.
    static var bundled: NSImage? {
        let bundle = Bundle.main
        guard bundle.bundleURL.pathExtension == "app",
              bundle.object(forInfoDictionaryKey: "CFBundleIconName") != nil
                || bundle.object(forInfoDictionaryKey: "CFBundleIconFile") != nil
        else { return nil }
        return NSApp.applicationIconImage
    }
}
