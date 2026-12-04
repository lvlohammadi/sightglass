import AppKit
import UniformTypeIdentifiers

/// Settings › General › Export and Import: every choice the app keeps in its defaults, as a
/// property list, to move to another Mac or keep. What only means something on this Mac
/// (window frames, panel positions, permission answers, first run, the last update check)
/// stays out, and is never overwritten by an import.
enum SettingsTransfer {
    static let marker = "io.github.lvlohammadi.sightglass.settings"
    static let formatVersion = 1

    enum Failure: LocalizedError, Equatable {
        case notSettings
        case newerFormat(Int)
        var errorDescription: String? {
            switch self {
            case .notSettings: String(localized: "This file is not a Sightglass settings export.")
            case .newerFormat(let v): String(localized: "This file was written by a newer Sightglass (format \(v)).")
            }
        }
    }

    /// Keys, or key prefixes, that belong to this Mac only.
    static let localPrefixes = [
        "NSWindow Frame", "NSSplitView", "NSNavPanel", "NSNavLast", "NSTableView", "NSToolbar", "NSOSPLastRootDirectory",
        "pinnedPanel", "permission.", "firstRun.", "updates.lastCheck", "selfUpdate.lastCheck", "appUpdates.lastCheck", "sightglass.render", "sync.",
        // Caches, ledgers and "already notified" markers: what this Mac found and announced.
        "updates.lastReport", "updates.notified", "ai.providerIncidents.posted", "insights.ledger", "insights.notifierLedger", "insights.posted",
        "menuBarGuide.shown", SettingsMigrations.lastAppVersionKey,
    ]

    static func isLocal(_ key: String) -> Bool { localPrefixes.contains { key.hasPrefix($0) } }

    /// The file's contents for a defaults domain.
    static func export(_ domain: [String: Any]) -> [String: Any] {
        ["format": marker, "version": formatVersion,
         "settings": domain.filter { !isLocal($0.key) }]
    }

    /// The settings to write from a file's contents, or why it cannot be used.
    static func settings(from file: [String: Any]) throws -> [String: Any] {
        guard file["format"] as? String == marker, let settings = file["settings"] as? [String: Any] else { throw Failure.notSettings }
        let version = file["version"] as? Int ?? 0
        guard version <= formatVersion else { throw Failure.newerFormat(version) }
        var chosen = settings.filter { !isLocal($0.key) }
        // The stored forms the file was written in, so the launch after the import migrates them:
        // a file from before migrations (1.0.3 and earlier) is in the baseline forms.
        chosen[SettingsMigrations.versionKey] = settings[SettingsMigrations.versionKey] as? Int ?? 1
        return chosen
    }

    static var domainName: String { Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName }

    // MARK: With panels

    @MainActor
    static func exportWithPanel(defaults: UserDefaults = .standard) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.propertyList]
        panel.nameFieldStringValue = "Sightglass Settings.plist"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let domain = defaults.persistentDomain(forName: domainName) ?? [:]
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: export(domain), format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Imports a file and offers a restart, since the app reads its settings at launch.
    @MainActor
    static func importWithPanel(defaults: UserDefaults = .standard) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let file = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
            for (key, value) in try settings(from: file) { defaults.set(value, forKey: key) }
            let alert = NSAlert()
            alert.messageText = String(localized: "Settings imported")
            alert.informativeText = String(localized: "Sightglass restarts to use them.")
            alert.addButton(withTitle: String(localized: "Restart"))
            alert.addButton(withTitle: String(localized: "Later"))
            if alert.runModal() == .alertFirstButtonReturn { Relaunch.now() }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
