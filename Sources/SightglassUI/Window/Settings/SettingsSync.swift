import AppKit
import Foundation
import Observation
import SwiftUI

/// Settings sync without iCloud: the settings file of Settings › General › Export, kept in a
/// folder you choose (one a sync service already copies between your Macs). Off by default.
///
/// While on, a change of settings is written to `Sightglass Settings.plist` in that folder a
/// few seconds later, and a file written by another Mac is read when the folder changes. What
/// only means something on one Mac stays out, as in Export (`SettingsTransfer.isLocal`). The
/// app reads most settings at launch, so settings from another Mac take effect after a restart,
/// which Settings offers. The last one written wins; keys another Mac reset are not removed.
@MainActor @Observable
final class SettingsSync {
    static let shared = SettingsSync()
    static let fileName = "Sightglass Settings.plist"
    static let folderKey = "sync.folder"
    static let machineKey = "sync.machine"

    enum Status: Equatable {
        case off
        case synced(Date)
        /// Settings from another Mac were applied; a restart makes them take effect.
        case appliedFromOtherMac(Date)
        case failed(String)
    }

    private(set) var folder: URL?
    private(set) var status: Status = .off

    private let defaults: UserDefaults
    private let domainName: String
    /// This Mac's id in the file, so a Mac never applies what it wrote itself.
    let machine: String
    @ObservationIgnored private var lastWritten: [String: NSObject]?
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var defaultsObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard, domainName: String = SettingsTransfer.domainName) {
        self.defaults = defaults
        self.domainName = domainName
        if let id = defaults.string(forKey: Self.machineKey) {
            machine = id
        } else {
            machine = UUID().uuidString
            defaults.set(machine, forKey: Self.machineKey)
        }
        folder = defaults.string(forKey: Self.folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    var isOn: Bool { folder != nil }
    var fileURL: URL? { folder?.appendingPathComponent(Self.fileName) }

    /// Starts syncing if it was on when the app last quit: reads the folder first, then watches.
    func start() {
        guard folder != nil else { return }
        readFromFolder()
        startWatching()
    }

    /// Turns sync on with `folder`. If the folder already holds settings from another Mac they
    /// are applied (a restart is offered); otherwise this Mac's settings are written there.
    func turnOn(folder: URL) {
        self.folder = folder
        defaults.set(folder.path, forKey: Self.folderKey)
        readFromFolder()
        // Another Mac's settings were just applied, or the file cannot be used: leave it as it
        // is. Otherwise (no file, or this Mac's own) write this Mac's settings.
        switch status {
        case .appliedFromOtherMac, .failed: break
        case .off, .synced: write()
        }
        startWatching()
    }

    /// Puts a state on show without touching any folder (`--render` only).
    func showForGallery(folder: URL, status: Status) {
        self.folder = folder
        self.status = status
    }

    func turnOff() {
        stopWatching()
        folder = nil
        defaults.removeObject(forKey: Self.folderKey)
        status = .off
    }

    // MARK: Writing

    private func settingsNow() -> [String: Any] {
        (defaults.persistentDomain(forName: domainName) ?? [:]).filter { !SettingsTransfer.isLocal($0.key) && !$0.key.hasPrefix("sync.") }
    }

    /// The file this Mac would write now.
    func fileContents(now: Date = Date()) -> [String: Any] {
        var file = SettingsTransfer.export(settingsNow())
        file["machine"] = machine
        file["written"] = now
        return file
    }

    /// Writes the settings when they differ from what was last written.
    func write(now: Date = Date()) {
        guard let url = fileURL else { return }
        let settings = settingsNow() as? [String: NSObject] ?? [:]
        guard settings != lastWritten else { return }
        guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) else {
            status = .failed(String(localized: "The sync folder is missing. Choose it again, or another folder."))
            return
        }
        // A newer Sightglass on another Mac wrote this file: overwriting it with this older
        // format would lose its settings.
        if let version = Self.formatVersion(at: url), version > SettingsTransfer.formatVersion {
            status = .failed(SettingsTransfer.Failure.newerFormat(version).localizedDescription)
            return
        }
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: fileContents(now: now), format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
            lastWritten = settings
            status = .synced(now)
        } catch {
            status = .failed(String(localized: "The settings file could not be written: \(error.localizedDescription)"))
        }
    }

    /// The format version of the file at `url`, when it is a readable settings file.
    static func formatVersion(at url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url),
              let file = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              file["format"] as? String == SettingsTransfer.marker else { return nil }
        return file["version"] as? Int
    }

    /// A settings change: written two seconds later, so a slider drag writes once.
    private func settingsChanged() {
        pendingWrite?.cancel()
        pendingWrite = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    // MARK: Reading

    /// Applies the folder's file when another Mac wrote it and it differs from this Mac's
    /// settings. Returns whether there was a file to consider.
    @discardableResult
    func readFromFolder() -> Bool {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return false }
        do {
            // A sync service can leave a half-copied file for a moment; it is read again when
            // the folder changes, and nothing is applied from it meanwhile.
            guard let file = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                status = .failed(String(localized: "The settings file in the sync folder cannot be read. It is read again when it changes."))
                return true
            }
            let incoming = try SettingsTransfer.settings(from: file)
            guard Self.shouldApply(fileMachine: file["machine"] as? String, mine: machine,
                                   incoming: incoming, current: settingsNow()) else { return true }
            for (key, value) in incoming where !key.hasPrefix("sync.") { defaults.set(value, forKey: key) }
            lastWritten = settingsNow() as? [String: NSObject]
            status = .appliedFromOtherMac(file["written"] as? Date ?? Date())
        } catch {
            status = .failed(error.localizedDescription)
        }
        return true
    }

    /// Another Mac's file with settings that differ from these.
    nonisolated static func shouldApply(fileMachine: String?, mine: String, incoming: [String: Any], current: [String: Any]) -> Bool {
        guard fileMachine != mine else { return false }
        return incoming.contains { key, value in
            guard let mineValue = current[key] as? NSObject, let theirs = value as? NSObject else { return true }
            return mineValue != theirs
        }
    }

    // MARK: Watching

    private func startWatching() {
        stopWatching()
        guard let folder else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { status = .failed(String(localized: "The folder cannot be read")); return }
        // Sync services replace the file, which changes the folder: watch the folder.
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { _ = self?.readFromFolder() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
    }

    private func stopWatching() {
        watcher?.cancel()
        watcher = nil
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        pendingWrite?.cancel()
    }
}

