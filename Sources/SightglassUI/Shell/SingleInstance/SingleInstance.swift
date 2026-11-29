import AppKit
import Darwin

/// One Sightglass at a time. The first copy holds an exclusive `flock` on a file in the
/// user's Application Support folder for as long as it runs (the kernel drops the lock if it
/// crashes); a second copy finds the lock taken, asks the first to come forward through a
/// distributed notification, and exits. A lock file works for the bundled app and for the
/// bare `.build/…/SightglassApp` binary alike, which a bundle-identifier check does not.
///
/// Hook in, `Sources/SightglassApp/main.swift`, before `app.run()` in the normal launch:
/// `guard SingleInstance.claim() else { exit(0) }`
/// and in `AppDelegate.applicationDidFinishLaunching`:
/// `SingleInstance.onReopenRequest { [weak self] in self?.openWindow(.overview) }`
public enum SingleInstance {
    /// What a launch found.
    public enum Outcome: Equatable, Sendable {
        /// This copy holds the lock and should run.
        case primary
        /// Another copy holds it; this one should hand off and exit.
        case secondary
        /// The lock file could not be opened; run anyway rather than refuse to start.
        case unavailable(String)
    }

    /// Per bundle identifier, like the lock: a second launch brings forward its own app only.
    static let reopenNotification = Notification.Name("\(Bundle.main.bundleIdentifier ?? "io.github.lvlohammadi.sightglass").reopen")
    // The lock is held for the life of the process: the descriptor is never closed.
    nonisolated(unsafe) private static var heldDescriptor: Int32 = -1

    /// The default lock file: `~/Library/Application Support/Sightglass/instance.lock`.
    public static var defaultLockURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        // One lock per bundle identifier: two copies of the same app are one instance, while a
        // copy with its own identifier (a measurement or test build) runs beside it.
        let id = Bundle.main.bundleIdentifier ?? "io.github.lvlohammadi.sightglass"
        let name = id == "io.github.lvlohammadi.sightglass" ? "instance.lock" : "instance-\(id).lock"
        return base.appendingPathComponent("Sightglass/\(name)")
    }

    /// Claims the single-instance lock. Returns true when this copy should run. When another
    /// copy is running, asks it to come forward first.
    @discardableResult
    public static func claim(lockURL: URL = defaultLockURL) -> Bool {
        let (outcome, fd) = acquire(at: lockURL)
        switch outcome {
        case .primary:
            heldDescriptor = fd
            return true
        case .secondary:
            DistributedNotificationCenter.default().postNotificationName(
                reopenNotification, object: nil, userInfo: nil, deliverImmediately: true)
            return false
        case .unavailable:
            return true
        }
    }

    /// Calls `handler` on the main actor whenever a second launch asks this copy to come forward.
    @MainActor
    public static func onReopenRequest(_ handler: @escaping @MainActor () -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: reopenNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
    }

    /// Tries to take the lock at `url`. On `.primary` the returned descriptor holds it and must
    /// stay open; otherwise it is -1. Separate from `claim` so tests can hold two at once.
    static func acquire(at url: URL) -> (Outcome, Int32) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return (.unavailable(error.localizedDescription), -1)
        }
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return (.unavailable(String(cString: strerror(errno))), -1) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            // The holder's process id, for a person looking at the file.
            ftruncate(fd, 0)
            let pid = Array("\(getpid())\n".utf8)
            _ = pid.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
            return (.primary, fd)
        }
        let failure = errno
        close(fd)
        return failure == EWOULDBLOCK ? (.secondary, -1) : (.unavailable(String(cString: strerror(failure))), -1)
    }

    /// Gives the lock up (tests only; the app keeps it until it exits).
    static func release(_ fd: Int32) {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
    }
}
