import Foundation

/// Keeps findings across evaluations so one episode is one finding: it opens once, keeps its
/// identity while the condition continues, resolves when the condition ends, and stays
/// dismissed when the person dismisses it. A later episode of the same rule and entity is a
/// new finding. The app persists the ledger (it is `Codable`); the CLI uses a fresh one.
public struct FindingLedger: Sendable, Equatable, Codable {
    /// Every finding kept, by identity.
    public private(set) var records: [String: Finding] = [:]
    /// Two episodes of the same rule and entity this close (seconds) are one episode.
    public var mergeSlack: TimeInterval
    /// Resolved and dismissed findings older than this (seconds since their episode ended) are dropped.
    public var retention: TimeInterval

    /// Creates an empty ledger.
    public init(mergeSlack: TimeInterval = 180, retention: TimeInterval = 7 * 86_400) {
        self.mergeSlack = mergeSlack; self.retention = retention
    }

    /// Folds one evaluation's findings in and returns every kept finding, most severe first.
    ///
    /// - A finding that continues an episode already kept (same rule and entity, episodes
    ///   touching within `mergeSlack`) updates it and keeps its identity and status; an open
    ///   one resolves when the new finding says the condition ended.
    /// - An open finding the evaluation no longer produces resolves at its episode's end.
    /// - Anything else opens as a new finding.
    @discardableResult
    public mutating func apply(_ findings: [Finding], at now: Date) -> [Finding] {
        var seen: Set<String> = []
        let incoming = findings.sorted {
            ($0.episode.start, $0.subjectKey, $0.id) < ($1.episode.start, $1.subjectKey, $1.id)
        }
        for finding in incoming {
            let match = records.values
                .filter { $0.subjectKey == finding.subjectKey && $0.episode.touches(finding.episode, slack: mergeSlack) }
                .sorted { $0.episode.start < $1.episode.start || ($0.episode.start == $1.episode.start && $0.id < $1.id) }
                .first
            guard var kept = match else {
                records[finding.id] = finding
                seen.insert(finding.id)
                continue
            }
            let status = kept.status
            let start = min(kept.episode.start, finding.episode.start)
            kept.severity = finding.severity
            kept.entity = finding.entity
            kept.summary = finding.summary
            kept.facts = finding.facts
            kept.evidence = finding.evidence
            kept.isEstimate = finding.isEstimate
            kept.ongoing = finding.ongoing
            kept.episode = TimeRange(start: start, end: max(kept.episode.end, finding.episode.end))
            switch status {
            case .dismissed:
                kept.status = status
            case .open(let since):
                kept.status = finding.ongoing ? .open(since: since) : .resolved(at: kept.episode.end)
            case .resolved:
                kept.status = finding.ongoing ? .open(since: kept.episode.start) : .resolved(at: kept.episode.end)
            }
            records[kept.id] = kept
            seen.insert(kept.id)
        }
        for (id, var finding) in records where !seen.contains(id) {
            if case .open = finding.status {
                finding.status = .resolved(at: finding.episode.end)
                finding.ongoing = false
                records[id] = finding
            }
        }
        records = records.filter { _, finding in
            finding.status.isOpen || finding.episode.end >= now.addingTimeInterval(-retention)
        }
        return current
    }

    /// Marks a finding dismissed; it stays dismissed while its episode continues.
    public mutating func dismiss(_ id: String, at time: Date) {
        guard var finding = records[id] else { return }
        finding.status = .dismissed(at: time)
        records[id] = finding
    }

    /// Every kept finding, most severe first.
    public var current: [Finding] { Array(records.values).ordered() }

    /// Findings that are open now.
    public var open: [Finding] { current.filter(\.status.isOpen) }
}
