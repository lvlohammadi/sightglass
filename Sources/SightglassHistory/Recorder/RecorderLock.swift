import Darwin
import Foundation

/// One recorder per history database. A second recorder writing the same file records the same
/// usage again: two copies of the app with different bundle identifiers (a release beside a
/// development or measurement build) each pass their own single-instance lock, and on 2026-11-30
/// three of them wrote one database at once, so 5-second buckets held 30 to 56 seconds of
/// per-process windows and a 40-second range showed 54 core-seconds for a process using one core.
///
/// The recorder holds an exclusive `flock` on `<database>.recorder.lock` for as long as it records;
/// the kernel drops it if the process ends. A copy that cannot take it reads the history and does
/// not record.
public final class RecorderLock: @unchecked Sendable {
    private let descriptor: Int32
    /// The lock file.
    public let url: URL

    private init(descriptor: Int32, url: URL) { self.descriptor = descriptor; self.url = url }

    /// The lock file for a database.
    public static func lockURL(for database: URL) -> URL {
        database.deletingLastPathComponent().appendingPathComponent(database.lastPathComponent + ".recorder.lock")
    }

    /// Takes the lock for `database`, or nil when another recorder holds it. A lock file that
    /// cannot be opened at all also gives nil: recording twice is worse than not recording.
    public static func claim(database: URL) -> RecorderLock? {
        let url = lockURL(for: database)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        ftruncate(fd, 0)
        let pid = Array("\(getpid())\n".utf8)
        _ = pid.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        return RecorderLock(descriptor: fd, url: url)
    }

    /// Process id written by the current holder, for a log line; nil when unreadable.
    public static func holder(database: URL) -> Int32? {
        guard let text = try? String(contentsOf: lockURL(for: database), encoding: .utf8) else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    deinit {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}
