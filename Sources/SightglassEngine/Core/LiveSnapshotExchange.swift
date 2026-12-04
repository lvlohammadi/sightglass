import Foundation

/// How the command-line tool reads the sample the running app shows, instead of sampling on its own.
///
/// The tool posts a distributed notification; the app answers by writing the snapshot it is
/// showing to a file only this user can read, then the tool reads it. Nothing is written unless
/// asked, the app answers at most twice a second, and the file holds only what `sightglass
/// vitals --json` prints anyway. One exchange per bundle identifier, so a renamed copy of the app
/// (a measurement copy) never answers for the installed one.
public struct LiveSnapshotExchange: Sendable {
    public static let appBundleIdentifier = "io.github.lvlohammadi.sightglass"

    public var bundleIdentifier: String
    public var directory: URL

    public init(bundleIdentifier: String = Self.appBundleIdentifier, directory: URL = Self.defaultDirectory) {
        self.bundleIdentifier = bundleIdentifier
        self.directory = directory
    }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Sightglass", isDirectory: true)
    }

    /// The notification the tool posts to ask for the current sample.
    public var requestName: Notification.Name { Notification.Name("\(bundleIdentifier).liveSnapshot.request") }

    public var fileURL: URL { directory.appendingPathComponent("live-snapshot-\(bundleIdentifier).json") }

    /// What the app writes: the snapshot it shows, when, and who wrote it.
    public struct Answer: Codable, Sendable {
        public var writtenAt: Date
        public var appPid: Int32
        public var appVersion: String
        public var snapshot: Snapshot

        public init(writtenAt: Date, appPid: Int32, appVersion: String, snapshot: Snapshot) {
            self.writtenAt = writtenAt; self.appPid = appPid; self.appVersion = appVersion; self.snapshot = snapshot
        }
    }

    /// Writes an answer atomically, readable only by this user.
    public func write(_ answer: Answer) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(answer)
        // Created with mode 0600 and then renamed into place: the answer is never on disk, even
        // for a moment, with the default permissions.
        let temporary = fileURL.path + ".\(getpid()).tmp"
        unlink(temporary)
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let written = data.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        // A short write that is not an error leaves no code of its own.
        let writeCode = written < 0 ? errno : EIO
        close(fd)
        guard written == data.count, rename(temporary, fileURL.path) == 0 else {
            let code = written == data.count ? errno : writeCode
            unlink(temporary)
            throw POSIXError(.init(rawValue: code) ?? .EIO)
        }
    }

    /// The answer on disk, when it was written at or after `notBefore`.
    public func read(notBefore: Date) -> Answer? {
        guard let data = try? Data(contentsOf: fileURL),
              let answer = try? JSONDecoder().decode(Answer.self, from: data),
              answer.writtenAt >= notBefore else { return nil }
        return answer
    }
}

/// The app's side: answers requests with the snapshot it shows, at most once per `minimumGap`.
public final class LiveSnapshotResponder: @unchecked Sendable {
    private let exchange: LiveSnapshotExchange
    private let current: @Sendable () -> Snapshot?
    private let version: String
    private let minimumGap: TimeInterval
    private let lock = NSLock()
    private var lastAnswer: Date?
    private var observer: NSObjectProtocol?

    public init(exchange: LiveSnapshotExchange, version: String, minimumGap: TimeInterval = 0.5,
                current: @escaping @Sendable () -> Snapshot?) {
        self.exchange = exchange; self.version = version; self.minimumGap = minimumGap; self.current = current
    }

    public func start() {
        observer = DistributedNotificationCenter.default().addObserver(forName: exchange.requestName, object: nil, queue: .main) { [weak self] _ in
            self?.answer(now: Date())
        }
    }

    public func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
    }

    /// Writes the current snapshot; false when rate-limited or nothing has been sampled yet.
    @discardableResult
    public func answer(now: Date) -> Bool {
        let allowed: Bool = lock.withLock {
            if let last = lastAnswer, now.timeIntervalSince(last) < minimumGap { return false }
            return true
        }
        guard allowed, let snapshot = current() else { return false }
        // Only an answer that was written counts against the limit: a request before the first
        // sample, or a write that failed, must not make the next request go unanswered.
        guard (try? exchange.write(.init(writtenAt: now, appPid: getpid(), appVersion: version, snapshot: snapshot))) != nil else { return false }
        lock.withLock { lastAnswer = now }
        return true
    }
}

/// The tool's side: asks and waits briefly.
public enum LiveSnapshotClient {
    /// The running app's current sample, or nil when it does not answer within `timeout`.
    public static func fetch(_ exchange: LiveSnapshotExchange = LiveSnapshotExchange(), timeout: TimeInterval = 1) async -> LiveSnapshotExchange.Answer? {
        let asked = Date()
        DistributedNotificationCenter.default().postNotificationName(exchange.requestName, object: nil, userInfo: nil, deliverImmediately: true)
        let deadline = asked.addingTimeInterval(timeout)
        while Date() < deadline {
            if let answer = exchange.read(notBefore: asked.addingTimeInterval(-0.05)) { return answer }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return nil
    }
}
