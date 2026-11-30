import Foundation
import Observation
import SightglassHistory

/// How long history on disk is kept and how large its file may grow (PRD 7.3). Both apply
/// when the recorder starts, so a change takes effect at the next launch.
@MainActor @Observable
final class HistorySettings {
    /// Days the coarsest tier keeps. The finer tiers keep what the ladder gives them (1 h at
    /// 1 s, a day at 10 s, a week at 1 min), cut short when the retention is shorter.
    static let retentionChoices: [Int] = [7, 30, 90, 365]
    static let capChoicesMB: [Int] = [50, 100, 200, 500, 1_000]
    static let defaultRetentionDays = 90
    static let defaultCapMB = 200
    static let shared = HistorySettings()

    private let defaults: UserDefaults
    var retentionDays: Int { didSet { defaults.set(retentionDays, forKey: "history.retentionDays") } }
    var capMB: Int { didSet { defaults.set(capMB, forKey: "history.capMB") } }
    /// Per-app network traffic recorded while no Network view is open. Off by default: it keeps
    /// the per-connection statistics feed polling every 10 s, about 0.4% of a core.
    var recordNetworkInBackground: Bool { didSet { defaults.set(recordNetworkInBackground, forKey: Self.networkKey) } }
    static let networkKey = "history.recordNetworkInBackground"
    /// Internet quality probed every minute while no Network view is open (router round trip,
    /// and the public target and DNS host when set). Off by default.
    var recordQualityInBackground: Bool { didSet { defaults.set(recordQualityInBackground, forKey: Self.qualityKey) } }
    static let qualityKey = "history.recordQualityInBackground"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let days = defaults.integer(forKey: "history.retentionDays")
        retentionDays = Self.retentionChoices.contains(days) ? days : Self.defaultRetentionDays
        let cap = defaults.integer(forKey: "history.capMB")
        capMB = Self.capChoicesMB.contains(cap) ? cap : Self.defaultCapMB
        recordNetworkInBackground = defaults.bool(forKey: Self.networkKey)
        recordQualityInBackground = defaults.bool(forKey: Self.qualityKey)
    }

    /// `base` with this retention and cap.
    func configuration(_ base: HistoryConfiguration = HistoryConfiguration()) -> HistoryConfiguration {
        Self.configuration(base, retentionDays: retentionDays, capMB: capMB)
    }

    static func configuration(_ base: HistoryConfiguration, retentionDays: Int, capMB: Int) -> HistoryConfiguration {
        var configuration = base
        let retention = Int64(retentionDays) * 86_400_000
        configuration.vitalsTiers = ladder(base.vitalsTiers, retentionMilliseconds: retention)
        configuration.ownerTiers = ladder(base.ownerTiers, retentionMilliseconds: retention)
        configuration.storageCapBytes = Int64(capMB) * 1_024 * 1_024
        return configuration
    }

    /// The ladder with its coarsest tier keeping `retention`; tiers that would keep longer
    /// than that are dropped, so retention still grows tier by tier. Falls back to the
    /// original ladder if the result would not be valid.
    static func ladder(_ ladder: TierLadder, retentionMilliseconds retention: Int64) -> TierLadder {
        guard !ladder.tiers.isEmpty else { return ladder }
        // The first tier that already keeps long enough becomes the coarsest; with none,
        // the last tier keeps longer.
        let index = ladder.tiers.firstIndex { $0.retentionMilliseconds >= retention } ?? ladder.tiers.count - 1
        let coarsest = ladder.tiers[index]
        var tiers = Array(ladder.tiers[..<index]).filter { $0.retentionMilliseconds < retention }
        tiers.append(Tier(widthSeconds: coarsest.widthMilliseconds / 1_000,
                          retentionSeconds: max(retention, coarsest.widthMilliseconds) / 1_000))
        return TierLadder(tiers) ?? ladder
    }

    /// The history file's size on disk now, with its write-ahead log.
    static func fileSize(at url: URL = HistoryConfiguration.defaultFileURL) -> Int64? {
        let paths = [url.path, url.path + "-wal", url.path + "-shm"]
        let sizes = paths.compactMap { try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? Int64 }
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }
}
