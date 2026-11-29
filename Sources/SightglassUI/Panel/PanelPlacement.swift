import CoreGraphics

/// Where a panel goes on screen. Pure, so the rules are tested without a window server.
///
/// A panel opens 8 pt under its menu bar item, centred on it, entirely inside the screen's
/// visible area, with its top (and so its header) always visible. When macOS has hidden
/// the item behind the notch or the menu bar's overflow control, the item reports a frame
/// off screen; the panel then opens at the top right of the main screen at the same size.
/// A panel taller than the screen is limited to it and scrolls.
public enum PanelPlacement {
    public struct Screen: Equatable, Sendable {
        public var frame: CGRect
        public var visible: CGRect
        public init(frame: CGRect, visible: CGRect) { self.frame = frame; self.visible = visible }
    }

    public static let gap: CGFloat = 8
    public static let margin: CGFloat = 8

    /// - Parameters:
    ///   - size: the panel's content size.
    ///   - anchor: the item's frame in screen coordinates, if known.
    ///   - screens: every screen; the first is the main screen.
    public static func frame(size: CGSize, anchor: CGRect?, screens: [Screen]) -> CGRect {
        guard let main = screens.first else { return CGRect(origin: .zero, size: size) }
        let onScreen = anchor.flatMap { a in screens.first { $0.frame.contains(CGPoint(x: a.midX, y: a.midY)) }.map { (a, $0) } }
        let screen = onScreen?.1 ?? main
        let visible = screen.visible
        let width = min(size.width, visible.width - 2 * margin)
        let height = min(size.height, visible.height - 2 * margin)
        let centre = onScreen.map { $0.0.midX } ?? (visible.maxX - margin - width / 2)
        let x = min(max(centre - width / 2, visible.minX + margin), visible.maxX - margin - width)
        let top = min(onScreen.map { $0.0.minY - gap } ?? visible.maxY - margin, visible.maxY - margin)
        let y = max(top - height, visible.minY + margin)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
