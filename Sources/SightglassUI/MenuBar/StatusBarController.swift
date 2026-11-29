import AppKit
import Observation
import SightglassEngine

/// Owns one status item per enabled module and keeps them drawn from the model.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let panels: PanelCoordinator
    private let actions: AppActions
    private var items: [Module: (item: NSStatusItem, spec: StatusItemSpec)] = [:]
    private var drawn: [Module: StatusContent] = [:]
    private var drawnDark: [Module: Bool] = [:]
    /// Diagnostics: `--freeze-menu-bar` draws the items once, to measure the engine alone.
    private static let frozen = ProcessInfo.processInfo.arguments.contains("--freeze-menu-bar")
    private var order: [Module] = []
    private var glyphOnly = false
    private var combinedValues: [CombinedValue] = []
    private var drawnAt: [Module: Date] = [:]
    /// The VoiceOver label last set on each item: setting it again, even unchanged, sends the
    /// item through AppKit's status item update.
    private var spokenLabels: [Module: String] = [:]

    init(model: AppModel, panels: PanelCoordinator, actions: AppActions) {
        self.model = model
        self.panels = panels
        self.actions = actions
        super.init()
        rebuild()
        observe()
    }

    /// Re-renders whenever anything the items read changes.
    private func observe() {
        withObservationTracking {
            _ = model.snapshot
            _ = model.isPaused
            _ = model.settings.items
            _ = model.settings.combinedValues
            _ = model.settings.glyphOnly
            _ = panels.openModules
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let settings = self.model.settings
                if self.order != settings.enabledModules || self.glyphOnly != settings.glyphOnly
                    || self.combinedValues != settings.combinedValues { self.rebuild() }
                self.refresh()
                self.observe()
            }
        }
        refresh()
    }

    /// Creates the items in settings order. New status items appear to the left of
    /// existing ones, so they are created from the rightmost to the leftmost.
    private func rebuild() {
        for (_, entry) in items { NSStatusBar.system.removeStatusItem(entry.item) }
        items.removeAll()
        order = model.settings.enabledModules
        glyphOnly = model.settings.glyphOnly
        combinedValues = model.settings.combinedValues
        for module in order.reversed() {
            let spec = StatusItemSpec.make(module, values: combinedValues, glyphOnly: glyphOnly)
            let item = NSStatusBar.system.statusItem(withLength: spec.width)
            item.autosaveName = "sightglass.\(module.rawValue)"
            guard let button = item.button else { continue }
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier(module.rawValue)
            button.setAccessibilityRole(.button)
            items[module] = (item, spec)
        }
        drawn.removeAll()
        drawnDark.removeAll()
        drawnAt.removeAll()
        spokenLabels.removeAll()
        refresh()
        if ProcessInfo.processInfo.arguments.contains("--debug-status") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                for (module, entry) in self.items {
                    let frame = entry.item.button?.window.map { $0.frame } ?? .zero
                    FileHandle.standardError.write(Data("status \(module.rawValue): visible=\(entry.item.isVisible) window=\(entry.item.button?.window != nil) frame=\(frame) screen=\(entry.item.button?.window?.screen?.frame ?? .zero)\n".utf8))
                }
            }
        }
    }

    private func refresh() {
        let s = model.snapshot
        for (module, entry) in items {
            let open = panels.openModules.contains(module)
            let content = module == .overview
                ? StatusContentBuilder.combined(s, values: model.settings.combinedValues, health: model.health, isOpen: open, glyphOnly: glyphOnly)
                : StatusContentBuilder.module(module, s, isOpen: open)
            guard let button = entry.item.button else { continue }
            // Redrawn only when what it shows changes, or when the menu bar's appearance does.
            let appearance = button.effectiveAppearance
            let key = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // Values redraw at most once per refresh interval; opening, closing and attention
            // changes redraw at once.
            let urgent = drawn[module].map { $0.isOpen != content.isOpen || $0.health != content.health
                || $0.cells.map(\.tone) != content.cells.map(\.tone) } ?? true
            let due = drawnAt[module].map { Date().timeIntervalSince($0) >= model.settings.menuBarRefresh - 0.15 } ?? true
            if (drawn[module] != content || drawnDark[module] != key) && (urgent || due) && !(Self.frozen && drawn[module] != nil) {
                drawn[module] = content
                drawnDark[module] = key
                drawnAt[module] = Date()
                let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
                button.image = StatusItemRenderer.image(content, layout: entry.spec.layout, width: entry.spec.width, appearance: appearance, scale: scale)
                // Updated with the image, not on every snapshot: VoiceOver reads the item as drawn.
                let spoken = StatusContentBuilder.spoken(module, s, values: model.settings.combinedValues)
                if spokenLabels[module] != spoken {
                    spokenLabels[module] = spoken
                    button.setAccessibilityLabel(spoken)
                }
            }
        }
    }

    /// Where a module's item sits on screen, for anchoring its panel.
    func anchor(for module: Module) -> NSRect? {
        guard let button = items[module]?.item.button, let window = button.window else {
            // Hidden behind the menu bar's overflow control: anchor under the combined item instead,
            // or under any visible item; the panel coordinator falls back to the top right.
            let fallback = items[.overview]?.item.button ?? items.values.compactMap { $0.item.button }.first { $0.window != nil }
            return fallback.flatMap { b in b.window.map { $0.convertToScreen(b.convert(b.bounds, to: nil)) } }
        }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let raw = sender.identifier?.rawValue, let module = Module(rawValue: raw) else { return }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(for: module, from: sender)
        } else {
            panels.toggle(module, anchor: anchor(for: module))
        }
    }

    // MARK: Right-click menu

    private func showMenu(for module: Module, from button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Sightglass", action: #selector(openWindow), keyEquivalent: "").target = self
        let pause = menu.addItem(withTitle: model.isPaused ? "Resume recording" : "Pause recording", action: #selector(togglePause), keyEquivalent: "")
        pause.target = self

        let show = NSMenuItem(title: "Show in menu bar", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for item in model.settings.items {
            let entry = submenu.addItem(withTitle: item.module.settingsTitle, action: #selector(toggleItem(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = item.module.rawValue
            entry.state = item.enabled ? .on : .off
        }
        show.submenu = submenu
        menu.addItem(show)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit Sightglass", action: #selector(quit), keyEquivalent: "q").target = self

        guard let item = items[module]?.item else { return }
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    @objc private func openWindow() { actions.openWindow(.overview) }
    @objc private func openSettings() { actions.openSettings() }
    @objc private func togglePause() { model.setPaused(!model.isPaused) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let module = Module(rawValue: raw) else { return }
        model.settings.setEnabled(module, !model.settings.isEnabled(module))
    }
}

/// Window-level actions the status items and panels can ask for.
@MainActor
protocol AppActions: AnyObject {
    func openWindow(_ area: WindowArea)
    func openSettings()
}
