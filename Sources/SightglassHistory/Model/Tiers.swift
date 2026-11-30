import Foundation

/// One resolution of history: bucket width and how long data stays at that width.
public struct Tier: Sendable, Hashable, Codable {
    /// Bucket width in milliseconds.
    public var widthMilliseconds: Int64
    /// How far back from the newest sample this tier keeps data, in milliseconds.
    public var retentionMilliseconds: Int64

    /// Creates a tier from widths and retention in seconds.
    public init(widthSeconds: Int64, retentionSeconds: Int64) {
        self.widthMilliseconds = widthSeconds * 1_000
        self.retentionMilliseconds = retentionSeconds * 1_000
    }

    /// Bucket width in seconds.
    public var width: TimeInterval { TimeInterval(widthMilliseconds) / 1_000 }
    /// Retention in seconds.
    public var retention: TimeInterval { TimeInterval(retentionMilliseconds) / 1_000 }
}

/// Resolutions from finest to coarsest. Data thins with age: it lives in tier 0 while it is
/// younger than tier 0's retention, is then summed into tier 1, and so on; data older than
/// the last tier's retention is dropped. Each width divides the next, so a coarse bucket is
/// always the exact sum of whole finer buckets.
public struct TierLadder: Sendable, Hashable, Codable {
    /// The tiers, finest first.
    public let tiers: [Tier]

    /// Creates a ladder, or returns nil when widths do not nest or retention does not grow.
    public init?(_ tiers: [Tier]) {
        guard !tiers.isEmpty else { return nil }
        for tier in tiers where tier.widthMilliseconds <= 0 || tier.retentionMilliseconds < tier.widthMilliseconds {
            return nil
        }
        for (a, b) in zip(tiers, tiers.dropFirst()) {
            guard b.widthMilliseconds > a.widthMilliseconds, b.widthMilliseconds % a.widthMilliseconds == 0,
                  b.retentionMilliseconds > a.retentionMilliseconds else { return nil }
        }
        self.tiers = tiers
    }

    private init(unchecked tiers: [Tier]) { self.tiers = tiers }

    /// Number of tiers.
    public var count: Int { tiers.count }
    /// Width of the finest tier in milliseconds.
    public var baseWidthMilliseconds: Int64 { tiers[0].widthMilliseconds }

    /// System vitals (PRD 7.3): 1 s for 1 h, 10 s for 24 h, 1 min for 7 d, 15 min for 90 d.
    public static let vitals = TierLadder(unchecked: [
        Tier(widthSeconds: 1, retentionSeconds: 3_600),
        Tier(widthSeconds: 10, retentionSeconds: 86_400),
        Tier(widthSeconds: 60, retentionSeconds: 7 * 86_400),
        Tier(widthSeconds: 900, retentionSeconds: 90 * 86_400),
    ])

    /// Per-owner use (PRD 7.3): 5 s for 1 h, 1 min for 24 h, 5 min for 7 d, 1 h for 90 d.
    public static let owners = TierLadder(unchecked: [
        Tier(widthSeconds: 5, retentionSeconds: 3_600),
        Tier(widthSeconds: 60, retentionSeconds: 86_400),
        Tier(widthSeconds: 300, retentionSeconds: 7 * 86_400),
        Tier(widthSeconds: 3_600, retentionSeconds: 90 * 86_400),
    ])
}

/// Settings for a history store.
public struct HistoryConfiguration: Sendable {
    /// The database file. Its folder is created when missing.
    public var fileURL: URL
    /// Resolutions for system vitals.
    public var vitalsTiers: TierLadder
    /// Resolutions for per-owner use.
    public var ownerTiers: TierLadder
    /// Owners kept by name per interval and measure; the rest are summed into "other".
    public var topOwners: Int
    /// Upper bound on the database's used size in bytes. When it is exceeded, the oldest
    /// fine-grained data is summed into coarser tiers first, and only then is the oldest
    /// coarse data dropped.
    public var storageCapBytes: Int64
    /// Samples are held in memory and written in one transaction at least this often,
    /// measured in sample time. A crash loses at most this much history.
    public var flushIntervalSeconds: Double
    /// Runs SQLite's `quick_check` when opening, and starts a fresh file if it fails.
    public var checkIntegrityOnOpen: Bool
    /// Schema steps; replaced only by tests.
    var migrations: [Migration] = Schema.migrations

    /// Creates a configuration with the PRD defaults.
    public init(fileURL: URL = HistoryConfiguration.defaultFileURL,
                vitalsTiers: TierLadder = .vitals, ownerTiers: TierLadder = .owners,
                topOwners: Int = 10, storageCapBytes: Int64 = 200 * 1_024 * 1_024,
                flushIntervalSeconds: Double = 5, checkIntegrityOnOpen: Bool = true) {
        self.fileURL = fileURL; self.vitalsTiers = vitalsTiers; self.ownerTiers = ownerTiers
        self.topOwners = max(1, topOwners); self.storageCapBytes = storageCapBytes
        self.flushIntervalSeconds = flushIntervalSeconds; self.checkIntegrityOnOpen = checkIntegrityOnOpen
    }

    /// `~/Library/Application Support/Sightglass/history.sqlite`.
    public static var defaultFileURL: URL { fileURL(bundleIdentifier: Bundle.main.bundleIdentifier) }

    /// The released app's bundle identifier; its copies, and the command-line tool (no bundle),
    /// share `history.sqlite`.
    public static let appBundleIdentifier = "io.github.lvlohammadi.sightglass"

    /// The history file for a bundle identifier. A copy with any other identifier (a measurement
    /// or test copy renamed to `….perf`) gets its own file, `history-<id>.sqlite`, so it can never
    /// write the owner's history.
    public static func fileURL(bundleIdentifier: String?, base: URL? = nil) -> URL {
        let support = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = support.appendingPathComponent("Sightglass", isDirectory: true)
        guard let id = bundleIdentifier, id != appBundleIdentifier else { return folder.appendingPathComponent("history.sqlite") }
        return folder.appendingPathComponent("history-\(id).sqlite")
    }
}
