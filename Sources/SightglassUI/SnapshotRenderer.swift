import AppKit
import ScreenCaptureKit
import SightglassEngine
import SightglassHistory
import SwiftUI

/// Renders every panel to a PNG from live data on this Mac. The panels' real glass
/// needs a window server compositor, so the PNGs draw the design's glass colours on
/// its wallpaper gradient instead; the content is the real view.
@MainActor
public enum SnapshotRenderer {
    /// Images that could not be drawn, by file name; a non-empty list makes the render exit 1.
    private static var failures: [(name: String, reason: String)] = []
    /// `--only a,b`: draw only images whose file name starts with one of these.
    private static let only: [String]? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: "--only"), i + 1 < arguments.count else { return nil }
        return arguments[i + 1].split(separator: ",").map(String.init)
    }()

    /// `--behind-desktop`: capture windows with ScreenCaptureKit, the real glass and chrome
    /// without Screen Recording permission, by placing each window below the desktop picture.
    private static let behindDesktop = ProcessInfo.processInfo.arguments.contains("--behind-desktop")

    /// `--allow-drawn`: accept AppKit's drawing where the screen capture is refused.
    private static let allowDrawn = ProcessInfo.processInfo.arguments.contains("--allow-drawn")

    static func wanted(_ name: String) -> Bool { only.map { $0.contains { name.hasPrefix($0) } } ?? true }

    private static func failed(_ url: URL, _ reason: String) {
        failures.append((url.lastPathComponent, reason))
        FileHandle.standardError.write(Data("render: \(url.lastPathComponent): \(reason)\n".utf8))
    }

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
        if DemoMode.isOn { _ = NetworkPanelModel.shared; _ = AIPanelModel.shared; DeveloperRows.displayHome = DemoFixtures.home }
        // Developer views draw fixture data: no folder, branch or container of this Mac appears
        // in an image, and every capture (the look variants too) shows the data, not "Reading…".
        // (Demo mode has its own developer data.)
        if !DemoMode.isOn {
            model.developer.seed(DeveloperPreviewData.update.snapshot)
            DeveloperPortCache.latest = DeveloperPreviewData.update.ports
            DeveloperRows.displayHome = DeveloperPreviewData.home
            DeveloperRows.now = { DeveloperPreviewData.now }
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
            // The AI store is read once before drawing, exactly as the app reads it, so the AI
            // panel and area show its figures rather than a first read still running.
            if !DemoMode.isOn {
                model.ai.activate()
                await model.ai.refresh()
            }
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
            // Stores the Disk panel reads asynchronously, read first so its capture shows them.
            await DiskHealthModel.shared.loadOnce()
            await DiskTimeLeft.preload(model)
            for appearance in [NSAppearance.Name.darkAqua, .aqua] {
                let scheme: ColorScheme = appearance == .darkAqua ? .dark : .light
                for module in Module.allCases {
                    let view = PanelRoot(module: module, model: model, coordinator: coordinator) { _ in }
                    write(view, scheme: scheme, appearance: appearance,
                          to: directory.appendingPathComponent("panel-\(module.rawValue)-\(scheme == .dark ? "dark" : "light").png"))
                }
            }
            // Settings › Menu bar draws its preview strip from this feed; the status bar fills it
            // in the app, and here the sample does, so the strip shows figures and not dashes.
            MenuBarPreviewFeed.shared.update(model.snapshot, health: model.health, history: Gallery.history(from: model.history))
            writeStatusItems(model: model, to: directory)
            await writeRegistered(model: model, coordinator: coordinator, gallery: gallery, to: directory)
            if gallery {
                Gallery.writeMenuBar(model: model, to: directory)
                writePanelGallery(model: model, coordinator: coordinator, to: directory)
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
            if !failures.isEmpty {
                // Every failed image with its reason, on stderr, on stdout and in a file beside the
                // images, so the list survives however the output was captured.
                let list = failures.map { "\($0.name): \($0.reason)" }.joined(separator: "\n")
                try? (list + "\n").write(to: directory.appendingPathComponent("render-failures.txt"), atomically: true, encoding: .utf8)
                let summary = "render: \(failures.count) image(s) failed (listed in \(directory.appendingPathComponent("render-failures.txt").path)):\n\(list)\n"
                FileHandle.standardError.write(Data(summary.utf8))
                print(summary, terminator: "")
                exit(1)
            }
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("render-failures.txt"))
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
                case .panel, .bare:
                    let view = entry.build(context).frame(width: entry.size?.width, height: entry.size?.height)
                    write(view, scheme: scheme, appearance: dark ? .darkAqua : .aqua, chrome: entry.frame == .panel, to: url)
                case .window, .mainWindow:
                    let size = entry.size ?? CGSize(width: 900, height: 640)
                    writeWindow(entry.build(context), size: NSSize(width: size.width, height: size.height), dark: dark,
                                title: entry.title ?? String(localized: "Sightglass"), mainWindow: entry.frame == .mainWindow,
                                fit: entry.fit, configure: entry.configure, settle: entry.settle, to: url)
                }
            }
        }
    }

    private static func write<V: View>(_ view: V, scheme: ColorScheme, appearance: NSAppearance.Name, chrome: Bool = true, to url: URL) {
        guard wanted(url.lastPathComponent) else { return }
        let solid = Look.current.effectiveTheme == .solid
        let framed = view
            .background {
                if chrome {
                RoundedRectangle(cornerRadius: Tokens.Radius.panel, style: .continuous)
                    .fill(solid ? (scheme == .dark ? Color(red: 27 / 255, green: 29 / 255, blue: 34 / 255) : .white)
                          : scheme == .dark ? Color(red: 30 / 255, green: 32 / 255, blue: 38 / 255).opacity(0.92)
                                          : Color(red: 250 / 255, green: 251 / 255, blue: 254 / 255).opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.panel, style: .continuous)
                        .strokeBorder(scheme == .dark ? Color.white.opacity(0.17) : Color.black.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.18), radius: 30, y: 14)
                }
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
            else { failed(url, "the image renderer drew nothing"); return }
            // Draw into a plain 8-bit sRGB bitmap so every viewer shows the same colours.
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let flat = context.makeImage(),
                  let png = NSBitmapImageRep(cgImage: flat).representation(using: .png, properties: [:]),
                  (try? png.write(to: url)) != nil
            else { failed(url, "the PNG could not be written"); return }
        }
    }

    /// The menu bar items, drawn by the renderer the status bar itself uses, laid out on a plain
    /// bar. A wrong orientation, a clipped value or a wrong width shows here at once. Rows: the
    /// default item; every module grouped (tight, then icon labels, then regular gap and fixed
    /// widths); every module as separate items with the system's gap between them.
    private static func writeStatusItems(model: AppModel, to directory: URL) {
        guard wanted("menubar") else { return }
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
    /// SwiftUI image renderer cannot draw. The window is built as the app builds its own
    /// (full-size content under a transparent title bar, unless `configure` styles it like a
    /// particular window), and the whole frame is drawn, title bar included, so the image
    /// shows the window's top and bottom edges as they are. `fit` sizes the window's height to
    /// its content at the given width.
    private static func writeWindow<V: View>(_ view: V, size: NSSize, dark: Bool, title: String = "Sightglass Settings",
                                             mainWindow: Bool = false, fit: Bool = false,
                                             configure: (@MainActor (NSWindow) -> Void)? = nil, settle: TimeInterval? = nil, to url: URL) {
        guard wanted(url.lastPathComponent) else { return }
        NSApp.setActivationPolicy(.accessory)
        let window = OffscreenWindow(contentRect: NSRect(origin: .zero, size: size),
                                     styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = title
        window.titlebarAppearsTransparent = true
        if mainWindow { MainWindowChrome.apply(to: window) }
        configure?(window)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let root = view
            .frame(width: size.width, height: fit ? nil : size.height)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
            // As a person sees the window while using it, not greyed as an inactive window.
            .environment(\.controlActiveState, .key)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        window.contentView = hosting
        var content = size
        if fit {
            let measured = NSHostingController(rootView: root)
                .sizeThatFits(in: NSSize(width: size.width, height: CGFloat.greatestFiniteMagnitude)).height
            if measured.isFinite, measured >= 1 { content.height = ceil(measured) }
        }
        window.setContentSize(content)
        // Laid out by the window server but never on a display: far beyond every screen, where
        // `OffscreenWindow` keeps it (AppKit would otherwise move a titled window on screen).
        window.setFrameOrigin(OffscreenWindow.farAway(size: window.frame.size))
        window.orderFrontRegardless()
        // Demo areas read their week of history when they appear; give them time to draw it.
        RunLoop.main.run(until: Date().addingTimeInterval(settle ?? (DemoMode.isOn ? 3.0 : 1.5)))
        // The app's own window through ScreenCaptureKit: the window server's composite, glass
        // included, and no Screen Recording permission for a process capturing its own windows
        // (`SCShareableContent.currentProcess`, macOS 14.4).
        // `--behind-desktop`: the window goes onto the main display below the desktop picture,
        // where it is never seen, for the moment ScreenCaptureKit takes it. Captured windows
        // must be on a display; this process may capture its own windows without Screen
        // Recording permission (`SCShareableContent.currentProcess`, macOS 14.4).
        if behindDesktop, let screen = NSScreen.main {
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            window.setFrameOrigin(NSPoint(x: screen.frame.minX + 40, y: screen.frame.minY + 40))
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        }
        if behindDesktop, NSScreen.main != nil, let image = ownWindowImage(window) {
            if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil {
                window.orderOut(nil)
                NSApp.setActivationPolicy(.prohibited)
                return
            }
        }
        // screencapture draws exactly what the window server shows, glass included; it needs
        // Screen Recording permission for the terminal.
        let capture = Process()
        let errors = Pipe()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        capture.standardError = errors
        try? capture.run()
        capture.waitUntilExit()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if capture.terminationStatus != 0 || !FileManager.default.fileExists(atPath: url.path) {
            // Without the capture, AppKit draws the whole frame (title bar and content) itself.
            // That drawing has no glass: a glass sidebar comes out empty. It is written so the
            // layout can still be checked, and counted as a failure unless `--allow-drawn`.
            window.orderOut(nil)
            let drawn = drawnWindow(root, size: content, dark: dark, title: title)
            if let drawn, (try? drawn.write(to: url)) != nil {
                if !allowDrawn {
                    failed(url, "screen capture failed (\(message.isEmpty ? "status \(capture.terminationStatus)" : message)); drawn by AppKit instead, without glass. Pass --behind-desktop for the real window without any permission, allow Screen Recording for the terminal, or pass --allow-drawn")
                }
            } else {
                failed(url, "screen capture failed (\(message)) and AppKit could not draw the window")
            }
        }
        window.orderOut(nil)
        NSApp.setActivationPolicy(.prohibited)
    }

    /// The window drawn without the window server, for when the screen capture is refused: a
    /// plain titled window (no full-size content, no toolbar), so a `NavigationSplitView` keeps
    /// its sidebar inline instead of on a glass layer that only the compositor draws. The title
    /// bar comes from the frame's layer tree; the content from AppKit's own drawing of the
    /// hosting view, which draws the sidebar's rows in both themes. No glass, no shadow.
    private static func drawnWindow<V: View>(_ root: V, size: NSSize, dark: Bool, title: String) -> Data? {
        let window = OffscreenWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                                     backing: .buffered, defer: false)
        window.title = title
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(size)
        window.setFrameOrigin(OffscreenWindow.farAway(size: window.frame.size))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(DemoMode.isOn ? 3.0 : 1.5))
        guard let frameView = hosting.superview, let frameLayer = frameView.layer,
              let contentRep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: contentRep)

        let scale = window.backingScaleFactor
        let width = Int(frameView.bounds.width * scale), height = Int(frameView.bounds.height * scale)
        guard width > 0, height > 0, let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let contentImage = contentRep.cgImage
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        frameLayer.render(in: context)                       // title bar (and an empty content area)
        let contentFrame = hosting.convert(hosting.bounds, to: frameView)
        // Bitmap coordinates start at the bottom left, as the frame view's do (it is not flipped):
        // the content sits at its own frame, under the title bar.
        let y = frameView.isFlipped ? frameView.bounds.height - contentFrame.maxY : contentFrame.minY
        context.draw(contentImage, in: CGRect(x: contentFrame.minX, y: y, width: contentFrame.width, height: contentFrame.height))
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Why the last own-window capture failed, for the report.
    private static var ownCaptureError: String?

    /// The window as the window server composites it, through ScreenCaptureKit's capture of this
    /// process's own windows. Waits for the asynchronous answer by running the main run loop.
    private static func ownWindowImage(_ window: NSWindow) -> CGImage? {
        let windowID = CGWindowID(window.windowNumber)
        let scale = window.backingScaleFactor
        let size = window.frame.size
        nonisolated(unsafe) var result: CGImage?
        nonisolated(unsafe) var finished = false
        nonisolated(unsafe) var failure: String?
        Task.detached {
            defer { finished = true }
            do {
                let content = try await SCShareableContent.currentProcess
                guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else {
                    failure = "the window is not in this process's shareable content (\(content.windows.count) windows)"
                    return
                }
                let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                let configuration = SCStreamConfiguration()
                configuration.width = Int(size.width * scale)
                configuration.height = Int(size.height * scale)
                configuration.showsCursor = false
                configuration.ignoreShadowsSingleWindow = true
                result = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            } catch {
                failure = error.localizedDescription
            }
        }
        let deadline = Date().addingTimeInterval(10)
        while !finished, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if !finished { failure = "no answer within 10 s" }
        if finished, failure == nil, result == nil { failure = "no image" }
        ownCaptureError = failure
        if let failure, ProcessInfo.processInfo.environment["SG_RENDER_DEBUG"] != nil {
            FileHandle.standardError.write(Data("render: own-window capture: \(failure)\n".utf8))
        }
        return result
    }

    /// The view's layer tree drawn by Core Animation: unlike AppKit's view drawing it includes
    /// layer-backed content such as the glass sidebar's rows.
    private static func layerImage(_ view: NSView, scale: CGFloat) -> Data? {
        guard let layer = view.layer else { return nil }
        let width = Int(view.bounds.width * scale), height = Int(view.bounds.height * scale)
        guard width > 0, height > 0, let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        layer.render(in: context)
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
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
    /// Drawn as the active window, as a person sees Settings while using it: an inactive window
    /// greys its prominent buttons and pales its checkboxes. The app is never activated, so
    /// nothing is taken from the window the person is working in.
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }

    /// A point to the left of and below every screen.
    @MainActor
    static func farAway(size: NSSize) -> NSPoint {
        let union = NSScreen.screens.reduce(NSRect.zero) { $0.union($1.frame) }
        return NSPoint(x: union.minX - size.width - 4_000, y: union.minY - size.height - 4_000)
    }
}
