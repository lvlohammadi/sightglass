import AppKit

/// Where each pinned panel was left, and which panels were pinned, so they come back in the
/// same place after a restart. `PanelCoordinator` already floats a pinned panel above other
/// windows and closes it on Esc; this adds the memory.
///
/// Hook in, `Panel/PanelCoordinator.swift`:
/// - in `setPinned(_:_:)` when turning on: `PinnedPanelMemory.shared.pin(panel, module: module)`
/// - when turning off, and in `close(_:)` for a pinned panel: `PinnedPanelMemory.shared.unpin(module)`
/// - after launch (`AppDelegate`): for each `PinnedPanelMemory.shared.pinnedModules`,
///   `panels.show(module, anchor: nil); panels.setPinned(module, true)`
@MainActor
final class PinnedPanelMemory {
    static let shared = PinnedPanelMemory(defaults: .standard)

    private let defaults: UserDefaults
    private var observers: [Module: NSObjectProtocol] = [:]
    private static let pinnedKey = "pinnedPanels"
    private static func placeKey(_ module: Module) -> String { "pinnedPanel.\(module.rawValue).topLeft" }

    init(defaults: UserDefaults) { self.defaults = defaults }

    var pinnedModules: [Module] {
        (defaults.stringArray(forKey: Self.pinnedKey) ?? []).compactMap(Module.init(rawValue:))
    }

    /// Moves the panel to where this module was last left (if that is still on a screen),
    /// then remembers every later move.
    func pin(_ panel: NSWindow, module: Module) {
        let screens = NSScreen.screens.map(\.visibleFrame)
        if let saved = savedTopLeft(module), let point = Self.restored(topLeft: saved, size: panel.frame.size, screens: screens) {
            panel.setFrameTopLeftPoint(point)
        }
        save(topLeft: Self.topLeft(of: panel.frame), module: module)
        var modules = pinnedModules.filter { $0 != module }
        modules.append(module)
        defaults.set(modules.map(\.rawValue), forKey: Self.pinnedKey)
        if let old = observers[module] { NotificationCenter.default.removeObserver(old) }
        observers[module] = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self, weak panel] _ in
            MainActor.assumeIsolated {
                guard let self, let panel else { return }
                self.save(topLeft: Self.topLeft(of: panel.frame), module: module)
            }
        }
    }

    /// Forgets that the module is pinned; its last place is kept for the next pin.
    func unpin(_ module: Module) {
        if let old = observers.removeValue(forKey: module) { NotificationCenter.default.removeObserver(old) }
        defaults.set(pinnedModules.filter { $0 != module }.map(\.rawValue), forKey: Self.pinnedKey)
    }

    func savedTopLeft(_ module: Module) -> CGPoint? {
        guard let values = defaults.array(forKey: Self.placeKey(module)) as? [Double], values.count == 2 else { return nil }
        return CGPoint(x: values[0], y: values[1])
    }

    private func save(topLeft: CGPoint, module: Module) {
        defaults.set([Double(topLeft.x), Double(topLeft.y)], forKey: Self.placeKey(module))
    }

    static func topLeft(of frame: CGRect) -> CGPoint { CGPoint(x: frame.minX, y: frame.maxY) }

    /// Where a panel of `size` with its top-left at `topLeft` should go: there if its header
    /// (the top 40 points) is on one of `screens`, moved fully onto the nearest screen if it
    /// is only partly on one, nil if no screen is near (a display that is gone).
    static func restored(topLeft: CGPoint, size: CGSize, screens: [CGRect]) -> CGPoint? {
        let header = CGRect(x: topLeft.x, y: topLeft.y - 40, width: size.width, height: 40)
        guard let screen = screens.max(by: { overlap($0, header) < overlap($1, header) }), overlap(screen, header) > 0 else {
            return nil
        }
        let x = min(max(topLeft.x, screen.minX), screen.maxX - size.width)
        let y = min(max(topLeft.y, screen.minY + min(size.height, screen.height)), screen.maxY)
        return CGPoint(x: x, y: y)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }
}
