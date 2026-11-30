import AppKit
import SightglassEngine
import SwiftUI

/// The README posters: art-directed compositions of the app's own panels on a field in the
/// product's palette, with depth (scale, overlap, shadows, a glass glow behind the focal panel).
/// Two hero directions for the owner to choose from: A is calm and spacious, B dense and layered.
@MainActor
enum ReadmePosters {
    static let tagline = String(localized: "See what your Mac is doing, and who is doing it.")

    // MARK: Field and depth

    /// A rich soft field in the product's palette: a deep blue night in dark, a pale morning in light.
    static func field(_ scheme: ColorScheme, width: CGFloat, height: CGFloat, accent: UnitPoint = UnitPoint(x: 0.72, y: 0.28)) -> some View {
        let dark = scheme == .dark
        let k = max(width, height)
        return ZStack {
            LinearGradient(colors: dark
                           ? [Color(red: 0.035, green: 0.045, blue: 0.09), Color(red: 0.05, green: 0.07, blue: 0.13), Color(red: 0.03, green: 0.05, blue: 0.08)]
                           : [Color(red: 0.93, green: 0.95, blue: 0.99), Color(red: 0.90, green: 0.93, blue: 0.99), Color(red: 0.94, green: 0.97, blue: 0.97)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [(dark ? Color(red: 0.16, green: 0.32, blue: 0.62) : Color(red: 0.62, green: 0.76, blue: 1)).opacity(dark ? 0.75 : 0.85), .clear],
                           center: accent, startRadius: 0, endRadius: k * 0.55)
            RadialGradient(colors: [(dark ? Color(red: 0.10, green: 0.36, blue: 0.40) : Color(red: 0.66, green: 0.90, blue: 0.86)).opacity(dark ? 0.6 : 0.8), .clear],
                           center: UnitPoint(x: 0.08, y: 0.92), startRadius: 0, endRadius: k * 0.42)
            RadialGradient(colors: [(dark ? Color(red: 0.30, green: 0.20, blue: 0.52) : Color(red: 0.84, green: 0.78, blue: 1)).opacity(dark ? 0.55 : 0.75), .clear],
                           center: UnitPoint(x: 0.45, y: 1.05), startRadius: 0, endRadius: k * 0.38)
        }
        .frame(width: width, height: height)
    }

    /// A rendered panel placed at a scale, with the panel's shadow and an optional glow of a hue
    /// behind it, and dimmed when it stands further back.
    @ViewBuilder static func panel(_ image: NSImage?, scale: CGFloat = 1, glow: Color? = nil, depth: Double = 0, scheme: ColorScheme) -> some View {
        if let image {
            let w = image.size.width * scale, h = image.size.height * scale
            let dark = scheme == .dark
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: w, height: h)
                .overlay {
                    if depth > 0 {
                        RoundedRectangle(cornerRadius: Tokens.Radius.panel * scale, style: .continuous)
                            .fill((dark ? Color.black : Color(red: 0.86, green: 0.89, blue: 0.96)).opacity(depth))
                    }
                }
                // Panels further back go soft as well as dim, so no half-hidden word can be read.
                .blur(radius: depth * 16)
                .shadow(color: .black.opacity(dark ? 0.55 : 0.2), radius: 38 * scale, y: 22 * scale)
                .shadow(color: .black.opacity(dark ? 0.35 : 0.08), radius: 6 * scale, y: 3 * scale)
                .background {
                    if let glow {
                        Ellipse().fill(glow.opacity(dark ? 0.45 : 0.35))
                            .frame(width: w * 1.05, height: h * 0.7)
                            .blur(radius: 90 * scale)
                    }
                }
        }
    }

