import AppKit
import SightglassEngine
import SwiftUI

/// Renders every panel to a PNG from live data on this Mac. The panels' real glass
/// needs a window server compositor, so the PNGs draw the design's glass colours on
/// its wallpaper gradient instead; the content is the real view.
@MainActor
public enum SnapshotRenderer {
    public static func run(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = AppModel(settings: AppSettings(defaults: UserDefaults(suiteName: "sightglass.render") ?? .standard),
                             sampler: Sampler(sources: .withNetwork()))
        let coordinator = PanelCoordinator(model: model)
        model.start()
        model.viewerAppeared()
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            // Two process sweeps two seconds apart, plus some history for the graphs.
            try? await Task.sleep(for: .seconds(14))
            for appearance in [NSAppearance.Name.darkAqua, .aqua] {
                let scheme: ColorScheme = appearance == .darkAqua ? .dark : .light
                for module in Module.allCases {
                    let view = PanelRoot(module: module, model: model, coordinator: coordinator) { _ in }
                    write(view, scheme: scheme, appearance: appearance,
                          to: directory.appendingPathComponent("panel-\(module.rawValue)-\(scheme == .dark ? "dark" : "light").png"))
                }
            }
            writeStatusItems(model: model, to: directory)
            print("Rendered panels to \(directory.path)")
            exit(0)
        }
        app.run()
    }

    private static func write<V: View>(_ view: V, scheme: ColorScheme, appearance: NSAppearance.Name, to url: URL) {
        let framed = view
            .background {
                RoundedRectangle(cornerRadius: Tokens.Radius.panel, style: .continuous)
                    .fill(scheme == .dark ? Color(red: 30 / 255, green: 32 / 255, blue: 38 / 255).opacity(0.92)
                                          : Color(red: 250 / 255, green: 251 / 255, blue: 254 / 255).opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.panel, style: .continuous)
                        .strokeBorder(scheme == .dark ? Color.white.opacity(0.17) : Color.black.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.18), radius: 30, y: 14)
            }
            .padding(36)
            .background(wallpaper(scheme))
            .environment(\.colorScheme, scheme)
            .environment(\.isSnapshot, true)
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            let renderer = ImageRenderer(content: framed)
            renderer.scale = 2
            renderer.colorMode = .nonLinear
            renderer.isOpaque = true
            guard let image = renderer.cgImage,
                  let srgb = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return }
            // Draw into a plain 8-bit sRGB bitmap so every viewer shows the same colours.
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let flat = context.makeImage() else { return }
            let rep = NSBitmapImageRep(cgImage: flat)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    /// The menu bar items, drawn by the renderer the status bar itself uses, laid out on a plain
    /// bar. A wrong orientation, a clipped value or a wrong width shows here at once.
    private static func writeStatusItems(model: AppModel, to directory: URL) {
        let snapshot = model.snapshot
        for dark in [true, false] {
            guard let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) else { continue }
            var parts: [(image: NSImage, width: CGFloat)] = []
            let values = model.settings.combinedValues
            let combined = StatusContentBuilder.combined(snapshot, values: values, health: model.health, isOpen: false)
            let spec = StatusItemSpec.make(.overview, values: values, glyphOnly: false)
            parts.append((StatusItemRenderer.image(combined, layout: spec.layout, width: spec.width, appearance: appearance, scale: 2), spec.width))
            let glyph = StatusItemSpec.make(.overview, values: values, glyphOnly: true)
            let glyphContent = StatusContentBuilder.combined(snapshot, values: values, health: model.health, isOpen: false, glyphOnly: true)
            parts.append((StatusItemRenderer.image(glyphContent, layout: glyph.layout, width: glyph.width, appearance: appearance, scale: 2), glyph.width))
            for module in Module.allCases where module != .overview {
                let moduleSpec = StatusItemSpec.make(module, values: values, glyphOnly: false)
                let content = StatusContentBuilder.module(module, snapshot, isOpen: module == .cpu)
                parts.append((StatusItemRenderer.image(content, layout: moduleSpec.layout, width: moduleSpec.width, appearance: appearance, scale: 2),
                              moduleSpec.width))
            }
            let gap: CGFloat = 10, pad: CGFloat = 16, barHeight: CGFloat = 30, scale: CGFloat = 3
            let total = parts.reduce(pad * 2) { $0 + $1.width } + gap * CGFloat(parts.count - 1)
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(total * scale), pixelsHigh: Int(barHeight * scale),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: rep)
            else { continue }
            rep.size = NSSize(width: total, height: barHeight)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.concatenate(context.cgContext.ctm.inverted())
            context.cgContext.scaleBy(x: scale, y: scale)
            (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
            NSRect(x: 0, y: 0, width: total, height: barHeight).fill()
            var x = pad
            for part in parts {
                let rect = NSRect(x: x, y: (barHeight - Tokens.MenuBar.height) / 2, width: part.width, height: Tokens.MenuBar.height)
                if part.image.isTemplate {
                    // Tint the template as the menu bar would.
                    let source = part.image
                    let tinted = NSImage(size: source.size, flipped: false) { bounds in
                        source.draw(in: bounds)
                        (dark ? NSColor.white : NSColor.black).set()
                        bounds.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: rect)
                } else {
                    part.image.draw(in: rect)
                }
                x += part.width + gap
            }
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?
                .write(to: directory.appendingPathComponent("menubar-\(dark ? "dark" : "light").png"))
        }
    }

    /// The design's `--wall` gradient.
    private static func wallpaper(_ scheme: ColorScheme) -> some View {
        let dark = scheme == .dark
        return ZStack {
            (dark ? Color(red: 11 / 255, green: 13 / 255, blue: 19 / 255) : Color(red: 233 / 255, green: 237 / 255, blue: 245 / 255))
            RadialGradient(colors: [dark ? Color(red: 39 / 255, green: 64 / 255, blue: 110 / 255) : Color(red: 185 / 255, green: 210 / 255, blue: 1), .clear],
                           center: UnitPoint(x: 0.82, y: 0.08), startRadius: 0, endRadius: 560)
            RadialGradient(colors: [dark ? Color(red: 28 / 255, green: 74 / 255, blue: 82 / 255) : Color(red: 189 / 255, green: 233 / 255, blue: 226 / 255), .clear],
                           center: UnitPoint(x: 0.12, y: 0.88), startRadius: 0, endRadius: 460)
            RadialGradient(colors: [dark ? Color(red: 58 / 255, green: 42 / 255, blue: 92 / 255) : Color(red: 220 / 255, green: 203 / 255, blue: 1), .clear],
                           center: UnitPoint(x: 0.58, y: 0.7), startRadius: 0, endRadius: 400)
        }
    }
}
