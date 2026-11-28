import AppKit
import Observation
import SwiftUI

/// A borderless glass panel that can take keyboard focus without activating the app.
final class GlassPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Opens, closes, pins and positions the module panels.
@MainActor @Observable
final class PanelCoordinator {
    private(set) var openModules: Set<Module> = []
    private(set) var pinned: Set<Module> = []

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored weak var actions: AppActions?
    @ObservationIgnored private var windows: [Module: GlassPanel] = [:]
    @ObservationIgnored private var anchors: [Module: NSRect] = [:]
    @ObservationIgnored private var outsideClick: Any?

    init(model: AppModel) {
        self.model = model
    }

    func toggle(_ module: Module, anchor: NSRect?) {
        if openModules.contains(module) {
            close(module)
        } else {
            // One transient panel at a time; pinned panels stay where they are.
            for other in openModules where !pinned.contains(other) { close(other) }
            show(module, anchor: anchor)
        }
    }

    func show(_ module: Module, anchor: NSRect?) {
        let panel = windows[module] ?? makePanel(module)
        windows[module] = panel
        if let anchor { anchors[module] = anchor }
        position(module)
        panel.makeKeyAndOrderFront(nil)
        if !openModules.contains(module) {
            openModules.insert(module)
            model.viewerAppeared()
        }
        installOutsideClickMonitor()
    }

    func close(_ module: Module) {
        guard openModules.contains(module) else { return }
        windows[module]?.orderOut(nil)
        // Release the panel: its SwiftUI tree is rebuilt in a few milliseconds when it opens
        // again, and a menu-bar-only Sightglass keeps no view memory around.
        windows[module]?.contentView = nil
        windows[module] = nil
        openModules.remove(module)
        pinned.remove(module)
        model.viewerDisappeared()
        if openModules.subtracting(pinned).isEmpty { removeOutsideClickMonitor() }
    }

    func closeAll() {
        for module in openModules { close(module) }
    }

    func isPinned(_ module: Module) -> Bool { pinned.contains(module) }

    /// Pinning keeps the panel open as a small floating window that can be moved.
    func setPinned(_ module: Module, _ on: Bool) {
        guard let panel = windows[module] else { return }
        if on {
            pinned.insert(module)
            panel.level = .floating
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            pinned.remove(module)
            panel.level = .statusBar
            panel.isMovableByWindowBackground = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        }
    }

    /// Opens another module's panel where this one was, as a drill-down from the overview.
    func replace(_ current: Module, with next: Module) {
        let anchor = anchors[current]
        if !pinned.contains(current) { close(current) }
        show(next, anchor: anchor)
    }

    func openInWindow(_ module: Module) {
        if !pinned.contains(module) { close(module) }
        actions?.openWindow(module.windowArea)
    }

    // MARK: Window

    private func makePanel(_ module: Module) -> GlassPanel {
        let panel = GlassPanel(contentRect: NSRect(x: 0, y: 0, width: panelWidth(module), height: 400),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.onCancel = { [weak self] in self?.close(module) }
        panel.setAccessibilityLabel("\(module.title) panel")

        let root = PanelRoot(module: module, model: model, coordinator: self) { [weak self, weak panel] size in
            guard let self, let panel else { return }
            self.resize(panel, module: module, to: size)
        }
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []

        let glass = NSGlassEffectView()
        glass.cornerRadius = Tokens.Radius.panel
        glass.contentView = hosting
        panel.contentView = glass
        return panel
    }

    func panelWidth(_ module: Module) -> CGFloat { module == .overview ? Tokens.Space.panelWidth : 400 }

    private func resize(_ panel: GlassPanel, module: Module, to size: CGSize) {
        let height = ceil(size.height)
        guard height > 0, abs(panel.frame.height - height) > 0.5 else { return }
        var frame = panel.frame
        frame.origin.y += frame.height - height      // keep the top edge where it is
        frame.size = NSSize(width: panelWidth(module), height: height)
        panel.setFrame(frame, display: true, animate: false)
        if !pinned.contains(module) { position(module) }
    }

    /// Under the item, 8 pt below the menu bar, kept on screen. An item that macOS has
    /// hidden behind the notch or the menu bar's overflow control reports a frame off
    /// screen; the panel then opens at the top right, at the same size.
    private func position(_ module: Module) {
        guard let panel = windows[module], !pinned.contains(module) else { return }
        let width = panelWidth(module)
        let visibleAnchor = anchors[module].flatMap { anchor in
            NSScreen.screens.contains { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) } ? anchor : nil
        }
        let screen = visibleAnchor.flatMap { anchor in NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) } }
            ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let height = min(panel.frame.height, visible.height - 16)
        var x = (visibleAnchor?.midX ?? visible.maxX - width / 2 - 12) - width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - width - 8)
        let top = min(visibleAnchor.map { $0.minY - 8 } ?? visible.maxY - 8, visible.maxY - 8)
        panel.setFrame(NSRect(x: x, y: max(top - height, visible.minY + 8), width: width, height: height), display: true)
    }

    private func installOutsideClickMonitor() {
        guard outsideClick == nil else { return }
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                for module in self.openModules where !self.pinned.contains(module) { self.close(module) }
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
    }
}