    /// The glyph, the product name and the line, set in the system font.
    static func title(_ scheme: ColorScheme, size: CGFloat, model: AppModel, line: Bool = true) -> some View {
        let dark = scheme == .dark
        return VStack(alignment: .leading, spacing: size * 0.28) {
            HStack(spacing: size * 0.32) {
                GlyphView(health: .calm, size: size * 0.9, color: dark ? .white : Color(red: 0.08, green: 0.1, blue: 0.16), level: 0.45, wave: 1)
                    .frame(width: size, height: size)
                Text(verbatim: "Sightglass")
                    .font(.system(size: size, weight: .semibold, design: .default))
                    .tracking(-size * 0.02)
                    .foregroundStyle(dark ? Color.white : Color(red: 0.08, green: 0.1, blue: 0.16))
            }
            if line {
                Text(tagline)
                    .font(.system(size: size * 0.36, weight: .regular))
                    .foregroundStyle(dark ? Color.white.opacity(0.68) : Color(red: 0.2, green: 0.24, blue: 0.32))
            }
        }
    }

    /// The Overview as the posters show it: the four vitals cards, the essentials line and the
    /// apps by CPU, without Rewind and the footer.
    static var posterLayout: PanelLayout {
        PanelLayout(blocks: [
            PanelBlock(.module(.cpu), size: .compact), PanelBlock(.module(.memory), size: .compact),
            PanelBlock(.module(.gpu), size: .compact), PanelBlock(.module(.network), size: .compact),
            PanelBlock(.essentials),
            PanelBlock(.owners(OwnersBlock(measure: .cpu, rows: 4))),
        ])
    }

    static func overview(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme) -> NSImage? {
        ReadmeComposer.image(OverviewPanel(model: model, coordinator: coordinator, layoutOverride: posterLayout), scheme: scheme)
    }

