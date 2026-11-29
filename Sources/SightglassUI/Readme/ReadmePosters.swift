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

    // MARK: Hero A: calm

    /// One large Overview panel under the menu bar, the name and the line beside it, much air.
    static func heroCalm(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme) -> some View {
        let overview = ReadmeComposer.panel(.overview, model: model, coordinator: coordinator, scheme: scheme)
        let width: CGFloat = 1600, height: CGFloat = 1100
        return ZStack(alignment: .topLeading) {
            field(scheme, width: width, height: height, accent: UnitPoint(x: 0.78, y: 0.2))
            ReadmeComposer.menuBar(model: model, scheme: scheme, width: width, trailing: 230)
            title(scheme, size: 64, model: model)
                .padding(.leading, 120).padding(.top, 380)
            panel(overview, scale: 1.18, glow: Tokens.Palette.cpu, scheme: scheme)
                .padding(.leading, 1600 - 230 - 400 * 1.18 + 60).padding(.top, 50)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    // MARK: Hero B: layered

    /// The Overview in front under the menu bar, the module panels fanned behind it in depth.
    static func heroLayered(model: AppModel, coordinator: PanelCoordinator, scheme: ColorScheme) -> some View {
        let p = { (m: Module) in ReadmeComposer.panel(m, model: model, coordinator: coordinator, scheme: scheme) }
        let overview = p(.overview), cpu = p(.cpu), memory = p(.memory), network = p(.network), power = p(.power), developer = p(.developer)
        let width: CGFloat = 1600, height: CGFloat = 1100
        return ZStack(alignment: .topLeading) {
            field(scheme, width: width, height: height, accent: UnitPoint(x: 0.5, y: 0.35))
            // Back row.
            panel(developer, scale: 0.72, depth: 0.28, scheme: scheme).offset(x: 70, y: 250)
            panel(power, scale: 0.72, depth: 0.28, scheme: scheme).offset(x: 1210, y: 230)
            // Middle row.
            panel(cpu, scale: 0.86, glow: Tokens.Palette.cpu, depth: 0.12, scheme: scheme).offset(x: 290, y: 140)
            panel(network, scale: 0.86, glow: Tokens.Palette.network, depth: 0.12, scheme: scheme).offset(x: 950, y: 150)
            panel(memory, scale: 0.86, glow: Tokens.Palette.memory, depth: 0.12, scheme: scheme).offset(x: 1000, y: 560)
            // Front.
            panel(overview, scale: 1.08, glow: Tokens.Palette.cpu, scheme: scheme).offset(x: 584, y: 52)
            ReadmeComposer.menuBar(model: model, scheme: scheme, width: width, trailing: 1600 - 584 - 432 + 40)
            title(scheme, size: 40, model: model, line: false)
                .padding(.leading, 64).padding(.top, 964)
            Text(tagline).font(.system(size: 17)).foregroundStyle(scheme == .dark ? Color.white.opacity(0.66) : Color(red: 0.2, green: 0.24, blue: 0.32))
                .padding(.leading, 64).padding(.top, 1030)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }
}
