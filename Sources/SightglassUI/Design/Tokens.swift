import AppKit
import SwiftUI

/// Design tokens, mirrored one to one from `design/meridian.css`.
/// Change a value there first, then here; nothing else in the app hard-codes
/// a colour, radius, type size or duration.
enum Tokens {
    // MARK: Colour

    enum Palette {
        // Surfaces
        static let window = dynamic(dark: rgb(0x15161A), light: rgb(0xF2F3F6))            // --win
        static let surface = dynamic(dark: rgb(0x1B1D22), light: rgb(0xFFFFFF))           // --surface
        static let card = dynamic(dark: white(0.045), light: ink(10, 20, 40, 0.04))       // --card
        static let card2 = dynamic(dark: white(0.085), light: ink(10, 20, 40, 0.075))     // --card-2
        static let glass = dynamic(dark: ink(30, 32, 38, 0.58), light: ink(250, 251, 254, 0.64))   // --glass
        static let glassHighlight = dynamic(dark: white(0.16), light: white(0.95))        // --glass-hi
        static let glassLowlight = dynamic(dark: white(0.04), light: white(0.4))          // --glass-lo
        static let line = dynamic(dark: white(0.09), light: ink(10, 20, 40, 0.10))        // --line
        static let line2 = dynamic(dark: white(0.17), light: ink(10, 20, 40, 0.17))       // --line-2

        // Text
        static let text1 = dynamic(dark: white(0.95), light: ink(8, 12, 20, 0.92))        // --t1
        static let text2 = dynamic(dark: white(0.70), light: ink(8, 12, 20, 0.68))        // --t2
        static let text3 = dynamic(dark: white(0.54), light: ink(8, 12, 20, 0.58))        // --t3

        // Accent and status. Colour means attention.
        static let accent = dynamic(dark: rgb(0x4C9BFF), light: rgb(0x0A6CFF))            // --accent
        static let accentText = dynamic(dark: rgb(0x8CC0FF), light: rgb(0x0A57CC))        // --accent-t
        static let onAccent = dynamic(dark: rgb(0x04142B), light: rgb(0xFFFFFF))          // --on-accent
        static let warn = dynamic(dark: rgb(0xFFB647), light: rgb(0x955800))              // --warn
        static let crit = dynamic(dark: rgb(0xFF7468), light: rgb(0xC2281C))              // --crit
        static let ok = dynamic(dark: rgb(0x62D9A6), light: rgb(0x0C7548))                // --ok

        // One colour per resource, used for its graph and bar. They come from the selected
        // palette (DESIGN.md 16.1); reading one inside a view body follows the setting.
        static var cpu: Color { Look.current.hue(.cpu) }                                  // --cpu
        static var gpu: Color { Look.current.hue(.gpu) }                                  // --gpu
        static var memory: Color { Look.current.hue(.memory) }                            // --mem
        static var disk: Color { Look.current.hue(.disk) }                                // --disk
        static var network: Color { Look.current.hue(.network) }                          // --net
        static var power: Color { Look.current.hue(.power) }                              // --pwr
        static var temperature: Color { Look.current.hue(.heat) }                         // --tmp
    }

    /// The same colours for AppKit drawing (the menu bar item).
    @MainActor enum NSPalette {
        static let warn = nsDynamic(dark: nsRGB(0xFFB647), light: nsRGB(0x955800))
        static let crit = nsDynamic(dark: nsRGB(0xFF7468), light: nsRGB(0xC2281C))
        static let card2 = nsDynamic(dark: NSColor(white: 1, alpha: 0.085), light: NSColor(srgbRed: 10 / 255, green: 20 / 255, blue: 40 / 255, alpha: 0.075))
        static let line = nsDynamic(dark: NSColor(white: 1, alpha: 0.09), light: NSColor(srgbRed: 10 / 255, green: 20 / 255, blue: 40 / 255, alpha: 0.10))
        static let line2 = nsDynamic(dark: NSColor(white: 1, alpha: 0.17), light: NSColor(srgbRed: 10 / 255, green: 20 / 255, blue: 40 / 255, alpha: 0.17))
        static let surface = nsDynamic(dark: nsRGB(0x1B1D22), light: nsRGB(0xFFFFFF))
    }

    // MARK: Shape

    enum Radius {
        static let xs: CGFloat = 6      // --r-xs
        static let sm: CGFloat = 9      // --r-sm
        static let md: CGFloat = 14     // --r-md
        static let lg: CGFloat = 20     // --r-lg
        static let xl: CGFloat = 26     // --r-xl
        static let panel: CGFloat = 24  // panel corner in Main.dc.html
        static let tile: CGFloat = 7
        static let pill: CGFloat = 999
    }

