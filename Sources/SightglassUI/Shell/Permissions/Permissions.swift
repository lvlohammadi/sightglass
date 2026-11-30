import SightglassEngine
import os
import AppKit
import CoreLocation
import Observation
import SwiftUI
import UserNotifications

/// A system permission Sightglass asks for at the moment it needs it, never at launch.
enum PermissionKind: String, CaseIterable, Sendable {
    /// The Wi-Fi network's name (SSID): macOS gives it only to apps with Location access.
    case location
    /// Alerts.
    case notifications

    var title: String {
        switch self {
        case .location: String(localized: "Wi-Fi network name")
        case .notifications: String(localized: "Alerts")
        }
    }

    /// Why, in one line.
    var reason: String {
        switch self {
        case .location: String(localized: "macOS shows the network name only to apps with Location access. Your location is not read.")
        case .notifications: String(localized: "To tell you when something needs attention.")
        }
    }

    var symbol: String {
        switch self {
        case .location: "wifi"
        case .notifications: "bell"
        }
    }

    /// The System Settings pane where a refused permission can be changed.
    var settingsURL: URL {
        switch self {
        case .location: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
        case .notifications: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        }
    }
}

/// Where a permission stands.
enum PermissionState: Equatable, Sendable {
    /// The system has never asked.
    case notAsked
    case granted
    /// Refused, in the system prompt or later in System Settings.
    case denied
    /// Cannot be asked here (blocked by a profile, or a state macOS does not name).
    case unavailable(String)
    /// Running outside an app bundle (a development build): the system has no record to ask
    /// about. Never seen in the app from Applications, so never described to users.
    case outsideApp
}

/// One permission's system interface, behind a protocol so tests never show a system prompt.
@MainActor
protocol PermissionProvider: AnyObject {
    func state() async -> PermissionState
    /// Shows the system prompt and returns the state after it.
    func request() async -> PermissionState
}

/// Permissions, asked at the moment of need: a view that needs one calls `offer(_:)` and shows
/// `PermissionPrompt` while `shouldOffer` is true. "Not now" is remembered: Sightglass does
/// not ask again by itself, and the feature shows a dash with the reason instead.
///
/// Hook in: `PermissionPrompt(kind: .location, center: .shared)` above the Wi-Fi details in
/// the Network panel and area; `PermissionPrompt(kind: .notifications, center: .shared)`
/// where alert rules are turned on.
@MainActor @Observable
final class PermissionCenter {
    static let shared = PermissionCenter(providers: [
        .location: LocationPermission(), .notifications: NotificationPermission(),
    ])

    private let providers: [PermissionKind: any PermissionProvider]
    private let defaults: UserDefaults
    private(set) var states: [PermissionKind: PermissionState] = [:]

    init(providers: [PermissionKind: any PermissionProvider], defaults: UserDefaults = .standard) {
        self.providers = providers
        self.defaults = defaults
    }

    func state(_ kind: PermissionKind) -> PermissionState { states[kind] ?? .notAsked }

    func refresh(_ kind: PermissionKind) async {
        guard let provider = providers[kind] else { return }
        states[kind] = await provider.state()
    }

    /// Whether the prompt should show: the system has not asked, and the user has not said "not now".
    func shouldOffer(_ kind: PermissionKind) -> Bool {
        state(kind) == .notAsked && !isDeclined(kind)
    }

    /// The user chose "Allow": the system's own prompt follows.
    func allow(_ kind: PermissionKind) async {
        guard let provider = providers[kind], state(kind) == .notAsked else { return }
        defaults.removeObject(forKey: Self.declinedKey(kind))
        states[kind] = await provider.request()
        Log.permissions.notice("\(kind.rawValue, privacy: .public) permission is now \(String(describing: self.state(kind)), privacy: .public)")
    }

    /// The user chose "Not now".
    func decline(_ kind: PermissionKind) {
        defaults.set(true, forKey: Self.declinedKey(kind))
    }

    func isDeclined(_ kind: PermissionKind) -> Bool { defaults.bool(forKey: Self.declinedKey(kind)) }

    /// Changing a refused permission happens in System Settings.
    func openSettings(_ kind: PermissionKind) { NSWorkspace.shared.open(kind.settingsURL) }

    static func declinedKey(_ kind: PermissionKind) -> String { "permission.declined.\(kind.rawValue)" }
}

/// The prompt: what for, why, and two choices. Refused: where to change it. Granted: nothing.
struct PermissionPrompt: View {
    let kind: PermissionKind
    @Bindable var center: PermissionCenter
    /// The gallery draws the prompt even in `--demo`, where the app itself asks for nothing.
    var showsInDemo = false

