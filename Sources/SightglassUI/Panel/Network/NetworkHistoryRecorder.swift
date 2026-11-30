import Foundation
import SightglassEngine
import SightglassHistory
import SightglassNetwork

/// Records per-app network traffic into the recorded history (for the "Network traffic" alert rule
/// and receipts), and saves the per-site traffic history so totals survive a relaunch.
///
/// One sampler: the open Network panel or window samples on its own cadence; when none is open,
/// this samples every `interval`. Every window lands once in the module's traffic history, so each
/// closed minute is read from there and written as one usage sample with the network measures only.
@MainActor
final class NetworkHistoryRecorder {
    typealias Writer = @Sendable (UsageSample) async -> Void

    private let source: any NetworkFeedSource
    private let isViewOpen: @MainActor () -> Bool
    private let privacy: @MainActor () -> PrivacySettings
    /// Whether to sample while no view does (Settings › History › Recording). Off by default.
    private let inBackground: @MainActor () -> Bool
    private let archiveURL: URL?
    private let interval: Double
    private var loop: Task<Void, Never>?
    private var lastMinute: Date?
    private var lastSave = Date.distantPast
    /// Where each owner's processes ran, per minute (start), from the engine's worktree slices.
    private var placements: [Date: Placements] = [:]
    private var attribution: @MainActor () -> Attribution? = { nil }

    init(source: any NetworkFeedSource, isViewOpen: @escaping @MainActor () -> Bool, privacy: @escaping @MainActor () -> PrivacySettings,
         inBackground: @escaping @MainActor () -> Bool = { false },
         archiveURL: URL? = NetworkHistoryRecorder.defaultArchiveURL, interval: Double = 10) {
        self.source = source
        self.isViewOpen = isViewOpen
        self.privacy = privacy
        self.inBackground = inBackground
        self.archiveURL = archiveURL
        self.interval = interval
    }

    /// The app's recorder, over the shared network source and the panel's privacy choices.
    static let shared = NetworkHistoryRecorder(source: NetworkPanelModel.sharedSource, isViewOpen: { NetworkPanelModel.shared.isActive },
                                               privacy: { NetworkPanelModel.shared.privacy },
                                               inBackground: { HistorySettings.shared.recordNetworkInBackground })

