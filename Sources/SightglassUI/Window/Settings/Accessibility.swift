import AppKit

/// The display accommodations in System Settings › Accessibility › Display (DESIGN.md 11).
enum DisplayAccommodations {
    /// Reduce Transparency: no glass anywhere; panels use the opaque surface.
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    /// Increase Contrast: lines and secondary text drawn stronger (see `Tokens.nsDynamic`).
    static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    /// Reduce Motion: the menu bar glyph's wave holds still.
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// A colour's opacity under Increase Contrast: faint lines about twice as strong,
    /// secondary text close to full.
    static func contrasted(alpha: CGFloat) -> CGFloat {
        guard alpha < 1 else { return alpha }
        return alpha < 0.3 ? min(1, alpha * 2.2) : min(1, alpha + 0.25)
    }
}

extension Look {
    /// Reduce Transparency is on: whatever the theme says, draw the opaque surface.
    static var reduceTransparency: Bool { DisplayAccommodations.reduceTransparency }

    /// The theme to draw with: the chosen one, or Solid under Reduce Transparency.
    var effectiveTheme: Theme { Self.effectiveTheme(theme, reduceTransparency: Self.reduceTransparency) }

    static func effectiveTheme(_ theme: Theme, reduceTransparency: Bool) -> Theme {
        reduceTransparency ? .solid : theme
    }
}

extension GlyphLevel {
    /// The wave to draw: as lively as the figure says, or a still, gentle wave under Reduce
    /// Motion, so the glyph never changes shape by itself.
    static func wave(_ wave: Int, reduceMotion: Bool = DisplayAccommodations.reduceMotion) -> Int {
        reduceMotion ? 1 : wave
    }
}
