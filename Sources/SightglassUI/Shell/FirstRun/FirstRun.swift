import AppKit
import Observation
import SwiftUI

/// The first run: one screen, shown once, then never again.
struct FirstRunState {
    static let completedKey = "firstRun.completed"
    let defaults: UserDefaults

    var shouldShow: Bool { !defaults.bool(forKey: Self.completedKey) }
    func complete() { defaults.set(true, forKey: Self.completedKey) }
}

/// Shows the first-run window if it has never been shown.
///
/// Hook in, `AppDelegate.applicationDidFinishLaunching`, after the status bar exists:
/// `FirstRunFlow.showIfNeeded(model: model)`
@MainActor
enum FirstRunFlow {
    private static var window: NSWindow?
    private static var state: FirstRunState?

    static func showIfNeeded(model: AppModel, defaults: UserDefaults = .standard) {
        let state = FirstRunState(defaults: defaults)
        guard state.shouldShow, window == nil else { return }
        Self.state = state
        let view = FirstRunView(settings: model.settings, connections: .shared) {
            Self.finish()
            window?.close()
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        style(window)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.center()
        // Closing it counts as done too: the screen is shown once.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                Self.finish()
                Self.window = nil
            }
        }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// The first-run window's chrome, shared with `--render`.
    static func style(_ window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }

    private static func finish() {
        state?.complete()
        state = nil
    }
}

/// What the app does, what the menu bar shows, and what may leave the Mac.
struct FirstRunView: View {
    @Bindable var settings: AppSettings
    @Bindable var connections: OutboundConnections
    var done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                GlyphView(size: 40, color: .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sightglass").font(.title2.weight(.semibold))
                    Text("What is using this Mac, and why.").foregroundStyle(.secondary)
                }
            }
            Label("Everything stays on this Mac.", systemImage: "lock.shield")
                .symbolRenderingMode(.hierarchical)

            section(String(localized: "Menu bar")) {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading, spacing: 6) {
                    ForEach(settings.items) { item in
                        Toggle(item.module.title, isOn: Binding(get: { settings.isEnabled(item.module) },
                                                                set: { settings.setEnabled(item.module, $0) }))
                    }
                }
                Toggle("Glyph only", isOn: $settings.glyphOnly).toggleStyle(.visibleCheckbox).padding(.top, 4)
            }

            section(String(localized: "Connections")) {
                OutboundConnectionsList(connections: connections)
            }

            HStack {
                Spacer()
                Button("Start", action: done).keyboardShortcut(.defaultAction).controlSize(.large).buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 460, alignment: .leading)
        .toggleStyle(.visibleCheckbox)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content()
        }
    }
}

/// Every outbound connection with its switch and where it goes.
struct OutboundConnectionsList: View {
    @Bindable var connections: OutboundConnections

    var body: some View {
        // One line per connection; where it goes is one click away, in the info popover.
        VStack(alignment: .leading, spacing: 6) {
            ForEach(OutboundConnections.Connection.allCases) { connection in
                HStack(spacing: 6) {
                    Toggle(connection.title, isOn: Binding(get: { connections.isOn(connection) }, set: { connections.set(connection, $0) }))
                        .toggleStyle(.visibleCheckbox)
                    ConnectionInfoButton(connection: connection)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

/// Where a connection goes, in a popover.
struct ConnectionInfoButton: View {
    let connection: OutboundConnections.Connection
    var body: some View { InfoButton(text: connection.destination, label: connection.title) }
}

/// An ⓘ that shows `text` in a popover (and as its tooltip): details kept off the screen.
struct InfoButton: View {
    let text: String
    /// What the details are about, for VoiceOver.
    let label: String
    @State private var shown = false
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if isSnapshot {
            // The image renderer cannot draw an AppKit button; the symbol alone looks the same.
            Image(systemName: "info.circle").foregroundStyle(Tokens.Palette.text3)
        } else {
            button
        }
    }

    private var button: some View {
        Button { shown.toggle() } label: { Image(systemName: "info.circle").foregroundStyle(Tokens.Palette.text3) }
            .buttonStyle(.borderless)
            .help(text)
            .accessibilityLabel(Text("Details: \(label)"))
            .popover(isPresented: $shown, arrowEdge: .trailing) {
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .padding(12).frame(width: 280, alignment: .leading)
            }
    }
}

/// Permissions in Settings: each one's state, and the one thing that can be done about it.
///
/// Hook in: `PermissionsSection(center: .shared)` in `Window/SettingsView.swift`.
struct PermissionsSection: View {
    @Bindable var center: PermissionCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(PermissionKind.allCases, id: \.self) { kind in
                HStack {
                    Label(kind.title, systemImage: kind.symbol)
                    Spacer()
                    PermissionControl(kind: kind, center: center)
                }
                .task { await center.refresh(kind) }
            }
        }
    }
}
