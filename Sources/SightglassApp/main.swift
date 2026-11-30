import AppKit
import SightglassUI

// Sightglass: what is using this Mac, and why. A menu bar app: no Dock icon
// unless the main window is open.
let arguments = ProcessInfo.processInfo.arguments
if arguments.contains("--check-login-item") {
    // Registers this copy as a login item and unregisters it, printing each state (no UI).
    LoginItemCheck.run()
} else if let index = arguments.firstIndex(of: "--render"), index + 1 < arguments.count {
    // Writes PNGs of every panel and menu bar item from live data, then exits.
    MainActor.assumeIsolated {
        SnapshotRenderer.run(directory: URL(fileURLWithPath: arguments[index + 1]))
    }
} else {
    // One Sightglass at a time: a second launch asks the first to come forward and exits.
    // `--no-single-instance` is for the bundle script's launch check, which must run even
    // while an installed copy is open.
    if !arguments.contains("--no-single-instance") {
        guard MainActor.assumeIsolated({ SingleInstance.claim() }) else { exit(0) }
    }
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
