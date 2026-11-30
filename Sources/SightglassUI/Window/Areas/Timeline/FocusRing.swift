import SwiftUI

/// Keyboard use for a custom row or card (DESIGN 11): it joins the Tab order, draws a visible
/// 2 pt focus ring in the accent colour while focused, and Return or Space does what a click does.
struct FocusRing: ViewModifier {
    var radius: CGFloat
    var action: (() -> Void)?
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Tokens.Palette.accent, lineWidth: FocusRing.width)
                    .opacity(focused ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .onKeyPress(.return) { activate() }
            .onKeyPress(.space) { activate() }
    }

    private func activate() -> KeyPress.Result {
        guard let action else { return .ignored }
        action()
        return .handled
    }

    /// The ring's width in points.
    static let width: CGFloat = 2
}

extension View {
    /// Tab-reachable with a 2 pt ring; Return or Space runs `action`.
    func focusRing(radius: CGFloat = Tokens.Radius.sm, action: (() -> Void)? = nil) -> some View {
        modifier(FocusRing(radius: radius, action: action))
    }
}
