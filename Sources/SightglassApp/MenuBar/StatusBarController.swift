import AppKit
import Observation
import SightglassEngine

/// Owns one status item per enabled module and keeps them drawn from the model.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let panels: PanelCoordinator
    private let actions: AppActions
    private var items: [Module: (item: NSStatusItem, view: StatusItemView)] = [:]
    private var order: [Module] = []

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
            _ = panels.openModules
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.order != self.model.settings.enabledModules { self.rebuild() }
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
        for module in order.reversed() {
            let width: CGFloat = module == .overview
                ? Tokens.MenuBar.combinedWidth
                : StatusItemView.moduleWidth(label: module.menuLabel, widestValue: StatusContentBuilder.widestValue(for: module))
            let item = NSStatusBar.system.statusItem(withLength: width)
            item.autosaveName = "sightglass.\(module.rawValue)"
            guard let button = item.button else { continue }
            let view = StatusItemView(frame: button.bounds)
            view.autoresizingMask = [.width, .height]
            view.layout = module == .overview ? .combined : .module(width: width)
            button.addSubview(view)
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier(module.rawValue)
            button.setAccessibilityRole(.button)
            items[module] = (item, view)
        }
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
            entry.view.content = module == .overview
                ? StatusContentBuilder.combined(s, values: model.settings.combinedValues, health: model.health, isOpen: open)
                : StatusContentBuilder.module(module, s, isOpen: open)
            entry.item.button?.setAccessibilityLabel(StatusContentBuilder.spoken(module, s, values: model.settings.combinedValues))
            entry.item.button?.toolTip = nil
        }
    }

    /// Where a module's item sits on screen, for anchoring its panel.
    func anchor(for module: Module) -> NSRect? {
        guard let button = items[module]?.item.button, let window = button.window else {
            // Hidden behind the menu bar's overflow control: anchor under the combined item instead.
            return items.values.first?.item.button.flatMap { b in b.window.map { $0.convertToScreen(b.convert(b.bounds, to: nil)) } }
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
