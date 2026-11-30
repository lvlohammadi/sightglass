import AppKit
import SightglassEngine
import SightglassHistory
import SwiftUI

/// Renders every panel to a PNG from live data on this Mac. The panels' real glass
/// needs a window server compositor, so the PNGs draw the design's glass colours on
/// its wallpaper gradient instead; the content is the real view.
@MainActor
public enum SnapshotRenderer {
    public static func run(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "sightglass.render") ?? .standard
        let settings = AppSettings(defaults: defaults)
        // The screenshots draw the default styles, not whatever this Mac's user picked.
        defaults.removeObject(forKey: "appearance.look.v1")
        defaults.removeObject(forKey: "menuBar.combined.v1")
        defaults.removeObject(forKey: "menuBar.modules.v1")
        StyleSettings.register(StyleSettings(defaults: defaults, legacy: settings.combinedValues), for: settings)
        let model = AppModel(settings: settings, sampler: DemoMode.isOn ? DemoMode.sampler() : Sampler(sources: .withNetwork()))
        let coordinator = PanelCoordinator(model: model)
        PanelPreviewSource.shared.model = model
        PanelPreviewSource.shared.coordinator = coordinator
        model.start()
        model.viewerAppeared()
        // The demo network model runs its canned speed test when first made; make it now, so the
        // result is in before the first image.
        if DemoMode.isOn { _ = NetworkPanelModel.shared; _ = AIPanelModel.shared }
        // Developer views draw fixture data: no folder, branch or container of this Mac appears
        // in an image, and every capture (the look variants too) shows the data, not "Reading…".
        // (Demo mode has its own developer data.)
        if !DemoMode.isOn {
            model.developer.seed(DeveloperPreviewData.update.snapshot)
            DeveloperPortCache.latest = DeveloperPreviewData.update.ports
            DeveloperRows.displayHome = DeveloperPreviewData.home
        }
        // The status bar feeds owner trends in the app; here a timer does, at the same cadence.
        Task { @MainActor in
            while true {
                OwnerTrends.shared.record(model.snapshot)
                ProcessTrends.shared.record(model.snapshot)
                try? await Task.sleep(for: .seconds(1))
            }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            // Two process sweeps two seconds apart, plus some history for the graphs. The gallery
            // waits a minute so the menu bar graphs and owner trends are full.
            let gallery = ProcessInfo.processInfo.arguments.contains("--gallery")
            try? await Task.sleep(for: .seconds(gallery ? 64 : 14))
            // The demo stores are read once before drawing, so no view shows a loading state.
            if DemoMode.isOn {
                // Active, so their state is current rather than stale since the last read.
                model.developer.activate(); model.ai.activate(); model.packages.activate()
                await model.developer.refresh()
                await model.network.refresh()
                await model.ai.refresh()
                await model.packages.refresh()
                await model.insights.findings.refresh()
                // The week of demo history is written in the background; wait for it, so the
                // Timeline and Alerts captures show it instead of their loading state.
                if let reader = model.historyStore.reader {
                    _ = try? await reader.series(.cpuTotal, in: DateInterval(start: Date().addingTimeInterval(-3_600), end: Date()), step: 60)
                }
                if gallery { await ReadmeAreaModels.prepare(model: model) }
            }
            for appearance in [NSAppearance.Name.darkAqua, .aqua] {
                let scheme: ColorScheme = appearance == .darkAqua ? .dark : .light
                for module in Module.allCases {
                    let view = PanelRoot(module: module, model: model, coordinator: coordinator) { _ in }
                    write(view, scheme: scheme, appearance: appearance,
                          to: directory.appendingPathComponent("panel-\(module.rawValue)-\(scheme == .dark ? "dark" : "light").png"))
                }
            }
            writeStatusItems(model: model, to: directory)
            await writeRegistered(model: model, coordinator: coordinator, gallery: gallery, to: directory)
            if gallery {
                Gallery.writeMenuBar(model: model, to: directory)
                writePanelGallery(model: model, coordinator: coordinator, to: directory)
                MenuBarPreviewFeed.shared.update(model.snapshot, health: model.health, history: Gallery.history(from: model.history))
                write(SymbolSheet(model: model), scheme: .dark, appearance: .darkAqua, to: directory.appendingPathComponent("symbols-dark.png"))
                write(SymbolSheet(model: model), scheme: .light, appearance: .aqua, to: directory.appendingPathComponent("symbols-light.png"))
            }
            // --readme <folder>: the README's composed images, from the captures just written.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--readme-candidates"), i + 1 < args.count {
                ReadmeComposer.candidates(model: model, coordinator: coordinator, to: URL(fileURLWithPath: args[i + 1]))
            }
            if let i = args.firstIndex(of: "--readme"), i + 1 < args.count {
                ReadmeComposer.run(model: model, coordinator: coordinator, captures: directory, to: URL(fileURLWithPath: args[i + 1]))
            }
            print("Rendered panels to \(directory.path)")
            exit(0)
        }
        app.run()
    }

    /// Every panel in each look that changes it (DESIGN.md 16.4), one setting changed at a time.
    private static func writePanelGallery(model: AppModel, coordinator: PanelCoordinator, to directory: URL) {
        let saved = Look.current
        var variants: [(name: String, look: Look, light: Bool)] = []
        variants.append(("solid", Look(theme: .solid), true))
        for palette in Look.PaletteStyle.allCases where palette != .spectrum { variants.append((palette.rawValue, Look(palette: palette), true)) }
        for graph in Look.GraphStyle.allCases where graph != .area { variants.append(("graph-\(graph.rawValue)", Look(graph: graph), false)) }
        variants.append(("compact", Look(density: .compact), true))
        for figures in Look.Figures.allCases where figures != .standard { variants.append(("figures-\(figures.rawValue)", Look(figures: figures), false)) }
        for variant in variants {
            Look.current = variant.look
            for appearance in variant.light ? [NSAppearance.Name.darkAqua, .aqua] : [.darkAqua] {
                let scheme: ColorScheme = appearance == .darkAqua ? .dark : .light
                for module in Module.allCases {
                    let view = PanelRoot(module: module, model: model, coordinator: coordinator) { _ in }
                    write(view, scheme: scheme, appearance: appearance,
                          to: directory.appendingPathComponent("look-\(variant.name)-\(module.rawValue)-\(scheme == .dark ? "dark" : "light").png"))
                }
            }
        }
        Look.current = saved
    }

    /// Every view another file added through `GalleryRegistry`, in dark and light.
    private static func writeRegistered(model: AppModel, coordinator: PanelCoordinator, gallery: Bool, to directory: URL) async {
        for entry in GalleryRegistry.all where gallery || !entry.galleryOnly {
            for dark in [true, false] {
                let scheme: ColorScheme = dark ? .dark : .light
                let context = GalleryContext(model: model, coordinator: coordinator, scheme: scheme)
                if let prepare = entry.prepare { await prepare(context) }
                let url = directory.appendingPathComponent("\(entry.name)-\(dark ? "dark" : "light").png")
                switch entry.frame {
                case .panel:
                    let view = entry.build(context).frame(width: entry.size?.width, height: entry.size?.height)
                    write(view, scheme: scheme, appearance: dark ? .darkAqua : .aqua, to: url)
                case .window, .mainWindow:
                    let size = entry.size ?? CGSize(width: 900, height: 640)
                    writeWindow(entry.build(context), size: NSSize(width: size.width, height: size.height), dark: dark,
                                title: String(localized: "Sightglass"), mainWindow: entry.frame == .mainWindow, to: url)
                }
            }
        }
    }

    private static func write<V: View>(_ view: V, scheme: ColorScheme, appearance: NSAppearance.Name, to url: URL) {
        let solid = Look.current.effectiveTheme == .solid
        let framed = view
            .background {
                RoundedRectangle(cornerRadius: Tokens.Radius.panel, style: .continuous)
                    .fill(solid ? (scheme == .dark ? Color(red: 27 / 255, green: 29 / 255, blue: 34 / 255) : .white)
                          : scheme == .dark ? Color(red: 30 / 255, green: 32 / 255, blue: 38 / 255).opacity(0.92)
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
    /// bar. A wrong orientation, a clipped value or a wrong width shows here at once. Rows: the
    /// default item; every module grouped (tight, then icon labels, then regular gap and fixed
    /// widths); every module as separate items with the system's gap between them.
    private static func writeStatusItems(model: AppModel, to directory: URL) {
        let snapshot = model.snapshot
        let styles = model.settings.appearance
        let all: [Module] = [.overview, .cpu, .memory, .network, .disk, .power]
        let history = Gallery.history(from: model.history)
        func row(_ modules: [Module], _ layout: MenuBarLayout) -> (items: [(spec: StatusItemSpec, content: StatusContent)], gap: CGFloat) {
            let open: Set<Module> = [.cpu]
            let specs: [StatusItemSpec] = layout.grouped
                ? [StatusItemSpec.group(modules.map { ($0, styles.cells(for: $0, glyphOnly: false)) }, layout: layout)]
                : modules.map { StatusItemSpec.make($0, cells: styles.cells(for: $0, glyphOnly: false), layout: layout) }
            return (specs.map { spec in
                let content = spec.content(snapshot, health: model.health, open: open, history: history)
                return (spec.fitted(to: content), content)
            }, layout.grouped ? 0 : MenuBarPreview.systemGap)
        }
        let rows = [
            row([.overview], .standard),
            row(all, .standard),
            row(all, MenuBarLayout(labels: .icon)),
            row(all, MenuBarLayout(gap: MenuBarLayout.regular, padding: 2, width: .fixed, labels: .off)),
            row(all, MenuBarLayout(grouped: false)),
        ]
        for dark in [true, false] {
            guard let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) else { continue }
            let pad: CGFloat = 16, barHeight: CGFloat = 30, scale: CGFloat = 3
            let widths = rows.map { r in r.items.reduce(0) { $0 + $1.spec.width } + r.gap * CGFloat(max(r.items.count - 1, 0)) }
            let total = (widths.max() ?? 0) + pad * 2, height = barHeight * CGFloat(rows.count) + 4 * CGFloat(rows.count - 1)
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(total * scale), pixelsHigh: Int(height * scale),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: rep)
            else { continue }
            rep.size = NSSize(width: total, height: height)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.concatenate(context.cgContext.ctm.inverted())
            context.cgContext.scaleBy(x: scale, y: scale)
            (dark ? NSColor(white: 0.3, alpha: 1) : NSColor(white: 0.75, alpha: 1)).setFill()
            NSRect(x: 0, y: 0, width: total, height: height).fill()
            for (index, r) in rows.enumerated() {
                let y = height - CGFloat(index + 1) * barHeight - CGFloat(index) * 4
                (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
                NSRect(x: 0, y: y, width: total, height: barHeight).fill()
                // Right-aligned, as status items sit.
                var x = total - pad - widths[index]
                for part in r.items {
                    let image = StatusItemRenderer.image(part.content, spec: part.spec, appearance: appearance, scale: 2)
                    let rect = NSRect(x: x, y: y + (barHeight - Tokens.MenuBar.height) / 2, width: part.spec.width, height: Tokens.MenuBar.height)
                    if image.isTemplate {
                        // Tint the template as the menu bar would.
                        let tinted = NSImage(size: image.size, flipped: false) { bounds in
                            image.draw(in: bounds)
                            (dark ? NSColor.white : NSColor.black).set()
                            bounds.fill(using: .sourceAtop)
                            return true
                        }
                        tinted.draw(in: rect)
                    } else {
                        image.draw(in: rect)
                    }
                    x += part.spec.width + r.gap
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?
                .write(to: directory.appendingPathComponent("menubar-\(dark ? "dark" : "light").png"))
        }
    }

    /// A view hosted in a real window and drawn by AppKit, for views (forms, lists) that the
    /// SwiftUI image renderer cannot draw.
    private static func writeWindow<V: View>(_ view: V, size: NSSize, dark: Bool, title: String = "Sightglass Settings",
                                             mainWindow: Bool = false, to url: URL) {
        NSApp.setActivationPolicy(.accessory)
        let window = OffscreenWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = title
        if mainWindow { MainWindowChrome.apply(to: window) }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // AppKit's own drawing (the fallback below) does not paint the window background.
        let hosting = NSHostingView(rootView: view.frame(height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(size)
        // Drawn by the window server but never on a display: far beyond every screen, where
        // `OffscreenWindow` keeps it (AppKit would otherwise move a titled window on screen).
        window.setFrameOrigin(OffscreenWindow.farAway(size: window.frame.size))
        window.orderFrontRegardless()
        // Demo areas read their week of history when they appear; give them time to draw it.
        RunLoop.main.run(until: Date().addingTimeInterval(DemoMode.isOn ? 3.0 : 1.0))
        // screencapture draws exactly what the window server shows; it needs Screen Recording
        // permission for the terminal. Without it, AppKit's own cache drawing is the fallback.
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        try? capture.run()
        capture.waitUntilExit()
        if capture.terminationStatus != 0 || !FileManager.default.fileExists(atPath: url.path),
           let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.orderOut(nil)
        NSApp.setActivationPolicy(.prohibited)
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

/// A window that stays wherever it is put, so a capture can happen off every display.
final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// A point to the left of and below every screen.
    @MainActor
    static func farAway(size: NSSize) -> NSPoint {
        let union = NSScreen.screens.reduce(NSRect.zero) { $0.union($1.frame) }
        return NSPoint(x: union.minX - size.width - 4_000, y: union.minY - size.height - 4_000)
    }
}
