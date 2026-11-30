import Foundation
import Observation
import SightglassAI
import SightglassEngine
import SightglassInsights
import SwiftUI

/// Findings' sentences reworded by a model server on this Mac, when the user turns it on
/// (Settings › Privacy, and the connections list; off by default).
///
/// Each finding is worded once per rule-based sentence: the cache is keyed by the finding and its
/// exact sentence, and findings are evaluated every five minutes, so nothing is asked again while
/// the sentence stays the same. Requests go one at a time. A sentence that fails the check, a
/// timeout or no server leaves the rule-based sentence, which is also what alerts and
/// notifications always use.
@MainActor @Observable
final class FindingPhrasing {
    static let shared = FindingPhrasing()

    /// The switch, shared with the connections list.
    nonisolated static let enabledKey = "insights.phrasing.enabled"
    /// The model to use when the server lists it; otherwise its smallest model.
    nonisolated static let modelKey = "insights.phrasing.model"
    /// Most findings kept in the cache.
    static let capacity = 200

    struct Entry: Equatable {
        var source: String
        var result: PhrasedSentence
        var at: Date
    }

    private(set) var entries: [String: Entry] = [:]
    /// The server and model in use, once found.
    private(set) var current: (endpoint: ModelServerEndpoint, model: String)?
    /// Why nothing is worded, when the switch is on but no server answers.
    private(set) var unavailableReason: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let find: @Sendable (String?) async -> (endpoint: ModelServerEndpoint, model: String)?
    @ObservationIgnored private let makePhraser: @Sendable (ModelServerEndpoint, String) -> FindingPhraser
    @ObservationIgnored private var pending: [(id: String, sentence: String, names: [String])] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var lastSearch: Date?
    @ObservationIgnored private let now: () -> Date

    init(defaults: UserDefaults = .standard,
         find: @escaping @Sendable (String?) async -> (endpoint: ModelServerEndpoint, model: String)? = { await PhrasingModelFinder.find(preferred: $0) },
         makePhraser: @escaping @Sendable (ModelServerEndpoint, String) -> FindingPhraser = { FindingPhraser(endpoint: $0, model: $1) },
         now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults; self.find = find; self.makePhraser = makePhraser; self.now = now
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledKey) }

    /// The generated sentence for `finding`, only while it was made from the finding's current sentence.
    func generated(for finding: Finding) -> (text: String, model: String)? {
        guard isEnabled, let entry = entries[finding.id], entry.source == finding.summary,
              case .generated(let text, let model) = entry.result else { return nil }
        return (text, model)
    }

    /// Why the rule-based sentence is shown for `finding`, when wording was tried.
    func reason(for finding: Finding) -> String? {
        guard isEnabled, let entry = entries[finding.id], entry.source == finding.summary,
              case .ruleBased(let reason) = entry.result else { return nil }
        return reason
    }

    /// Names a generated sentence must keep: the finding's subject.
    static func names(_ finding: Finding) -> [String] { [finding.entity.name] }

    /// Queues every finding whose current sentence has not been worded yet. Does nothing while off.
    func update(_ findings: [Finding]) {
        guard isEnabled else { return }
        let queued = Set(pending.map(\.id))
        for f in findings where entries[f.id]?.source != f.summary && !queued.contains(f.id) {
            pending.append((f.id, f.summary, Self.names(f)))
        }
        guard worker == nil, !pending.isEmpty else { return }
        worker = Task { [weak self] in
            await self?.drain()
            self?.worker = nil
        }
    }

    /// Waits until every queued sentence has been worded or dropped.
    func settle() async { await worker?.value }

    /// Words queued sentences one at a time; only the worker started by `update` runs it.
    private func drain() async {
        while !pending.isEmpty {
            guard isEnabled else { pending.removeAll(); return }
            guard let target = await target() else {
                pending.removeAll()
                return
            }
            guard !pending.isEmpty else { return }
            let job = pending.removeFirst()
            let phraser = makePhraser(target.endpoint, target.model)
            let result = await phraser.phrase(job.sentence, names: job.names)
            if case .ruleBased(let reason) = result, Self.isTransport(reason) {
                // The server went away or did not answer in time: find it again later, and keep
                // nothing, so the sentence is asked again then.
                current = nil
                unavailableReason = reason
                pending.removeAll()
                return
            }
            store(job.id, Entry(source: job.sentence, result: result, at: now()))
        }
    }

    private func target() async -> (endpoint: ModelServerEndpoint, model: String)? {
        if let current { return current }
        // Look for a server at most once a minute while none answers.
        if let lastSearch, now().timeIntervalSince(lastSearch) < 60 { return nil }
        lastSearch = now()
        current = await find(defaults.string(forKey: Self.modelKey))
        unavailableReason = current == nil ? String(localized: "No model server on this Mac lists a model") : nil
        return current
    }

    /// A failure to reach the server, as opposed to an answer that failed the check.
    nonisolated static func isTransport(_ reason: String) -> Bool {
        reason.hasPrefix("Nothing is listening") || reason.hasPrefix("No answer within") || reason.hasPrefix("The model server answered HTTP")
    }

    private func store(_ id: String, _ entry: Entry) {
        entries[id] = entry
        if entries.count > Self.capacity, let oldest = entries.min(by: { $0.value.at < $1.value.at })?.key { entries[oldest] = nil }
    }

    /// Forgets the server and the cache (the switch was turned off, or the model changed).
    func reset() {
        pending.removeAll(); worker?.cancel(); worker = nil
        entries = [:]; current = nil; lastSearch = nil; unavailableReason = nil
    }
}

