import AppKit

/// Quit, restart and start-at-login for the status item's context menu.
///
/// Hook in, `MenuBar/StatusBarController.swift`, where the context menu is built:
/// `for item in ShellMenuItems.make() { menu.addItem(item) }` (it starts with a separator).
@MainActor
enum ShellMenuItems {
    static func make(loginItem: LoginItem = .shared) -> [NSMenuItem] {
        loginItem.refresh()
        let login = ActionMenuItem(title: String(localized: "Open at Login")) { loginItem.set(!loginItem.isOn) }
        login.state = loginItem.isOn ? .on : .off
        login.isEnabled = loginItem.isAvailable
        let restart = ActionMenuItem(title: String(localized: "Restart Sightglass")) { Relaunch.now() }
        let quit = ActionMenuItem(title: String(localized: "Quit Sightglass")) { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
        return [.separator(), login, restart, quit]
    }
}

/// A menu item that runs a closure.
@MainActor
final class ActionMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(title: String, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

/// Restarts the app: a small shell waits for this process to exit, then opens the bundle
/// again, so the single-instance lock is free when the new copy starts.
enum Relaunch {
    /// The command that reopens `bundlePath` once `pid` has exited.
    static func command(pid: Int32, bundlePath: String) -> [String] {
        let quoted = "'" + bundlePath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return ["/bin/sh", "-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \(quoted)"]
    }

    @MainActor
    static func now() {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { NSApp.terminate(nil); return }
        let args = command(pid: getpid(), bundlePath: bundle.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: args[0])
        process.arguments = Array(args.dropFirst())
        try? process.run()
        NSApp.terminate(nil)
    }
}