    var body: some View {
        Group {
            if DemoMode.isOn && !showsInDemo {
                // The demo data set asks for nothing.
                EmptyView()
            } else if center.shouldOffer(kind) {
                row {
                    Button("Not now") { center.decline(kind) }
                    Button("Allow") { Task { await center.allow(kind) } }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            } else if center.state(kind) == .denied {
                row {
                    Button("Open System Settings") { center.openSettings(kind) }
                }
            }
        }
        .task { await center.refresh(kind) }
    }

    private func row<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: kind.symbol).symbolRenderingMode(.hierarchical).font(.title3).frame(width: 22)
            VStack(alignment: .leading, spacing: 6) {
                Text(kind.title).font(.headline)
                Text(kind.reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { buttons() }.controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

// MARK: System providers

/// Location through Core Location. Sightglass never starts location updates: the
/// authorisation alone lets CoreWLAN return the network name.
@MainActor
final class LocationPermission: NSObject, PermissionProvider, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<PermissionState, Never>?

    override init() {
        super.init()
        manager.delegate = self
    }

    func state() async -> PermissionState { Self.map(manager.authorizationStatus) }

    func request() async -> PermissionState {
        guard manager.authorizationStatus == .notDetermined else { return Self.map(manager.authorizationStatus) }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard status != .notDetermined, let waiting = self.waiting else { return }
            self.waiting = nil
            waiting.resume(returning: Self.map(status))
        }
    }

    static func map(_ status: CLAuthorizationStatus) -> PermissionState {
        switch status {
        case .notDetermined: .notAsked
        case .authorizedAlways, .authorizedWhenInUse: .granted
        case .denied: .denied
        case .restricted: .unavailable(String(localized: "Location is restricted on this Mac"))
        @unknown default: .unavailable(String(localized: "Unknown Location state"))
        }
    }
}

/// Notifications through UserNotifications. The notification center needs an app bundle;
/// outside one (a bare development binary) the permission is unavailable.
@MainActor
final class NotificationPermission: PermissionProvider {
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func state() async -> PermissionState {
        guard let center else { return .outsideApp }
        return Self.map(await center.notificationSettings().authorizationStatus)
    }

    func request() async -> PermissionState {
        guard let center else { return .outsideApp }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await state()
    }

    static func map(_ status: UNAuthorizationStatus) -> PermissionState {
        switch status {
        case .notDetermined: .notAsked
        case .authorized, .provisional, .ephemeral: .granted
        case .denied: .denied
        @unknown default: .unavailable(String(localized: "Unknown notification state"))
        }
    }
}

// MARK: Menu bar

/// When macOS keeps the item out of the menu bar (System Settings › Menu Bar › Allow in the
/// Menu Bar, or no room beside the notch), the app is unreachable. This guide says how to
/// bring it back.
///
/// `AppDelegate` calls `checkAfterLaunch(items:)`, which shows it once when every item is hidden.
struct MenuBarHiddenGuide: View {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!
    static let shownKey = "menuBarGuide.shown"
    /// Closes the window it is shown in.
    var done: () -> Void = {}

    /// Shown only when every Sightglass item is hidden (an item still visible is a way back
    /// in), and only once: after that the guide stays in Troubleshooting.
    static func shouldShow(hidden: [Bool], alreadyShown: Bool) -> Bool {
        !alreadyShown && !hidden.isEmpty && hidden.allSatisfy { $0 }
    }

    private static var window: NSWindow?

    /// Checks the items once, a few seconds after launch, and shows the guide if they are all hidden.
    @MainActor
    static func checkAfterLaunch(items: @escaping @MainActor () -> [NSStatusItem], defaults: UserDefaults = .standard) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            let hidden = items().map { isHidden(statusItem: $0) }
            guard shouldShow(hidden: hidden, alreadyShown: defaults.bool(forKey: shownKey)) else { return }
            defaults.set(true, forKey: shownKey)
            Log.menuBar.notice("Every menu bar item is hidden; showing the guide")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 240),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = String(localized: "Sightglass")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: MenuBarHiddenGuide { Self.window?.close(); Self.window = nil })
            window.center()
            Self.window = window
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }

    /// Whether the status item is not on screen: no window, or a window that is not visible.
    @MainActor
    static func isHidden(statusItem: NSStatusItem) -> Bool {
        guard statusItem.isVisible, let window = statusItem.button?.window else { return true }
        return !window.occlusionState.contains(.visible)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Sightglass is hidden from the menu bar", systemImage: "menubar.rectangle")
                .font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                step(1, String(localized: "Open System Settings › Menu Bar."))
                step(2, String(localized: "Under Allow in the Menu Bar, turn on Sightglass."))
                step(3, String(localized: "If the menu bar is full, hold ⌘ and drag other items aside."))
            }
            HStack {
                Button("Done", action: done)
                Button("Open menu bar settings") { NSWorkspace.shared.open(Self.settingsURL); done() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(number, format: .number).monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