/// A finding card with its sentence worded by a local model, and the same card without, from
/// fixture text recorded from qwen3:0.6b; and the Settings group that turns wording on.
final class FindingPhrasingGallery: GalleryEntries {
    @MainActor static func demoFinding() -> Finding {
        let end = Date(timeIntervalSince1970: 1_796_000_000)
        let range = TimeRange(start: end.addingTimeInterval(-7_080), end: end)
        let owner = Owner(id: OwnerID(kind: .app, key: "/Applications/Safari.app"), name: "Safari", bundlePath: "/Applications/Safari.app")
        return Finding(rule: .leakSuspect, severity: .warning, entity: .owner(owner),
                       summary: "Safari grew steadily from 1.5 GB to 2.3 GB over 1 h 58 m (≈ 390 MB/h), which suggests a leak.",
                       facts: [Fact("from", 1.5 * 1_073_741_824, .bytes), Fact("to", 2.3 * 1_073_741_824, .bytes),
                               Fact("trend", 390 * 1_048_576, .bytesPerHour, estimated: true)],
                       episode: range, evidence: Evidence(range: range), ongoing: true, isEstimate: true)
    }

    override class var entries: [GalleryEntry] {
        [GalleryEntry("finding-worded", size: CGSize(width: 760, height: 220), frame: .window) { _ in
            FindingCard(finding: demoFinding(), graph: nil,
                        worded: ("Safari grew steadily from 1.5 GB to 2.3 GB over 1 hour and 58 minutes (≈ 390 MB/h), which suggests a leak.", "qwen3:0.6b"),
                        onDismiss: {}, onOpen: {})
                .padding(16).environment(\.isInWindow, true)
         },
         GalleryEntry("finding-rule-sentence", size: CGSize(width: 760, height: 200), frame: .window) { _ in
            FindingCard(finding: demoFinding(), graph: nil, onDismiss: {}, onOpen: {}).padding(16).environment(\.isInWindow, true)
         },
         GalleryEntry("settings-finding-phrasing", size: CGSize(width: 520, height: 200), frame: .window) { _ in
            FindingPhrasingSettings(connections: OutboundConnections(defaults: UserDefaults(suiteName: "sightglass.render.phrasing") ?? .standard))
                .padding(16)
         }]
    }
}