    enum Space {
        static let gap: CGFloat = 8          // .row / .col gap
        static let cardPad: CGFloat = 14     // .pad vertical
        static let cardPadH: CGFloat = 16    // .pad horizontal
        static let windowPad: CGFloat = 22   // .win-body
        static let sidebarWidth: CGFloat = 228
        static let panelWidth: CGFloat = 420
    }

    // MARK: Type

    enum Typography {
        static let h1 = Font.system(size: 26, weight: .bold)
        static let h2 = Font.system(size: 17, weight: .semibold)
        static let h3 = Font.system(size: 13, weight: .semibold)
        static let body = Font.system(size: 13)
        static let bodyMedium = Font.system(size: 13, weight: .medium)
        static let small = Font.system(size: 11.5)
        static let smallSemibold = Font.system(size: 11.5, weight: .semibold)
        static let caption = Font.system(size: 11, weight: .semibold)     // .cap, uppercase
        // Figures take the digit design the user picked (DESIGN.md 16.1); labels do not.
        static var big: Font { figure(30) }
        static var hero: Font { figure(40) }                              // CPU detail total
        static var mid: Font { figure(20) }
        static func figure(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
            .system(size: size, weight: weight, design: Look.current.fontDesign)
        }
        static let mono = Font.system(size: 12, design: .monospaced)
        static let spec = Font.system(size: 11, design: .monospaced)
        static let chip = Font.system(size: 11, weight: .semibold)
        static let tile = Font.system(size: 11, weight: .bold)

        static let captionTracking: CGFloat = 0.5      // 0.045em at 11 pt
        static let bigTracking: CGFloat = -0.75        // -0.025em at 30 pt
        static let midTracking: CGFloat = -0.36        // -0.018em at 20 pt
        /// Units sit beside a number at 58% of its size.
        static let unitScale: CGFloat = 0.58
    }

    // MARK: Motion

    enum Motion {
        /// cubic-bezier(.3, .7, .3, 1), the curve every eased transition uses.
        static func ease(_ duration: Double) -> Animation { .timingCurve(0.3, 0.7, 0.3, 1, duration: duration) }
        /// `.bar > i` eases its width over 0.9 s in the design. Not used: on a 120 Hz display a
        /// 0.9 s animation every 1 s sample redraws the panel nearly continuously, which broke
        /// the 2% panel-open budget (PRD §9: the budget wins). Bars move without animation.
        static let bar = ease(0.9)
        static let hover = ease(0.2)            // .lift
        static let crossfade = Animation.easeInOut(duration: 0.18)   // menu bar and value changes
        static let crossfadeDuration = 0.18
        static let pulseDuration = 1.8          // mz-pulse
    }

    // MARK: Menu bar item (MenuBar.dc.html)

    enum MenuBar {
        static let height: CGFloat = 22
        static let corner: CGFloat = 7
        /// Combined item: outer padding, the glyph column and the gap between columns.
        /// Value columns are sized for their worst case by `StatusItemMetrics`.
        static let padding: CGFloat = 8
        static let gap: CGFloat = 6
        static let glyphColumn: CGFloat = 16
        /// A module's own item: padding on each side of its one cell.
        static let modulePadding: CGFloat = 7
        static let glyphSize: CGFloat = 14
        static let glyphStroke: CGFloat = 1.75
        /// The glyph-only form.
        static let glyphOnlyWidth: CGFloat = 32
    }

    // MARK: Helpers

    private static func rgb(_ hex: UInt32) -> NSColor { nsRGB(hex) }

    static func nsRGB(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func white(_ alpha: CGFloat) -> NSColor { NSColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }

    private static func ink(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    /// A colour for light and dark. Under Increase Contrast (a high-contrast appearance)
    /// translucent colours are drawn stronger: lines and secondary text stay legible.
    static func nsDynamic(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            resolved(dark: dark, light: light,
                     match: appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua]))
        }
    }

    /// The colour for an appearance name: dark or light, strengthened when high contrast.
    static func resolved(dark: NSColor, light: NSColor, match: NSAppearance.Name?) -> NSColor {
        let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
        let colour = isDark ? dark : light
        guard match == .accessibilityHighContrastDarkAqua || match == .accessibilityHighContrastAqua else { return colour }
        return colour.withAlphaComponent(DisplayAccommodations.contrasted(alpha: colour.alphaComponent))
    }

    private static func dynamic(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: nsDynamic(dark: dark, light: light))
    }
}

extension View {
    /// Applies an animation unless the user asked for reduced motion.
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}
