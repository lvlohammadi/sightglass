import AppKit
import ImageIO
import SightglassEngine
import SwiftUI
import UniformTypeIdentifiers

/// The README images (`scripts/readme-screenshots.sh`): composed from the app's own views on the
/// demo data, on the design's wallpaper, with real shadows and no device frames or added text.
/// Each image is written in dark and light, as JPEG, so the README can switch them with
/// `<picture>` and `prefers-color-scheme` and stay small.
@MainActor
enum ReadmeComposer {
    /// The panels' outer width in points, as the app shows them.
    static let panelWidth: CGFloat = 400

    /// The two hero directions, dark and light, for the owner to choose from.
    static func candidates(model: AppModel, coordinator: PanelCoordinator, to out: URL) {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let saved = Look.current
        Look.current = .standard
        for dark in [true, false] {
            let scheme: ColorScheme = dark ? .dark : .light
            let suffix = dark ? "dark" : "light"
            writePNG(ReadmePosters.heroCalm(model: model, coordinator: coordinator, scheme: scheme), scale: 1.5,
                     to: out.appendingPathComponent("hero-a-calm-\(suffix).png"))
            writePNG(ReadmePosters.heroLayered(model: model, coordinator: coordinator, scheme: scheme), scale: 1.5,
                     to: out.appendingPathComponent("hero-b-layered-\(suffix).png"))
        }
        Look.current = saved
    }

    static func run(model: AppModel, coordinator: PanelCoordinator, captures: URL, to out: URL) {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let saved = Look.current
        Look.current = .standard
        for dark in [true, false] {
            let scheme: ColorScheme = dark ? .dark : .light
            let suffix = dark ? "dark" : "light"
            write(ReadmePosters.heroLayered(model: model, coordinator: coordinator, scheme: scheme), scale: 1.5,
                  to: out.appendingPathComponent("hero-\(suffix).jpg"))
            write(ReadmePosters.heroCalm(model: model, coordinator: coordinator, scheme: scheme), scale: 1.5,
                  to: out.appendingPathComponent("banner-\(suffix).jpg"))
            write(ReadmePosters.modules(model: model, coordinator: coordinator, scheme: scheme), scale: 0.94,
                  to: out.appendingPathComponent("modules-\(suffix).jpg"))
            write(ReadmePosters.window(model: model, coordinator: coordinator, captures: captures, scheme: scheme), scale: 1.5,
                  to: out.appendingPathComponent("window-\(suffix).jpg"))
            write(ReadmePosters.developer(model: model, coordinator: coordinator, captures: captures, scheme: scheme), scale: 4.0 / 3.0,
                  to: out.appendingPathComponent("developer-ai-\(suffix).jpg"))
        }
        write(ReadmePosters.styles(model: model, coordinator: coordinator), scale: 1.5, to: out.appendingPathComponent("styles.jpg"))
        Look.current = saved
        wiki(captures: captures, to: out.appendingPathComponent("wiki"))
    }

    /// The per-panel, per-area and per-feature images for the wiki, from the gallery's captures,
    /// as JPEG: `panel-<module>-<scheme>`, `area-<name>-<scheme>`, `feature-<name>-<scheme>`.
    static func wiki(captures: URL, to out: URL) {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var names: [(from: String, to: String)] = Module.allCases.map { ("panel-\($0.rawValue)", "panel-\($0.rawValue)") }
        // Apps, Timeline and Alerts come from `ReadmeAreaGallery` below, drawn by the image renderer
        // with their models loaded first; a window capture misses their tables and history.
        for area in ["overview", "insights", "ai", "network"] {
            names.append(("readme-window-\(area)", "area-\(area)"))
        }
        // The Developer and Packages areas from their own gallery views (the window capture draws
        // the Developer tables without their name column).
        names += [("area-developer", "area-developer"), ("area-packages", "area-packages"),
                  ("readme-area-apps", "area-apps"), ("readme-area-timeline", "area-timeline"), ("readme-area-alerts", "area-alerts")]
        names += [("panel-layout-custom", "panel-layout-custom"), ("panel-layout-edit", "panel-layout-edit"),
                  ("feature-rewind", "feature-rewind"), ("feature-receipt-card", "feature-receipt"),
                  ("feature-share-card", "feature-share-card"), ("shell-lens", "feature-lens"),
                  ("settings-menuBar", "area-settings"), ("menubar", "menu-bar")]
        for (from, to) in names {
            for suffix in ["dark", "light"] {
                guard let image = NSImage(contentsOf: captures.appendingPathComponent("\(from)-\(suffix).png")),
                      let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
                writeJPEG(downscaled(cg, maxWidth: 1800), quality: 0.75, to: out.appendingPathComponent("\(to)-\(suffix).jpg"))
            }
        }
    }

