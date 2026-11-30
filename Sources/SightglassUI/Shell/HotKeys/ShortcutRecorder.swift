import AppKit
import SwiftUI

/// One shortcut in Settings › General: its combination, a click to record a new one (Esc
/// cancels), a message when it cannot be used, and a reset to the default.
struct ShortcutRecorderRow: View {
    let name: GlobalShortcut.Name
    @Bindable var shortcuts: GlobalShortcut
    @State private var recording = false
    @State private var message: String?
    @State private var monitor: Any?

    init(name: GlobalShortcut.Name, shortcuts: GlobalShortcut) {
        self.name = name
        self.shortcuts = shortcuts
    }

    /// The gallery's states: recording (no key monitor is installed) or showing a message.
    init(name: GlobalShortcut.Name, shortcuts: GlobalShortcut, galleryRecording: Bool, message: String? = nil) {
        self.name = name
        self.shortcuts = shortcuts
        _recording = State(initialValue: galleryRecording)
        _message = State(initialValue: message)
    }

    var body: some View {
        AdaptiveRow(name.title) {
            Button(recording ? String(localized: "Type a shortcut…") : shortcuts.combo(name).display) {
                recording ? stop() : start()
            }
            .monospacedDigit()
            .accessibilityLabel(String(localized: "\(name.title) shortcut, \(shortcuts.combo(name).display)"))
            if shortcuts.combo(name) != name.defaultCombo {
                Button(String(localized: "Reset")) { show(shortcuts.reset(name)) }.buttonStyle(.link)
            }
        }
        .help(String(localized: "Works in every app. Needs no Accessibility permission."))
        if let text = message ?? (shortcuts.refused.contains(name) ? String(localized: "In use by another app: choose another") : nil) {
            Text(text).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.warn)
                .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }

    private func start() {
        message = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }   // Esc
            guard let combo = KeyCombo(event: event) else {
                message = String(localized: "Include ⌘, ⌥ or ⌃")
                return nil
            }
            show(shortcuts.rebind(name, to: combo))
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func show(_ outcome: GlobalShortcut.Outcome) {
        switch outcome {
        case .changed: message = nil
        case .usedBy(let other): message = String(localized: "\(other.title) already uses it")
        case .refused: message = String(localized: "In use by another app: kept \(shortcuts.combo(name).display)")
        }
    }
}
