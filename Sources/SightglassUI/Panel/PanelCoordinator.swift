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
    @ObservationIgnored private var contentSizes: [Module: CGSize] = [:]
    @ObservationIgnored private var outsideClick: Any?
    /// The tallest a panel may be on its screen; taller content scrolls.
    private(set) var maxHeights: [Module: CGFloat] = [:]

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
        if let anchor { anchors[module] = anchor }
        let fresh = windows[module] == nil
        let panel = windows[module] ?? makePanel(module)
        windows[module] = panel
        if fresh, let hosting = ((panel.contentView as? NSGlassEffectView)?.contentView as? NSView) ?? panel.contentView {
            // Lay the content out once before showing, so the panel opens at its real size.
            contentSizes[module] = hosting.fittingSize
        }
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
        // A pinned panel the user closes is not reopened at the next launch.
        if pinned.contains(module) { PinnedPanelMemory.shared.unpin(module) }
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
            // Unpinning switches moving off; a panel pinned again must be movable again.
            panel.isMovable = true
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            PinnedPanelMemory.shared.pin(panel, module: module)
        } else {
            pinned.remove(module)
            PinnedPanelMemory.shared.unpin(module)
            installOutsideClickMonitor()
            panel.level = .statusBar
            panel.isMovableByWindowBackground = false
        panel.isMovable = false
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

        if ProcessInfo.processInfo.environment["SIGHTGLASS_PLAIN_PANEL"] != nil || Look.current.effectiveTheme == .solid {
            // The Solid theme (DESIGN.md 16.1), and a diagnostic: the same content on the opaque surface.
            // Diagnostics only: the same content without the glass material.
            hosting.wantsLayer = true
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                hosting.layer?.backgroundColor = Tokens.NSPalette.surface.cgColor
                hosting.layer?.borderColor = Tokens.NSPalette.line2.cgColor
            }
            hosting.layer?.cornerRadius = Tokens.Radius.panel
            hosting.layer?.cornerCurve = .continuous
            hosting.layer?.borderWidth = 1
            panel.contentView = hosting
            return panel
        }
        let glass = NSGlassEffectView()
        glass.cornerRadius = Tokens.Radius.panel
        glass.contentView = hosting
        panel.contentView = glass
        return panel
    }

    func panelWidth(_ module: Module) -> CGFloat { module == .overview ? Tokens.Space.panelWidth : 400 }

    private func resize(_ panel: GlassPanel, module: Module, to size: CGSize) {
        guard size.height > 0, contentSizes[module] != size else { return }
        contentSizes[module] = size
        if pinned.contains(module) {
            // A pinned panel keeps its top edge where the user put it.
            let height = min(ceil(size.height), maxHeights[module] ?? .greatestFiniteMagnitude)
            var frame = panel.frame
            frame.origin.y += frame.height - height
            frame.size.height = height
            panel.setFrame(frame, display: true, animate: false)
        } else {
            position(module)
        }
    }

    /// Places the panel with `PanelPlacement`: under its item, on screen, header visible.
    private func position(_ module: Module) {
        guard let panel = windows[module], !pinned.contains(module) else { return }
        let size = contentSizes[module] ?? CGSize(width: panelWidth(module), height: 400)
        let screens = NSScreen.screens.map { PanelPlacement.Screen(frame: $0.frame, visible: $0.visibleFrame) }
        let frame = PanelPlacement.frame(size: CGSize(width: panelWidth(module), height: ceil(size.height)),
                                         anchor: anchors[module], screens: screens)
        if maxHeights[module] != frame.height, frame.height < ceil(size.height) { maxHeights[module] = frame.height }
        else if frame.height >= ceil(size.height), maxHeights[module] != nil { maxHeights[module] = nil }
        panel.setFrame(frame, display: true, animate: false)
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