    /// Where the per-site history is saved: beside the recorded history, in the user's Library.
    static var defaultArchiveURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sightglass/network-traffic.json")
    }

    /// Restores the saved history, then records until `stop()`. `attribution` gives the engine's
    /// latest owners-by-worktree, so a minute of an app's traffic can be charged to its worktree.
    func start(attribution: @escaping @MainActor () -> Attribution? = { nil }, writer: @escaping Writer) {
        guard loop == nil else { return }
        self.attribution = attribution
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick(now: Date(), writer: writer)
                try? await Task.sleep(for: .seconds(self.interval), tolerance: .seconds(2))
            }
        }
    }

    func stop() async {
        loop?.cancel()
        loop = nil
        await save(now: Date())
    }

    private var restored = false

    /// Loads the saved per-site history once, when something first reads the network.
    func restoreIfNeeded() async {
        guard !restored else { return }
        restored = true
        await restore()
    }

    /// Whether the saved history is in memory (tests: the menu bar alone does not load it).
    var hasRestored: Bool { restored }

    func restore() async {
        guard let url = archiveURL, let data = try? Data(contentsOf: url),
              let archive = try? JSONDecoder.history.decode(TrafficArchive.self, from: data), archive.version == 1 else { return }
        await source.restore(archive)
    }

    /// One step: sample if no view does and background recording is on, write each closed
    /// minute, save every five minutes. With background recording off and no view open, the
    /// per-connection feed is not polled: only minutes a view sampled are recorded.
    func tick(now: Date, writer: Writer) async {
        // Nothing reads the network: the saved per-site history (several MB) stays on disk and
        // nothing is written or saved.
        guard isViewOpen() || inBackground() else { return }
        await restoreIfNeeded()
        if !isViewOpen() && inBackground() { _ = await source.sample() }
        let minute = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 60) * 60)
        if let current = attribution() { placements[minute, default: Placements()].record(current) }
        let from = lastMinute ?? minute
        var start = from
        while start < minute {
            let report = await source.report(TrafficQuery(range: DateInterval(start: start, end: start.addingTimeInterval(60)), scope: .external))
            if let sample = Self.usage(report, minuteEnd: start.addingTimeInterval(60), placements: placements[start]) { await writer(sample) }
            start.addTimeInterval(60)
        }
        placements = placements.filter { $0.key >= minute }
        lastMinute = minute
        if now.timeIntervalSince(lastSave) >= 300 { await save(now: now) }
    }

    func save(now: Date) async {
        lastSave = now
        guard restored else { return }   // never overwrite the saved history with an unloaded one
        guard let url = archiveURL else { return }
        let settings = privacy()
        await source.setPrivacy(settings) // applies the site retention before saving
        let archive = await source.archive()
        guard let data = try? JSONEncoder.history.encode(archive) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// One closed minute as a usage sample: each app's received and sent payload bytes. Nil when
    /// nothing was attributed (unknown is not zero).
    ///
    /// With `placements`, an app's bytes go to a worktree when every process of that owner seen
    /// in the minute ran in that one worktree; the rest is the remainder (no worktree), so the
    /// worktrees and the remainder add up to the apps. Without placements no worktree is charged.
    static func usage(_ report: TrafficReport, minuteEnd: Date, placements: Placements? = nil) -> UsageSample? {
        guard report.attributionAvailable, !report.apps.isEmpty else { return nil }
        let owners = report.apps.map { a in
            OwnerReading(owner: owner(a.app), values: [.networkIn: OwnerValue(Int64(clamping: a.amount.rxBytes)),
                                                      .networkOut: OwnerValue(Int64(clamping: a.amount.txBytes))])
        }
        var worktrees: [WorktreeReading] = []
        if let placements {
            var byPath: [String?: (rx: UInt64, tx: UInt64)] = [:]
            for a in report.apps {
                let path = placements.onlyWorktree(of: owner(a.app).id)
                let sum = byPath[path] ?? (0, 0)
                byPath[path] = (sum.rx &+ a.amount.rxBytes, sum.tx &+ a.amount.txBytes)
            }
            worktrees = byPath.sorted { ($0.key ?? "\u{10FFFF}") < ($1.key ?? "\u{10FFFF}") }.map { path, sum in
                let ref = path.flatMap { placements.refs[$0] }
                return WorktreeReading(path: path, repository: ref?.repository, branch: ref?.branch,
                                       values: [.networkIn: OwnerValue(Int64(clamping: sum.rx)), .networkOut: OwnerValue(Int64(clamping: sum.tx))])
            }
        }
        return UsageSample(time: minuteEnd, durationNanoseconds: 60_000_000_000, owners: owners, worktrees: worktrees, processes: [])
    }

    /// Which worktrees each owner's processes ran in during one minute.
    struct Placements: Equatable {
        var paths: [OwnerID: Set<String>] = [:]
        /// Owners seen with a process outside every worktree.
        var outside: Set<OwnerID> = []
        var refs: [String: (repository: String?, branch: String?)] = [:]

        static func == (a: Placements, b: Placements) -> Bool { a.paths == b.paths && a.outside == b.outside }

        mutating func record(_ attribution: Attribution) {
            for slice in attribution.worktrees {
                for id in slice.ownerIDs ?? [] {
                    if let path = slice.path { paths[id, default: []].insert(path) } else { outside.insert(id) }
                }
                if let path = slice.path { refs[path] = (slice.repository, slice.branch) }
            }
        }

        /// The one worktree all of an owner's processes ran in, or nil.
        func onlyWorktree(of id: OwnerID) -> String? {
            guard !outside.contains(id), let set = paths[id], set.count == 1 else { return nil }
            return set.first
        }
    }

    /// The engine owner an app row stands for: the same identity the rest of history uses.
    static func owner(_ app: AppRef) -> Owner {
        let prefix = app.kind.rawValue + ":"
        let key = app.key.hasPrefix(prefix) ? String(app.key.dropFirst(prefix.count)) : app.key
        return Owner(id: OwnerID(kind: app.kind, key: key), name: app.name)
    }
}

extension JSONEncoder {
    static var history: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }
}

extension JSONDecoder {
    static var history: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }
}
