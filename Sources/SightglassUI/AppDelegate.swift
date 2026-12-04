import os
import AppKit
import SightglassEngine
import SightglassHistory
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, AppActions, IntentBridge.Host {
    public override init() { super.init() }
    private var model: AppModel!
    /// Answers `sightglass vitals` and `top` with the sample this app shows (`LiveSnapshotExchange`).
    private var liveResponder: LiveSnapshotResponder?
    private var panels: PanelCoordinator!
    private var statusBar: StatusBarController!
    private var performance: PerformanceController!
    private var alerts: AlertNotifier?
    private var quality: QualityRecorder?
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    private let windowState = WindowState()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.notice("Launched \(SightglassVersion.current, privacy: .public), build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-", privacy: .public)")
        // Before anything reads the settings: earlier stored forms become today's.
        let migrated = SettingsMigrations.run()
        if !migrated.isEmpty { Log.app.notice("Settings migrated to \(SettingsMigrations.latest, privacy: .public)") }
        let settings = AppSettings()
        model = AppModel(settings: settings, sampler: DemoMode.isOn ? DemoMode.sampler() : Sampler(sources: .withNetwork()))
        panels = PanelCoordinator(model: model)
        panels.actions = self
        // Shortcuts, Spotlight and Siri ask this running copy (App Intents in the app target).
        IntentBridge.host = self
        statusBar = StatusBarController(model: model, panels: panels, actions: self)
        let panels = panels!
        performance = PerformanceController(model: model, openPanels: { panels.openModules })
        model.start()
        let shown = model!
        liveResponder = LiveSnapshotResponder(
            exchange: LiveSnapshotExchange(bundleIdentifier: Bundle.main.bundleIdentifier ?? LiveSnapshotExchange.appBundleIdentifier),
            version: SightglassVersion.current) { MainActor.assumeIsolated { shown.snapshot } }
        liveResponder?.start()
        // First launch: what Sightglass reads, the menu bar choice, permissions.
        if !arguments(contains: "--open") { FirstRunFlow.showIfNeeded(model: model) }
        // Settings sync through a folder, when the user turned it on (Settings › General › Sync).
        if !DemoMode.isOn, !arguments(contains: "--render") { SettingsSync.shared.start() }
        // Asks once a day whether a newer release exists, when the user left that on.
        UpdateChecker.shared.start()
        // App updates (Packages › Updates): looks hourly whether a check is due; nothing while every source is off.
        let performance = performance!
        AppUpdatesStore.shared.conditions = { [weak model] in
            (model?.settings.performanceMode ?? .balanced, performance.power.onBattery)
        }
        AppUpdatesStore.shared.start()
        // History on disk: the recorder writes what the sampler publishes, in its own task.
        // --demo records nothing: the demo data never reaches the history on disk.
        if !arguments(contains: "--no-history"), !DemoMode.isOn {
            // --history-file <path>: record somewhere else (measurements, tests).
            let args = ProcessInfo.processInfo.arguments
            var configuration = HistorySettings.shared.configuration()
            if let i = args.firstIndex(of: "--history-file"), i + 1 < args.count {
                configuration = HistorySettings.shared.configuration(HistoryConfiguration(fileURL: URL(fileURLWithPath: args[i + 1])))
            }
            model.historyStore.startRecording(from: model.sampler, configuration: configuration)
            // Per-app network traffic goes into the same history; per-site traffic is saved beside it.
            if let store = model.historyStore.usageWriter {
                NetworkHistoryRecorder.shared.start(attribution: { [weak model] in model?.snapshot?.attribution }) { await store.record($0) }
                // Internet quality, continuously at a low rate that follows the performance mode.
                let quality = QualityRecorder(write: { sample, marker in
                    if let sample { await store.record(sample) }
                    if let marker { await store.addMarker(marker) }
                }, interval: { [weak self] in QualityRecorder.interval(for: self?.performance?.effectiveMode ?? .balanced) },
                   isOn: { HistorySettings.shared.recordQualityInBackground })
                quality.start()
                self.quality = quality
            }
            // Alert rules saved in the Alerts area are evaluated once a minute and notify.
            alerts = AlertNotifier(history: model.historyStore)
            alerts?.start()
            // Provider status, when the owner turned it on, keeps reading and notifies on incidents.
            if OutboundConnections.shared.isOn(.providerStatus) { AIPanelModel.shared.resume() }
        }

        let arguments = ProcessInfo.processInfo.arguments
        if let i = arguments.firstIndex(of: "--open"), i + 1 < arguments.count, let module = Module(rawValue: arguments[i + 1]) {
            // For testing and screenshots: open a panel at launch.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self.panels.show(module, anchor: self.statusBar.anchor(for: module))
                if arguments.contains("--pin") { self.panels.setPinned(module, true) }
            }
        }
        if arguments.contains("--window") { openWindow(.overview) }
        SingleInstance.onReopenRequest { [weak self] in
            Log.app.notice("A second launch asked this copy to come forward")
            self?.openWindow(.overview)
        }
        // System-wide shortcuts: search everything, and the Lens over any app.
        _ = GlobalShortcut.shared.register(.search) { [weak self] in self?.toggleSearch() }
        if arguments.contains("--search") { toggleSearch() }
        _ = GlobalShortcut.shared.register(.lens) { [weak self] in
            guard let self else { return }
            LensController.shared.toggle(model: self.model)
        }
        if !arguments.contains("--render") {
            MenuBarHiddenGuide.checkAfterLaunch { [weak self] in self?.statusBar.statusItems ?? [] }
        }
        // Panels pinned when the app last quit come back where they were.
        for module in PinnedPanelMemory.shared.pinnedModules where !arguments.contains("--open") {
            panels.show(module, anchor: nil)
            panels.setPinned(module, true)
        }
    }

    private func arguments(contains flag: String) -> Bool { ProcessInfo.processInfo.arguments.contains(flag) }

    // MARK: App Intents

    var intentModel: AppModel? { model }
    func intentOpenPanel(_ module: Module) { panels.show(module, anchor: statusBar.anchor(for: module)) }
    func intentOpenWindow(_ area: WindowArea) { openWindow(area) }

    public func applicationWillTerminate(_ notification: Notification) {
        // Flush what the recorder holds; the main thread waits, so the flush must not need it.
        guard let recorder = model.historyStore.activeRecorder else { return }
        let done = DispatchSemaphore(value: 0)
        Task.detached { await recorder.stop(); done.signal() }
        _ = done.wait(timeout: .now() + 2)
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWindow(.overview)
        return true
    }

    // MARK: AppActions

    func toggleSearch() { SearchPaletteController.shared.toggle(model: model, actions: self) }

    func openWindow(_ area: WindowArea) {
        windowState.area = area
        if window == nil {
            let view = MainWindowView(model: model, coordinator: panels, state: windowState)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1360, height: 900),
                                  styleMask: MainWindowChrome.styleMask,
                                  backing: .buffered, defer: false)
            MainWindowChrome.apply(to: window)
            window.title = "Sightglass"
            window.contentView = Self.hostingView(view)
            window.minSize = NSSize(width: 980, height: 640)
            window.setFrameAutosaveName("SightglassMain")
            if !window.setFrameUsingName("SightglassMain") { window.center() }
            window.isReleasedWhenClosed = false
            window.delegate = self
            self.window = window
        }
        if window?.isVisible == false { model.viewerAppeared() }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        model.windowShowing = true
        // Shown in the Dock and the app switcher only while the window is open.
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// The window's content. With the default sizing options AppKit asks SwiftUI for the whole
    /// tree's minimum, ideal and maximum size on every update, which re-measured every table
    /// and graph once a second (about 40% of the window's CPU in a Time Profiler trace). The
    /// window's size limits are set on the window instead.
    static func hostingView<Content: View>(_ view: Content) -> NSHostingView<Content> {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        return hosting
    }

    func openSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindow.make(settings: model.settings, effective: { [weak self] in self?.performance.effectiveMode })
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // MARK: NSWindowDelegate

    // A minimised window shows nothing: it stops counting as a viewer until it comes back.
    public func windowDidMiniaturize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        model.viewerDisappeared()
        model.windowShowing = false
    }

    public func windowDidDeminiaturize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        model.viewerAppeared()
        model.windowShowing = true
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        // A window closed while minimised was already uncounted.
        if !closing.isMiniaturized { model.viewerDisappeared() }
        model.windowShowing = false
        // Release the window and its SwiftUI tree: a hidden hosting view still observes the
        // model and recomputes its views on every snapshot. It is rebuilt when it opens again.
        closing.contentView = nil
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }
}
