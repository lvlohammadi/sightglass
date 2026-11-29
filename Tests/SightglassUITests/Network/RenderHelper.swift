import AppKit
import SwiftUI
@testable import SightglassUI

/// Renders a view to a PNG for looking at, light and dark. Runs only when SG_RENDER_DIR is set.
@MainActor
enum NetworkRender {
    static var directory: URL? {
        ProcessInfo.processInfo.environment["SG_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
    }

    static func write<V: View>(_ view: V, name: String, width: CGFloat? = nil) {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for dark in [true, false] {
            let framed = view
                .frame(width: width)
                .padding(20)
                .background(dark ? Color(red: 27 / 255, green: 29 / 255, blue: 34 / 255) : Color(red: 242 / 255, green: 243 / 255, blue: 246 / 255))
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.isSnapshot, true)
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                let renderer = ImageRenderer(content: framed)
                renderer.scale = 2
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
                try? png.write(to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
