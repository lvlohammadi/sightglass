import AppKit
import Observation
import Synchronization
import SwiftUI

/// The whole app's appearance (DESIGN.md 16.1). A value type: views read it through
/// `Look.current`, which `Tokens` uses, so no view chooses a colour or a curve itself.
struct Look: Hashable, Codable, Sendable {
    enum Theme: String, CaseIterable, Codable, Sendable { case glass, solid }
    enum PaletteStyle: String, CaseIterable, Codable, Sendable { case spectrum, mono, system }
    enum GraphStyle: String, CaseIterable, Codable, Sendable { case area, line, bars, step }
    enum Density: String, CaseIterable, Codable, Sendable { case regular, compact }
    enum Figures: String, CaseIterable, Codable, Sendable { case standard, rounded, monospaced }

    var theme: Theme = .glass
    var palette: PaletteStyle = .spectrum
    var graph: GraphStyle = .area
    var density: Density = .regular
    var figures: Figures = .standard

    static let standard = Look()

    /// The look every view draws with right now. A plain read: tokens read it hundreds of
    /// times per update, and registering each read with Observation doubled the CPU panel's
    /// SwiftUI time (docs/overhead.md). Views follow a change through `observed`, which
    /// `PanelRoot` and Settings read once and which rebuilds their content.
    static var current: Look {
        get { LookStore.shared.current }
        set { LookStore.shared.look = newValue }
    }

    /// The current look, registered with Observation: read once at the root of a view tree.
    static var observed: Look { LookStore.shared.look }

    // MARK: Derived measures

    var isCompact: Bool { density == .compact }
    var panelPadding: CGFloat { isCompact ? 10 : 14 }
    var sectionGap: CGFloat { isCompact ? 8 : 12 }
    var graphScale: CGFloat { isCompact ? 0.75 : 1 }
    var ownerRows: Int { isCompact ? 4 : 5 }
    var rowPadding: CGFloat { isCompact ? 3 : 5 }

    var fontDesign: Font.Design {
        switch figures {
        case .standard: .default
        case .rounded: .rounded
        case .monospaced: .monospaced
        }
    }

    var nsFontDesign: NSFontDescriptor.SystemDesign {
        switch figures {
        case .standard: .default
        case .rounded: .rounded
        case .monospaced: .monospaced
        }
    }

    /// A resource's hue in this look's palette.
    func hue(_ resource: Resource) -> Color { HuePalette.color(resource, palette) }
    func nsHue(_ resource: Resource) -> NSColor { HuePalette.nsColor(resource, palette) }
}

/// The resources that own a hue (DESIGN.md 3.1).
enum Resource: String, CaseIterable, Sendable {
    case cpu, gpu, memory, disk, network, power, heat
}

extension Look.Theme { var title: String { self == .glass ? String(localized: "Glass") : String(localized: "Solid") } }
extension Look.PaletteStyle {
    var title: String {
        switch self {
        case .spectrum: String(localized: "Spectrum")
        case .mono: String(localized: "Mono")
        case .system: String(localized: "Accent")
        }
    }
}
extension Look.GraphStyle {
    var title: String {
        switch self {
        case .area: String(localized: "Area")
        case .line: String(localized: "Line")
        case .bars: String(localized: "Bars")
        case .step: String(localized: "Step")
        }
    }
}
extension Look.Density { var title: String { self == .regular ? String(localized: "Regular") : String(localized: "Compact") } }
extension Look.Figures {
    var title: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .rounded: String(localized: "Rounded")
        case .monospaced: String(localized: "Mono")
        }
    }
}

/// Holds the current look behind a lock and tells Observation when it changes, so it can
/// be read from any isolation (tokens are read in non-isolated places such as `Module`).
final class LookStore: Observable, Sendable {
    static let shared = LookStore()
    private let storage = Mutex(Look.standard)
    private let registrar = ObservationRegistrar()

    /// The look without registering an observation.
    var current: Look { storage.withLock { $0 } }

    var look: Look {
        get {
            registrar.access(self, keyPath: \.look)
            return storage.withLock { $0 }
        }
        set {
            guard storage.withLock({ $0 }) != newValue else { return }
            registrar.withMutation(of: self, keyPath: \.look) { storage.withLock { $0 = newValue } }
        }
    }
}

/// The three palettes. Each resource is one dynamic colour per palette, built once.
enum HuePalette {
    static func color(_ resource: Resource, _ palette: Look.PaletteStyle) -> Color {
        switch palette {
        case .spectrum: spectrum[resource] ?? .gray
        case .mono: mono[resource] ?? .gray
        case .system: accent[resource] ?? .gray
        }
    }

    static func nsColor(_ resource: Resource, _ palette: Look.PaletteStyle) -> NSColor {
        switch palette {
        case .spectrum: nsSpectrum[resource] ?? .gray
        case .mono: nsMono[resource] ?? .gray
        case .system: nsAccent[resource] ?? .gray
        }
    }

    /// DESIGN.md 3.1, unchanged.
    static let spectrumHex: [Resource: (dark: UInt32, light: UInt32)] = [
        .cpu: (0x5AA9FF, 0x1B67D6), .gpu: (0xB9A0FF, 0x6748D0), .memory: (0x4FD1C5, 0x0B837B),
        .disk: (0xF2C14E, 0x8F6400), .network: (0x7FD992, 0x197C36), .power: (0xFF9F5A, 0xB54F0C),
        .heat: (0xFF8076, 0xC23428),
    ]

    /// One blue; resources differ in lightness only. Heat keeps its own hue: it is semantic.
    static let monoHex: [Resource: (dark: UInt32, light: UInt32)] = [
        .cpu: (0x4C9BFF, 0x0A6CFF), .memory: (0x9CC8FF, 0x5C9DF0), .network: (0xC9E1FF, 0x7FB0EE),
        .disk: (0x2462C4, 0x06317A), .gpu: (0x7DB5FF, 0x3D8AF0), .power: (0x4A80CC, 0x0B4FB8),
        .heat: (0xFF8076, 0xC23428),
    ]

    /// Lightness steps applied to the system accent, matched to the mono palette's order.
    static let accentSteps: [Resource: CGFloat] = [
        .cpu: 0, .memory: 0.42, .network: 0.66, .disk: -0.32, .gpu: 0.22, .power: -0.16,
    ]

    private static func table(_ hex: [Resource: (dark: UInt32, light: UInt32)]) -> [Resource: NSColor] {
        hex.mapValues { Tokens.nsDynamic(dark: Tokens.nsRGB($0.dark), light: Tokens.nsRGB($0.light)) }
    }

    static let nsSpectrum = table(spectrumHex)
    static let nsMono = table(monoHex)
    static let nsAccent: [Resource: NSColor] = {
        var out: [Resource: NSColor] = [:]
        for resource in Resource.allCases {
            if resource == .heat { out[resource] = nsSpectrum[.heat]; continue }
            let step = accentSteps[resource] ?? 0
            out[resource] = NSColor(name: nil) { appearance in
                let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let base = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor.systemBlue
                // Dark menu bars and panels need a lighter accent to keep contrast.
                let lift: CGFloat = dark ? 0.18 : -0.08
                let amount = step + lift
                let target: NSColor = amount >= 0 ? .white : .black
                return base.blended(withFraction: min(abs(amount), 0.8), of: target) ?? base
            }
        }
        return out
    }()

    static let spectrum = nsSpectrum.mapValues { Color(nsColor: $0) }
    static let mono = nsMono.mapValues { Color(nsColor: $0) }
    static let accent = nsAccent.mapValues { Color(nsColor: $0) }
}
