import AppKit
import SwiftUI
import SightglassDeveloper
import SightglassEngine

/// Actions that open or copy something. None changes anything, so none needs a confirmation.
enum OpenAction: Equatable {
    case openInEditor(path: String)
    case openInTerminal(path: String)
    case revealInFinder(path: String)
    case openInBrowser(port: ListeningPort)
    case copyURL(port: ListeningPort)
    case copyContainerID(id: String)
    case openLogs(containerID: String, socketPath: String)
}

/// Exactly what an open action does: which app opens which target, or what goes on the pasteboard.
/// Built as a value so tests check it without opening anything.
struct OpenPlan: Equatable {
    enum Kind: Equatable {
        /// Open `target` with the app whose bundle identifier is `app` (the default app when nil).
        case open(target: URL, app: String?)
        case reveal(URL)
        case copy(String)
        /// Write `script` to a `.command` file and open it with Terminal.
        case runInTerminal(script: String)
    }
    var kind: Kind
}

enum DeveloperOpener {
    /// Editors in order of preference; the first installed one is used.
    static let editors = ["com.todesktop.230313mzl4w4u92", "com.microsoft.VSCode", "dev.zed.Zed", "com.sublimetext.4", "com.apple.dt.Xcode"]
    /// Terminals in order of preference; Terminal itself is always present.
    static let terminals = ["com.mitchellh.ghostty", "dev.warp.Warp-Stable", "com.googlecode.iterm2", "com.apple.Terminal"]
    /// Where the docker command line usually is; the first that exists is used.
    static let dockerPaths = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker",
                              NSHomeDirectory() + "/.orbstack/bin/docker"]

    static func plan(_ action: OpenAction, installed: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
                     exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> OpenPlan {
        switch action {
        case .openInEditor(let path):
            return OpenPlan(kind: .open(target: URL(fileURLWithPath: path, isDirectory: true), app: editors.first(where: installed)))
        case .openInTerminal(let path):
            return OpenPlan(kind: .open(target: URL(fileURLWithPath: path, isDirectory: true), app: terminals.first(where: installed) ?? "com.apple.Terminal"))
        case .revealInFinder(let path):
            return OpenPlan(kind: .reveal(URL(fileURLWithPath: path)))
        case .openInBrowser(let port):
            return OpenPlan(kind: .open(target: url(for: port), app: nil))
        case .copyURL(let port):
            return OpenPlan(kind: .copy(url(for: port).absoluteString))
        case .copyContainerID(let id):
            return OpenPlan(kind: .copy(id))
        case .openLogs(let id, let socket) where socket.hasSuffix("/container"):
            // Apple's tool: its own logs command (the endpoint's path is the binary).
            return OpenPlan(kind: .runInTerminal(script: "#!/bin/sh\nexec \(quote(socket)) logs --follow -n 200 \(quote(id))\n"))
        case .openLogs(let id, let socket):
            let docker = dockerPaths.first(where: exists) ?? "docker"
            let script = "#!/bin/sh\nexec \(quote(docker)) -H \(quote("unix://" + socket)) logs --tail 200 --follow \(quote(id))\n"
            return OpenPlan(kind: .runInTerminal(script: script))
        }
    }

    /// `http://localhost:<port>` for a port on every interface or loopback; the bound address otherwise.
    static func url(for port: ListeningPort) -> URL {
        let specific = port.addresses.first { !["*", "0.0.0.0", "::", "127.0.0.1", "::1"].contains($0) }
        let host = specific.map { $0.contains(":") ? "[\($0)]" : $0 } ?? "localhost"
        return URL(string: "http://\(host):\(port.port)") ?? URL(fileURLWithPath: "/")
    }

    /// Single-quotes a shell word.
    static func quote(_ word: String) -> String { "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    @MainActor static func run(_ action: OpenAction) {
        switch plan(action).kind {
        case .open(let target, let app):
            if let app, let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
                NSWorkspace.shared.open([target], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.open(target)
            }
        case .reveal(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .runInTerminal(let script):
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("sightglass-logs-\(UUID().uuidString.prefix(8)).command")
            guard (try? Data(script.utf8).write(to: file)) != nil else { return }
            chmod(file.path, 0o700)
            if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }
}

// MARK: Menus shared by the panel rows and the area tables

/// Open in editor, terminal or Finder.
struct WorktreeOpenButtons: View {
    var path: String
    var body: some View {
        Button("Open in editor") { DeveloperOpener.run(.openInEditor(path: path)) }
        Button("Open in Terminal") { DeveloperOpener.run(.openInTerminal(path: path)) }
        Button("Reveal in Finder") { DeveloperOpener.run(.revealInFinder(path: path)) }
    }
}

/// Remove, in the worktree rows' menus: the removal the worktree allows (confirmed first), with
/// the removal that also deletes its branch when that is allowed, or the reason it is not offered.
struct WorktreeRemoveButtons: View {
    var path: String
    var branch: String?
    var repositoryRoot: String
    var removal: WorktreeRemoval
    /// The branch that may go with the worktree (`WorktreeRemoval.branchRemoved`); nil leaves that offer out.
    var branchToRemove: String? = nil
    var request: (DeveloperAction) -> Void
    var body: some View {
        Divider()
        switch removal {
        case .plain, .missing:
            Button("Remove worktree…", role: .destructive, action: ask)
            if branchToRemove != nil {
                Button("Remove worktree and branch…", role: .destructive, action: askWithBranch)
            }
        case .discardingChanges:
            Button("Remove with uncommitted changes…", role: .destructive, action: ask)
        case .blocked(let reason):
            Button(String(localized: "Cannot remove: \(reason)")) {}.disabled(true)
        }
    }

    private func ask() {
        if let action = removal.action(path: path, branch: branch, repositoryRoot: repositoryRoot) { request(action) }
    }

    private func askWithBranch() {
        if let branchToRemove { request(.removeWorktreeAndBranch(path: path, branch: branchToRemove, repositoryRoot: repositoryRoot)) }
    }
}

/// Start (stopped only), copy ID, open logs, restart and stop (running only, confirmed first).
struct ContainerActionButtons: View {
    var id: String
    var name: String
    var running: Bool
    var runtime: ContainerRuntimeEndpoint
    var request: (DeveloperAction) -> Void
    var body: some View {
        if running {
            Button("Restart…") { request(.restartContainer(id: id, name: name, runtime: runtime)) }
            Button("Stop…", role: .destructive) { request(.stopContainer(id: id, name: name, runtime: runtime)) }
        } else {
            Button("Start") { request(.startContainer(id: id, name: name, runtime: runtime)) }
        }
        Button("Copy ID") { DeveloperOpener.run(.copyContainerID(id: id)) }
        Button("Open logs in Terminal") { DeveloperOpener.run(.openLogs(containerID: id, socketPath: runtime.socketPath)) }
    }
}

/// Open in browser, copy URL, quit the owner (confirmed first).
struct PortActionButtons: View {
    var port: ListeningPort
    var request: ((DeveloperAction) -> Void)?
    var body: some View {
        Button("Open in browser") { DeveloperOpener.run(.openInBrowser(port: port)) }
        Button("Copy URL") { DeveloperOpener.run(.copyURL(port: port)) }
        if let request { Button("Quit \(port.processName)…") { request(.quitProcess(pid: port.pid, name: port.processName, port: port.port)) } }
    }
}
