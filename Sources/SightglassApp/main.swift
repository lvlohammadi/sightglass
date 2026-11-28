import AppKit

// Sightglass: what is using this Mac, and why. A menu bar app: no Dock icon
// unless the main window is open.
let arguments = ProcessInfo.processInfo.arguments
if let index = arguments.firstIndex(of: "--render"), index + 1 < arguments.count {
    // Writes PNGs of every panel from live data, then exits. Used for docs/screenshots.
    MainActor.assumeIsolated {
        SnapshotRenderer.run(directory: URL(fileURLWithPath: arguments[index + 1]))
    }
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
