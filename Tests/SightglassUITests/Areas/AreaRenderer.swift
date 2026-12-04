import AppKit
import SwiftUI
@testable import SightglassUI

/// Renders an area to PNGs in light and dark when `SIGHTGLASS_AREA_SHOTS` names a folder.
/// The app's `--render` captures windows from inside a main-actor job, before any async load
/// can finish, so areas that read history are drawn here after their first load instead.
@MainActor
enum AreaRenderer {
    static var folder: URL? {
        ProcessInfo.processInfo.environment["SIGHTGLASS_AREA_SHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func write<V: View>(_ name: String, width: CGFloat = 1_100, @ViewBuilder _ view: () -> V) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for dark in [true, false] {
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let content = view()
                .padding(Tokens.Space.windowPad)
                .frame(width: width)
                .background(Tokens.Palette.window)
                .environment(\.colorScheme, dark ? .dark : .light)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            var image: NSImage?
            appearance?.performAsCurrentDrawingAppearance { image = renderer.nsImage }
            guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }
}