    /// The field's colour at the bottom edge, for fading panels into it.
    static func floor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.035, green: 0.05, blue: 0.085) : Color(red: 0.93, green: 0.95, blue: 0.98)
    }

    // MARK: Hero A: calm

    /// One large Overview panel under the menu bar, the name and the line beside it, much air.
    static func heroCalm(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme) -> some View {
        let panelImage = overview(model: model, coordinator: coordinator, scheme: scheme)
        let width: CGFloat = 1600, height: CGFloat = 900
        let scale: CGFloat = 1.28
        let panelX = width - 200 - 400 * scale
        return ZStack(alignment: .topLeading) {
            field(scheme, width: width, height: height, accent: UnitPoint(x: 0.74, y: 0.42))
            // A wide soft light behind the panel, in the CPU and memory hues.
            Ellipse().fill(LinearGradient(colors: [Tokens.Palette.cpu, Tokens.Palette.memory], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 760, height: 700).blur(radius: 120)
                .opacity(scheme == .dark ? 0.62 : 0.5)
                .offset(x: panelX - 100, y: 110)
            ReadmeComposer.menuBar(model: model, scheme: scheme, width: width, trailing: 200 + 400 * scale - 300, zoom: 1.4)
            panel(panelImage, scale: scale, scheme: scheme)
                .offset(x: panelX, y: 72)
            title(scheme, size: 96, model: model)
                .offset(x: 120, y: 320)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    // MARK: Hero B: layered

    /// The Overview in front under the menu bar, four module panels fanned behind it in depth,
    /// fading into the field below; the name set small at the foot.
    static func heroLayered(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme) -> some View {
        let p = { (m: Module) in ReadmeComposer.panel(m, model: model, coordinator: coordinator, scheme: scheme) }
        let front = overview(model: model, coordinator: coordinator, scheme: scheme)
        let cpu = p(.cpu), memory = p(.memory), developer = p(.developer), ai = p(.ai)
        let width: CGFloat = 1600, height: CGFloat = 1000
        let frontScale: CGFloat = 1.05, midScale: CGFloat = 0.84, backScale: CGFloat = 0.7
        let frontX = (width - 400 * frontScale) / 2
        return ZStack(alignment: .topLeading) {
            field(scheme, width: width, height: height, accent: UnitPoint(x: 0.5, y: 0.3))
            panel(developer, scale: backScale, depth: 0.3, scheme: scheme).offset(x: 70, y: 210)
            panel(ai, scale: backScale, depth: 0.3, scheme: scheme).offset(x: width - 70 - 400 * backScale, y: 210)
            panel(cpu, scale: midScale, glow: Tokens.Palette.cpu, depth: 0.14, scheme: scheme).offset(x: 300, y: 120)
            panel(memory, scale: midScale, glow: Tokens.Palette.memory, depth: 0.14, scheme: scheme).offset(x: width - 300 - 400 * midScale, y: 120)
            panel(front, scale: frontScale, glow: Tokens.Palette.cpu, scheme: scheme).offset(x: frontX, y: 66)
            // The lower edge fades into the field, so the back panels recede instead of being cut.
            LinearGradient(colors: [floor(scheme).opacity(0), floor(scheme).opacity(0.92), floor(scheme)], startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 300).offset(y: height - 300)
            ReadmeComposer.menuBar(model: model, scheme: scheme, width: width, trailing: frontX + 400 * frontScale / 2 - 200, zoom: 1.4)
            HStack(alignment: .lastTextBaseline, spacing: 22) {
                title(scheme, size: 38, model: model, line: false)
                Text(tagline).font(.system(size: 19)).foregroundStyle(scheme == .dark ? Color.white.opacity(0.66) : Color(red: 0.2, green: 0.24, blue: 0.32))
            }
            .frame(width: width).offset(y: height - 92)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }
}

// MARK: Section posters

extension ReadmePosters {
    /// A window capture placed as the app shows it: rounded, with its hairline and shadow.
    @ViewBuilder static func windowImage(_ image: NSImage?, width: CGFloat, depth: Double = 0, scheme: ColorScheme) -> some View {
        if let image {
            let dark = scheme == .dark
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: width, height: width * image.size.height / max(image.size.width, 1))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1))
                .overlay {
                    if depth > 0 {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill((dark ? Color.black : Color(red: 0.86, green: 0.89, blue: 0.96)).opacity(depth))
                    }
                }
                .blur(radius: depth * 16)
                .shadow(color: .black.opacity(dark ? 0.6 : 0.22), radius: 44, y: 26)
        }
    }

    static func caption(_ text: String, scheme: ColorScheme, size: CGFloat = 30) -> some View {
        Text(text).font(.system(size: size, weight: .semibold)).tracking(-size * 0.01)
            .foregroundStyle(scheme == .dark ? Color.white.opacity(0.92) : Color(red: 0.08, green: 0.1, blue: 0.16))
    }

    /// Every module panel as it opens from its item: a staggered procession, the busy ones
    /// forward, each panel whole and readable; the lower edge fades into the field.
    static func modules(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme) -> some View {
        let order: [Module] = [.network, .disk, .cpu, .memory, .power, .developer, .ai]
        let images = order.map { ReadmeComposer.panel($0, model: model, coordinator: coordinator, scheme: scheme) }
        let width: CGFloat = 2560, height: CGFloat = 1180
        let scale: CGFloat = 0.82, step: CGFloat = 400 * scale + 30
        let lifts: [CGFloat] = [150, 100, 60, 40, 60, 100, 150]
        let glows: [Color?] = [nil, nil, Tokens.Palette.cpu, Tokens.Palette.memory, nil, nil, nil]
        let left = (width - step * 7 + 30) / 2
        return ZStack(alignment: .topLeading) {
            field(scheme, width: width, height: height, accent: UnitPoint(x: 0.5, y: 0.25))
            ForEach(0..<7, id: \.self) { i in
                panel(images[i], scale: scale, glow: glows[i], scheme: scheme)
                    .offset(x: left + CGFloat(i) * step, y: lifts[i])
            }
            LinearGradient(colors: [floor(scheme).opacity(0), floor(scheme)], startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 220).offset(y: height - 220)
            caption(String(localized: "Every module, one click from the menu bar"), scheme: scheme, size: 34)
                .frame(width: width).offset(y: height - 96)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    /// The main window large, the Overview panel standing in front of its lower right corner.
    static func window(model: AppModel, coordinator: PanelCoordinator, captures: URL, scheme: ColorScheme) -> some View {
        let suffix = scheme == .dark ? "dark" : "light"
        let capture = NSImage(contentsOf: captures.appendingPathComponent("readme-window-overview-\(suffix).png"))
        let front = overview(model: model, coordinator: coordinator, scheme: scheme)
        let width: CGFloat = 1600, height: CGFloat = 900
        return ZStack(alignment: .topLeading) {
            field(scheme, width: width, height: height, accent: UnitPoint(x: 0.3, y: 0.3))
            windowImage(capture, width: 1060, scheme: scheme).offset(x: 70, y: 70)
            // Beside the window, lower: the same figures in the panel the menu bar opens.
            panel(front, scale: 0.86, glow: Tokens.Palette.cpu, scheme: scheme).offset(x: 1186, y: 230)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    /// The Developer area with the Developer and AI panels in front, stepped down to the right.
    static func developer(model: AppModel, coordinator: PanelCoordinator, captures: URL, scheme: ColorScheme) -> some View {
        // The Developer area as its own view (worktrees, agent sessions, containers), on the panel glass;
        // the window capture draws its tables without their name column.
        let vm = DeveloperViewModel.make(model: model, feed: nil)
        let area = ReadmeComposer.image(DeveloperAreaContent(vm: vm).frame(width: 1180, height: 812, alignment: .top).clipped(), scheme: scheme)
        let dev = ReadmeComposer.panel(.developer, model: model, coordinator: coordinator, scheme: scheme)
        let ai = ReadmeComposer.panel(.ai, model: model, coordinator: coordinator, scheme: scheme)
        let width: CGFloat = 1800, height: CGFloat = 900 // area 1180 × 812 at 0.84
        return ZStack(alignment: .topLeading) {
            field(scheme, width: width, height: height, accent: UnitPoint(x: 0.75, y: 0.6))
            panel(area, scale: 0.84, glow: Tokens.Palette.cpu, scheme: scheme).offset(x: 70, y: 110)
            panel(dev, scale: 0.8, glow: Tokens.Palette.cpu, scheme: scheme).offset(x: 1110, y: 170)
            panel(ai, scale: 0.8, glow: Tokens.Palette.gpu, scheme: scheme).offset(x: 1450, y: 90)
            LinearGradient(colors: [floor(scheme).opacity(0), floor(scheme)], startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 160).offset(y: height - 160)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    /// The looks: the same Overview in six settings on a field split between night and day,
    /// three dark above, three light below.
    static func styles(model: AppModel, coordinator: PanelCoordinator) -> some View {
        // Each tile differs visibly: glass and solid, spectrum and mono, the four graph kinds, compact density.
        let darkLooks: [Look] = [Look(), Look(theme: .solid, palette: .mono, graph: .line), Look(graph: .step, figures: .rounded)]
        let lightLooks: [Look] = [Look(graph: .bars), Look(theme: .solid, palette: .mono), Look(graph: .line, density: .compact)]
        func render(_ look: Look, _ scheme: ColorScheme) -> NSImage? {
            Look.current = look
            defer { Look.current = .standard }
            return overview(model: model, coordinator: coordinator, scheme: scheme)
        }
        let darks = darkLooks.map { render($0, .dark) }, lights = lightLooks.map { render($0, .light) }
        let width: CGFloat = 1600, height: CGFloat = 1400, scale: CGFloat = 0.84
        let colW = 400 * scale, gap: CGFloat = 60, left = (width - colW * 3 - gap * 2) / 2
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                field(.dark, width: width, height: height / 2, accent: UnitPoint(x: 0.7, y: 0.4))
                field(.light, width: width, height: height / 2, accent: UnitPoint(x: 0.3, y: 0.6))
            }
            ForEach(0..<3, id: \.self) { i in
                // The middle column stands a little higher, so the rows read as a set, not a table.
                let lift: CGFloat = i == 1 ? -26 : 0
                panel(darks[i], scale: scale, scheme: .dark).offset(x: left + CGFloat(i) * (colW + gap), y: 80 + lift)
                panel(lights[i], scale: scale, scheme: .light).offset(x: left + CGFloat(i) * (colW + gap), y: height / 2 + 60 + lift)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }
}
