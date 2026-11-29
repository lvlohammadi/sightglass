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
    private let archiveURL: URL?
    private let interval: Double
    private var loop: Task<Void, Never>?
    private var lastMinute: Date?
    private var lastSave = Date.distantPast

    init(source: any NetworkFeedSource, isViewOpen: @escaping @MainActor () -> Bool, privacy: @escaping @MainActor () -> PrivacySettings,
         archiveURL: URL? = NetworkHistoryRecorder.defaultArchiveURL, interval: Double = 10) {
        self.source = source
        self.isViewOpen = isViewOpen
        self.privacy = privacy
        self.archiveURL = archiveURL
        self.interval = interval
    }

    /// The app's recorder, over the shared network source and the panel's privacy choices.
    static let shared = NetworkHistoryRecorder(source: NetworkPanelModel.sharedSource, isViewOpen: { NetworkPanelModel.shared.isActive },
                                               privacy: { NetworkPanelModel.shared.privacy })

    /// Where the per-site history is saved: beside the recorded history, in the user's Library.
    static var defaultArchiveURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sightglass/network-traffic.json")
    }

    /// Restores the saved history, then records until `stop()`.
    func start(writer: @escaping Writer) {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.restore()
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

    func restore() async {
        guard let url = archiveURL, let data = try? Data(contentsOf: url),
              let archive = try? JSONDecoder.history.decode(TrafficArchive.self, from: data), archive.version == 1 else { return }
        await source.restore(archive)
    }

    /// One step: sample if no view does, write each closed minute, save every five minutes.
    func tick(now: Date, writer: Writer) async {
        if !isViewOpen() { _ = await source.sample() }
        let minute = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 60) * 60)
        let from = lastMinute ?? minute
        var start = from
        while start < minute {
            let report = await source.report(TrafficQuery(range: DateInterval(start: start, end: start.addingTimeInterval(60)), scope: .external))
            if let sample = Self.usage(report, minuteEnd: start.addingTimeInterval(60)) { await writer(sample) }
            start.addTimeInterval(60)
        }
        lastMinute = minute
        if now.timeIntervalSince(lastSave) >= 300 { await save(now: now) }
    }

    func save(now: Date) async {
        lastSave = now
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
    static func usage(_ report: TrafficReport, minuteEnd: Date) -> UsageSample? {
        guard report.attributionAvailable, !report.apps.isEmpty else { return nil }
        let owners = report.apps.map { a in
            OwnerReading(owner: owner(a.app), values: [.networkIn: OwnerValue(Int64(clamping: a.amount.rxBytes)),
                                                      .networkOut: OwnerValue(Int64(clamping: a.amount.txBytes))])
        }
        return UsageSample(time: minuteEnd, durationNanoseconds: 60_000_000_000, owners: owners, worktrees: [], processes: [])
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
