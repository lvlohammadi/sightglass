import AppKit
import Observation
import SightglassEngine

/// Owns the status items and keeps them drawn from the model: one item holding every enabled
/// module's cells (group mode, the default), or one item per module. In a group the item is
/// stored under `.overview` and a click opens the panel of the cell under the pointer.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let panels: PanelCoordinator
    private let actions: AppActions
    private var items: [Module: (item: NSStatusItem, spec: StatusItemSpec)] = [:]
    /// The status items on screen now, for the hidden-item check.
    var statusItems: [NSStatusItem] { items.values.map(\.item) }
    /// What each item drew last, after fitting: hit tests and anchors use it.
    private var drawnSpecs: [Module: StatusItemSpec] = [:]
    private var drawn: [Module: StatusContent] = [:]
    private var drawnDark: [Module: Bool] = [:]
    /// Diagnostics: `--freeze-menu-bar` draws the items once, to measure the engine alone.
    private static let frozen = ProcessInfo.processInfo.arguments.contains("--freeze-menu-bar")
    private var order: [Module] = []
    private var specs: [Module: StatusItemSpec] = [:]
    private var settingsKey: SettingsKey?

    /// Everything an item's layout depends on.
    private struct SettingsKey: Equatable {
        var order: [Module]
        var glyphOnly: Bool
        var combined: [CellSpec]
        var modules: [Module: CellSpec]
        var look: Look
        var layout: MenuBarLayout
    }

    private func currentKey() -> SettingsKey {
        let styles = model.settings.appearance
        return SettingsKey(order: model.settings.enabledModules, glyphOnly: model.settings.glyphOnly,
                           combined: styles.combined, modules: styles.modules, look: styles.look, layout: styles.layout)
    }
    private var drawnAt: [Module: Date] = [:]
    /// The VoiceOver label last set on each item: setting it again, even unchanged, sends the
    /// item through AppKit's status item update.
    private var spokenLabels: [Module: String] = [:]
    /// The last minute of each metric, for graph cells (DESIGN.md 16.2).
    private let history = MenuBarHistory()

    init(model: AppModel, panels: PanelCoordinator, actions: AppActions) {
        self.model = model
        self.panels = panels
        self.actions = actions
        super.init()
        PanelPreviewSource.shared.model = model
        PanelPreviewSource.shared.coordinator = panels
        rebuild()
        observe()
    }

    /// Re-renders whenever anything the items read changes.
    private func observe() {
        withObservationTracking {
            _ = model.snapshot
            _ = model.isPaused
            _ = model.settings.items
            _ = model.settings.glyphOnly
            _ = model.settings.appearance.combined
            _ = model.settings.appearance.modules
            _ = model.settings.appearance.look
            _ = model.settings.appearance.layout
            _ = panels.openModules
            if showsAgents || showsAI { _ = model.developer.value }
            if showsAI { _ = model.ai.value }
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // Layouts are recomputed only when a setting changed, not on every sample.
                if self.settingsKey != self.currentKey() { self.rebuild() }
                self.refresh()
                self.observe()
            }
        }
        refresh()
    }

    /// Each item's layout from the current settings, keyed by the module that owns the item.
    private func currentSpecs() -> [Module: StatusItemSpec] {
        Dictionary(uniqueKeysWithValues: StatusItemSpec.items(for: model.settings).map { ($0.key, $0.spec) })
    }

    /// Creates the items in settings order. New status items appear to the left of
    /// existing ones, so they are created from the rightmost to the leftmost.
    private func rebuild() {
        for (_, entry) in items { NSStatusBar.system.removeStatusItem(entry.item) }
        items.removeAll()
        settingsKey = currentKey()
        specs = currentSpecs()
        order = model.settings.appearance.layout.grouped ? Array(specs.keys) : model.settings.enabledModules
        updateAgentsViewer()
        for module in order.reversed() {
            guard let spec = specs[module] else { continue }
            let item = NSStatusBar.system.statusItem(withLength: spec.width)
            item.autosaveName = spec.grouped ? "sightglass.group" : "sightglass.\(module.rawValue)"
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
        drawnSpecs.removeAll()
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

    /// Whether an agents cell is in the menu bar: the developer store is read only then.
    private var showsAgents = false
    /// Whether an AI cell is in the menu bar. It uses the developer store's agents (kept active
    /// for it, as for the agents cell) and the AI store's latest read. The AI store is not kept
    /// active from the menu bar: it would probe model servers every 5 s.
    private var showsAI = false

    /// Keeps the developer store active exactly while a cell shows the agent or AI figure.
    private func updateAgentsViewer() {
        let cells = specs.values.flatMap(\.cells)
        showsAI = cells.contains { $0.metric == .aiUsage }
        let shows = cells.contains { $0.metric == .agents } || showsAI
        guard shows != showsAgents else { return }
        showsAgents = shows
        if shows { model.developer.activate() } else { model.developer.deactivate() }
    }

    private func refresh() {
        let s = model.snapshot
        AgentFigureFeed.current = showsAgents ? model.developer.value.map { AgentFigure($0.agents) } : nil
        AIFigureFeed.current = showsAI ? AIFigure(ai: model.ai.value, agents: AgentFigureFeed.current, now: Date()) : nil
        AIFigureFeed.incident = showsAI && AIPanelModel.shared.providers.contains(where: \.needsAttention)
        history.record(s)
        OwnerTrends.shared.record(s)
        ProcessTrends.shared.record(s)
        MenuBarPreviewFeed.shared.update(s, health: model.health, history: history)
        for (module, entry) in items {
            let content = entry.spec.content(s, health: model.health, open: panels.openModules, history: history)
            guard let button = entry.item.button else { continue }
            // Redrawn only when what it shows changes, or when the menu bar's appearance does.
            let appearance = button.effectiveAppearance
            let key = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // Values redraw at most once per refresh interval; opening, closing and attention
            // changes redraw at once.
            let urgent = drawn[module].map { $0.isOpen != content.isOpen || $0.openModules != content.openModules || $0.health != content.health
                || $0.cells.map(\.tone) != content.cells.map(\.tone) || $0.cells.map(\.charging) != content.cells.map(\.charging) } ?? true
            let due = drawnAt[module].map { Date().timeIntervalSince($0) >= model.settings.effectiveMenuBarRefresh - 0.15 } ?? true
            if (drawn[module] != content || drawnDark[module] != key) && (urgent || due) && !(Self.frozen && drawn[module] != nil) {
                drawn[module] = content
                drawnDark[module] = key
                drawnAt[module] = Date()
                let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
                // Fit mode: the item takes the width of what it shows; the length is set only
                // when that width changes, since every change goes through the status bar's layout.
                let fitted = entry.spec.fitted(to: content)
                if drawnSpecs[module]?.width != fitted.width { entry.item.length = fitted.width }
                drawnSpecs[module] = fitted
                button.image = StatusItemRenderer.image(content, spec: fitted, appearance: appearance, scale: scale)
                // Updated with the image, not on every snapshot: VoiceOver reads the item as drawn.
                let spoken = StatusContentBuilder.spoken(entry.spec.grouped ? .overview : module, s, cells: entry.spec.cells)
                if spokenLabels[module] != spoken {
                    spokenLabels[module] = spoken
                    button.setAccessibilityLabel(spoken)
                }
            }
        }
    }

    /// The item that shows a module: its own, or the group.
    private func key(for module: Module) -> Module? {
        if items[module] != nil { return module }
        return items.first { $0.value.spec.owners.contains(module) }?.key
    }

    /// Where a module's item, or its cells in the group, sit on screen, for anchoring its panel.
    func anchor(for module: Module) -> NSRect? {
        guard let key = key(for: module), let entry = items[key], let button = entry.item.button, let window = button.window else {
            // Hidden behind the menu bar's overflow control: anchor under the combined item instead,
            // or under any visible item; the panel coordinator falls back to the top right.
            let fallback = items[.overview]?.item.button ?? items.values.compactMap { $0.item.button }.first { $0.window != nil }
            return fallback.flatMap { b in b.window.map { $0.convertToScreen(b.convert(b.bounds, to: nil)) } }
        }
        var rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let spec = drawnSpecs[key] ?? entry.spec
        if spec.grouped, let span = spec.span(of: module) {
            // The image is centred in the button.
            let inset = max((rect.width - spec.width) / 2, 0)
            rect = NSRect(x: rect.minX + inset + span.lowerBound, y: rect.minY, width: span.upperBound - span.lowerBound, height: rect.height)
        }
        return rect
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let raw = sender.identifier?.rawValue, let key = Module(rawValue: raw), let entry = items[key] else { return }
        var module = key
        let spec = drawnSpecs[key] ?? entry.spec
        if spec.grouped, let event = NSApp.currentEvent {
            let point = sender.convert(event.locationInWindow, from: nil)
            let inset = max((sender.bounds.width - spec.width) / 2, 0)
            module = spec.owner(atX: point.x - inset) ?? key
        }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(for: key, from: sender)
        } else {
            panels.toggle(module, anchor: anchor(for: module))
        }
    }

    // MARK: Right-click menu

    private func showMenu(for module: Module, from button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Open Sightglass"), action: #selector(openWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: String(localized: "Search…"), action: #selector(search), keyEquivalent: "k").target = self
        let pause = menu.addItem(withTitle: model.isPaused ? String(localized: "Resume recording") : String(localized: "Pause recording"), action: #selector(togglePause), keyEquivalent: "")
        pause.target = self

        let show = NSMenuItem(title: String(localized: "Show in menu bar"), action: nil, keyEquivalent: "")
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
        menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        // Open at Login, Restart and Quit (Shell/Lifecycle).
        for item in ShellMenuItems.make() { menu.addItem(item) }

        guard let item = items[module]?.item else { return }
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    @objc private func openWindow() { actions.openWindow(.overview) }
    @objc private func openSettings() { actions.openSettings() }
    @objc private func search() { actions.toggleSearch() }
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
    /// Opens or closes search: the one action behind ⌃⌥⌘K, ⌘K in the window, the
    /// "Search…" menu item and `--search`.
    func toggleSearch()
}