    /// The image no wider than `maxWidth` pixels, scaled with high quality.
    static func downscaled(_ image: CGImage, maxWidth: Int) -> CGImage {
        guard image.width > maxWidth, let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        let height = image.height * maxWidth / image.width
        guard let context = CGContext(data: nil, width: maxWidth, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: maxWidth, height: height))
        return context.makeImage() ?? image
    }

    static func writeJPEG(_ image: CGImage, quality: Double, to url: URL) {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        if CGImageDestinationFinalize(destination) { try? (data as Data).write(to: url) }
    }

    // MARK: Pieces

    /// A module panel as the app draws it, on its glass, without a background: an image to place.
    static func panel(_ module: Module, model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme) -> NSImage? {
        image(PanelRoot(module: module, model: model, coordinator: coordinator) { _ in }, scheme: scheme)
    }

    static func image<V: View>(_ view: V, scheme: ColorScheme, scale: CGFloat = 2) -> NSImage? {
        let solid = Look.current.effectiveTheme == .solid
        let framed = view
            .background {
                RoundedRectangle(cornerRadius: Tokens.Radius.panel, style: .continuous)
                    .fill(solid ? (scheme == .dark ? Color(red: 27 / 255, green: 29 / 255, blue: 34 / 255) : .white)
                          : scheme == .dark ? Color(red: 30 / 255, green: 32 / 255, blue: 38 / 255).opacity(0.94)
                                          : Color(red: 250 / 255, green: 251 / 255, blue: 254 / 255).opacity(0.95))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.panel, style: .continuous)
                        .strokeBorder(scheme == .dark ? Color.white.opacity(0.17) : Color.black.opacity(0.12), lineWidth: 1))
            }
            .environment(\.colorScheme, scheme)
            .environment(\.isSnapshot, true)
        var out: NSImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            let renderer = ImageRenderer(content: framed)
            renderer.scale = scale
            renderer.isOpaque = false
            out = renderer.nsImage
        }
        return out
    }

    /// The menu bar across the top: the grouped item (glyph, CPU, memory, network) with the
    /// overview open, drawn by the status bar's own renderer.
    static func menuBar(model: AppModel, scheme: ColorScheme, width: CGFloat, trailing: CGFloat = 140, zoom: CGFloat = 1) -> some View {
        let dark = scheme == .dark
        let styles = model.settings.appearance
        // The combined item grouped with the power item: glyph, CPU cores, memory, network, temperature, battery.
        let plain = ItemOptions(showLabel: false)
        let parts: [(module: Module, cells: [CellSpec])] = [
            (.overview, styles.cells(for: .overview, glyphOnly: false)),
            (.power, [CellSpec(.temperature, .value, options: plain), CellSpec(.battery, .segments, options: plain)]),
        ]
        let spec = StatusItemSpec.group(parts, layout: styles.layout)
        let content = spec.content(model.snapshot, health: model.health, open: [.overview], history: Gallery.history(from: model.history))
        let fitted = spec.fitted(to: content)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        let item = StatusItemRenderer.image(content, spec: fitted, appearance: appearance, scale: 2)
        return HStack(spacing: 0) {
            Spacer()
            Group {
                if item.isTemplate {
                    Image(nsImage: item).renderingMode(.template).foregroundStyle(dark ? Color.white : Color.black)
                } else {
                    Image(nsImage: item)
                }
            }
            .frame(width: fitted.width, height: Tokens.MenuBar.height)
            .scaleEffect(zoom, anchor: .trailing)
            .padding(.trailing, trailing)
        }
        .frame(width: width, height: 34 * zoom)
        .background(dark ? Color.black.opacity(0.42) : Color.white.opacity(0.55))
        .overlay(alignment: .bottom) { Rectangle().fill(dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)).frame(height: 1) }
    }

    // MARK: Images

    /// The combined panel under the menu bar with two module panels beside it.
    static func hero(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme, to url: URL) {
        let overview = panel(.overview, model: model, coordinator: coordinator, scheme: scheme)
        let cpu = panel(.cpu, model: model, coordinator: coordinator, scheme: scheme)
        let memory = panel(.memory, model: model, coordinator: coordinator, scheme: scheme)
        let width: CGFloat = 1600
        let view = VStack(spacing: 0) {
            menuBar(model: model, scheme: scheme, width: width)
            HStack(alignment: .top, spacing: 36) {
                placed(cpu, scheme: scheme)
                placed(memory, scheme: scheme)
                placed(overview, scheme: scheme)
            }
            .padding(.top, 14)
            .padding(.trailing, 64)
            .frame(width: width, alignment: .topTrailing)
            .padding(.bottom, 70)
        }
        .background(wallpaper(scheme, width: width))
        write(view, scale: 1.5, to: url)
    }

    /// Every module's own panel in a row, as each opens from its menu bar item.
    static func modules(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme, to url: URL) {
        let images = [Module.cpu, .memory, .network, .disk, .power, .developer, .ai].map {
            panel($0, model: model, coordinator: coordinator, scheme: scheme)
        }
        let view = HStack(alignment: .top, spacing: 32) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, image in placed(image, scheme: scheme) }
        }
        .padding(60)
        .background(wallpaper(scheme, width: 3200))
        write(view, scale: 0.8, to: url)
    }

    /// The main window, captured off screen, on the wallpaper.
    static func window(_ capture: URL, scheme: ColorScheme, to url: URL) {
        guard let image = NSImage(contentsOf: capture) else { return }
        let view = Image(nsImage: image).resizable().interpolation(.high)
            .frame(width: 1100, height: 1100 * image.size.height / max(image.size.width, 1))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.22), radius: 34, y: 18)
            .padding(70)
            .background(wallpaper(scheme, width: 1240))
        write(view, scale: 2, to: url)
    }

    /// The Developer area in the window with the Developer and AI panels beside it.
    static func developer(model: AppModel, coordinator: PanelCoordinator, captures: URL, scheme: ColorScheme, to url: URL) {
        let suffix = scheme == .dark ? "dark" : "light"
        let window = NSImage(contentsOf: captures.appendingPathComponent("window-developer-\(suffix).png"))
        let dev = panel(.developer, model: model, coordinator: coordinator, scheme: scheme)
        let ai = panel(.ai, model: model, coordinator: coordinator, scheme: scheme)
        let view = HStack(alignment: .top, spacing: 36) {
            if let window {
                Image(nsImage: window).resizable().interpolation(.high)
                    .frame(width: 1000, height: 1000 * window.size.height / max(window.size.width, 1))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.22), radius: 34, y: 18)
            }
            placed(dev, scheme: scheme)
            placed(ai, scheme: scheme)
        }
        .padding(64)
        .background(wallpaper(scheme, width: 1960))
        write(view, scale: 1.25, to: url)
    }

    /// The overview panel in six looks: glass and solid, the three palettes, the graph kinds.
    static func styles(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme, to url: URL) {
        let looks: [Look] = [Look(), Look(theme: .solid), Look(palette: .mono), Look(palette: .system, graph: .line),
                             Look(graph: .bars), Look(theme: .solid, graph: .step)]
        let images: [NSImage?] = looks.map { look in
            Look.current = look
            return panel(.overview, model: model, coordinator: coordinator, scheme: scheme)
        }
        Look.current = .standard
        let view = Grid(horizontalSpacing: 32, verticalSpacing: 32) {
            GridRow { ForEach(0..<3, id: \.self) { placed(images[$0], scheme: scheme) } }
            GridRow { ForEach(3..<6, id: \.self) { placed(images[$0], scheme: scheme) } }
        }
        .padding(60)
        .background(wallpaper(scheme, width: 1400))
        write(view, scale: 1.4, to: url)
    }

    // MARK: Drawing

    /// A rendered panel at its point size with the panel's real shadow.
    @ViewBuilder static func placed(_ image: NSImage?, scheme: ColorScheme) -> some View {
        if let image {
            Image(nsImage: image)
                .frame(width: image.size.width, height: image.size.height)
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.18), radius: 30, y: 14)
        }
    }

    /// The design's wallpaper, its glows scaled to the image.
    static func wallpaper(_ scheme: ColorScheme, width: CGFloat) -> some View {
        let dark = scheme == .dark
        let k = width / 900
        return ZStack {
            (dark ? Color(red: 11 / 255, green: 13 / 255, blue: 19 / 255) : Color(red: 233 / 255, green: 237 / 255, blue: 245 / 255))
            RadialGradient(colors: [dark ? Color(red: 39 / 255, green: 64 / 255, blue: 110 / 255) : Color(red: 185 / 255, green: 210 / 255, blue: 1), .clear],
                           center: UnitPoint(x: 0.82, y: 0.08), startRadius: 0, endRadius: 560 * k)
            RadialGradient(colors: [dark ? Color(red: 28 / 255, green: 74 / 255, blue: 82 / 255) : Color(red: 189 / 255, green: 233 / 255, blue: 226 / 255), .clear],
                           center: UnitPoint(x: 0.12, y: 0.88), startRadius: 0, endRadius: 460 * k)
            RadialGradient(colors: [dark ? Color(red: 58 / 255, green: 42 / 255, blue: 92 / 255) : Color(red: 220 / 255, green: 203 / 255, blue: 1), .clear],
                           center: UnitPoint(x: 0.58, y: 0.7), startRadius: 0, endRadius: 400 * k)
        }
    }

    /// Renders and writes a PNG in sRGB.
    static func writePNG<V: View>(_ view: V, scale: CGFloat, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = true
        guard let image = renderer.cgImage,
              let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flat = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: flat).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
        print("README \(url.lastPathComponent): \(image.width) × \(image.height), \(data.count / 1000) KB")
    }

    /// Renders and writes a JPEG in sRGB; the quality is lowered until the file is under 580 KB.
    static func write<V: View>(_ view: V, scale: CGFloat, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = true
        guard let image = renderer.cgImage,
              let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flat = context.makeImage() else { return }
        for quality in stride(from: 0.86, through: 0.6, by: -0.04) {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return }
            if data.length < 580_000 || quality <= 0.61 {
                try? (data as Data).write(to: url)
                print("README \(url.lastPathComponent): \(image.width) × \(image.height), \(data.length / 1000) KB at quality \(String(format: "%.2f", quality))")
                return
            }
        }
    }
}
