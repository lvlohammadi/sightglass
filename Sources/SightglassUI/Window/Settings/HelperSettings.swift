import os
import AppKit
import Observation
import SightglassEngine
import SightglassHelperKit
import SwiftUI

/// Installs and removes the optional privileged helper. Both are the owner's explicit
/// actions: the bundled script runs through macOS's own administrator prompt
/// (`do shell script … with administrator privileges`), so nothing installs by itself and no
/// certificate is needed. `SMAppService.daemon` is not used: it needs the app and the daemon
/// to share a Team ID, which an ad-hoc signature does not have.
@MainActor @Observable
final class HelperInstaller {
    static let shared = HelperInstaller()

    private(set) var status: HelperStatus = .notInstalled
    private(set) var working = false
    private(set) var lastError: String?

    /// The bundled scripts, or nil outside an app bundle (a development build).
    var scripts: (install: URL, remove: URL)? {
        let folder = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/helper")
        let install = folder.appendingPathComponent("install-helper.sh"), remove = folder.appendingPathComponent("remove-helper.sh")
        guard Bundle.main.bundleURL.pathExtension == "app",
              FileManager.default.isExecutableFile(atPath: install.path) else { return nil }
        return (install, remove)
    }

    func refresh() async {
        status = await Task.detached { HelperStatus.current() }.value
    }

    func install() async { await run(scripts?.install, arguments: ["\(getuid())"]) }
    func remove() async { await run(scripts?.remove, arguments: []) }

    private func run(_ script: URL?, arguments: [String]) async {
        guard let script else { return }
        working = true
        lastError = nil
        let source = Self.appleScript(script: script.path, arguments: arguments)
        let outcome = await Task.detached { () -> (Int32, String) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let err = Pipe()
            process.standardError = err
            process.standardOutput = FileHandle.nullDevice
            do { try process.run() } catch { return (-1, error.localizedDescription) }
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }.value
        // -128 is "User canceled": the owner said no; nothing to report.
        if outcome.0 != 0, !outcome.1.contains("-128") {
            lastError = outcome.1.trimmingCharacters(in: .whitespacesAndNewlines)
            Log.helper.error("Helper script failed with status \(outcome.0, privacy: .public)")
        }
        try? await Task.sleep(for: .milliseconds(500))
        await refresh()
        Log.helper.notice("Helper status after the script: \(String(describing: self.status), privacy: .public)")
        working = false
    }

    /// `do shell script` for a script and its arguments, each passed through `quoted form of`
    /// so no path or argument is ever read by the shell as anything but one word.
    nonisolated static func appleScript(script: String, arguments: [String]) -> String {
        func literal(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let words = ([script] + arguments).map { "quoted form of \(literal($0))" }.joined(separator: " & \" \" & ")
        return "do shell script \(words) with administrator privileges"
    }
}

/// Settings › Privacy › Privileged helper.
struct HelperSettingsGroup: View {
    @Bindable var installer: HelperInstaller

    var body: some View {
        SettingsGroup(title: String(localized: "Privileged helper")) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Reads the processes of macOS and other accounts, such as WindowServer, so they are measured instead of counted as one remainder. It runs as an administrator, only answers this app, and only reads.")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Hairline()
            AdaptiveRow(String(localized: "Status")) {
                Text(statusText).foregroundStyle(Tokens.Palette.text2)
                if installer.working { ProgressView().controlSize(.small) }
            }
            Hairline()
            AdaptiveRow(String(localized: "Administrator")) {
                switch installer.status {
                case .notInstalled:
                    Button(String(localized: "Install…")) { Task { await installer.install() } }
                        .disabled(installer.scripts == nil || installer.working)
                case .outdated:
                    Button(String(localized: "Update…")) { Task { await installer.install() } }
                        .disabled(installer.scripts == nil || installer.working)
                    Button(String(localized: "Remove…")) { Task { await installer.remove() } }.disabled(installer.working)
                case .running, .notAnswering:
                    Button(String(localized: "Remove…")) { Task { await installer.remove() } }
                        .disabled(installer.scripts == nil || installer.working)
                }
            }
            .help(String(localized: "macOS asks for an administrator's password. Nothing is installed without it."))
            if installer.scripts == nil {
                Text("Install and remove work from the app in Applications.")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
            if let error = installer.lastError {
                Text(error).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.crit)
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .task { await installer.refresh() }
    }

    private var statusText: String {
        switch installer.status {
        case .notInstalled: String(localized: "Not installed")
        case .running(let version): String(localized: "Running, version \(version)")
        case .outdated(let helper): String(localized: "Installed version \(helper) is out of date")
        case .notAnswering(let reason): String(localized: "Installed, not answering: \(reason)")
        }
    }
}