/// Settings › General › Sync: the switch, the folder and what happened last.
struct SettingsSyncGroup: View {
    @Bindable var sync: SettingsSync

    var body: some View {
        SettingsGroup(title: String(localized: "Sync")) {
            AdaptiveRow(String(localized: "Sync settings through a folder")) {
                Toggle("", isOn: Binding(get: { sync.isOn }, set: { on in on ? choose() : sync.turnOff() }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            .help(String(localized: "Keeps your settings in a folder that a sync service copies between your Macs. Nothing is sent by Sightglass itself."))
            if let folder = sync.folder {
                Hairline()
                AdaptiveRow(String(localized: "Folder")) {
                    Text((folder.path as NSString).abbreviatingWithTildeInPath).foregroundStyle(Tokens.Palette.text2)
                        .lineLimit(1).truncationMode(.middle)
                    Button(String(localized: "Change…")) { choose() }
                }
                Hairline()
                HStack(spacing: 8) {
                    Text(statusText).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    if case .appliedFromOtherMac = sync.status {
                        Button(String(localized: "Restart")) { Relaunch.now() }.buttonStyle(.borderedProminent).controlSize(.small)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
    }

    private var statusText: String {
        switch sync.status {
        case .off: String(localized: "Waiting for the first change")
        case .synced(let date): String(localized: "Written \(date.formatted(.relative(presentation: .named)))")
        case .appliedFromOtherMac: String(localized: "Settings from another Mac were applied. Restart to use them.")
        case .failed(let reason): reason
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Sync Here")
        panel.message = String(localized: "Choose a folder your Macs share, for example one a sync service keeps up to date.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sync.turnOn(folder: url)
    }
}
