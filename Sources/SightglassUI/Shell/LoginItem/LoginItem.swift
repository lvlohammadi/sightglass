import SightglassEngine
import os
import AppKit
import Observation
import ServiceManagement
import SwiftUI

/// What the system's login-item service says about this app.
enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case disabled
    /// Registered, but the user has to allow it in System Settings › General › Login Items.
    case requiresApproval
    /// The service has no record of the app. Also what it reports for a copy that was never
    /// registered (checked with `--check-login-item`: `notFound`, then `enabled` after
    /// registering), so it does not mean registering will fail.
    case notFound
}

/// The login-item service, behind a protocol so tests never register anything.
protocol LoginItemService: Sendable {
    func status() -> LoginItemStatus
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// `SMAppService.mainApp`: the app itself as a login item, the system's own mechanism.
/// Works with an ad-hoc signature; needs the app to run from its bundle.
struct SystemLoginItemService: LoginItemService {
    func status() -> LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        case .notRegistered: .disabled
        @unknown default: .disabled
        }
    }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Start at login: off until the user turns it on, and always shown as the system reports it
/// (never as a remembered wish). Read again whenever it is shown, since the user can change
/// it in System Settings at any time.
///
/// Hook in: `LoginItemToggle(loginItem: .shared)` in Settings, and
/// `ShellMenuItems.make(...)` in the status item's context menu (see `ShellMenuItems`).
@MainActor @Observable
final class LoginItem {
    static let shared = LoginItem(service: SystemLoginItemService())

    private let service: any LoginItemService
    private(set) var status: LoginItemStatus
    /// The last error from the service, in its own words, until the next change.
    private(set) var lastError: String?

    /// Whether this process runs from an app bundle; outside one (`swift run`) there is nothing
    /// to register.
    private let inAppBundle: Bool

    init(service: any LoginItemService, inAppBundle: Bool = Bundle.main.bundleURL.pathExtension == "app") {
        self.service = service
        self.inAppBundle = inAppBundle
        self.status = service.status()
    }

    /// What the switch shows: on only when the system says it is enabled or waiting for approval.
    var isOn: Bool { status == .enabled || status == .requiresApproval }
    /// Whether the switch can be used at all: from an app bundle it always can, since a copy
    /// that was never registered reports `notFound` and registers fine. A failure shows its
    /// reason under the switch.
    var isAvailable: Bool { inAppBundle }

    func refresh() { status = service.status() }

    func set(_ on: Bool) {
        lastError = nil
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            lastError = error.localizedDescription
            Log.settings.error("Open at login could not be changed: \(error.localizedDescription, privacy: .private)")
        }
        status = service.status()
        Log.settings.notice("Open at login is \(String(describing: self.status), privacy: .public)")
    }

    func openSystemSettings() { service.openSystemSettings() }
}

/// The switch for Settings: its state is the system's, with the one follow-up each state needs.
struct LoginItemToggle: View {
    @Bindable var loginItem: LoginItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Open at login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
                .disabled(!loginItem.isAvailable)
            switch loginItem.status {
            case .requiresApproval:
                Button("Allow in Login Items…") { loginItem.openSystemSettings() }
                    .buttonStyle(.link)
            case .notFound where !loginItem.isAvailable:
                Text("Available when Sightglass runs from Applications")
                    .font(.caption).foregroundStyle(.secondary)
            case .enabled, .disabled, .notFound:
                EmptyView()
            }
            if let error = loginItem.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .onAppear { loginItem.refresh() }
    }
}
