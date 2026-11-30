import Foundation
import SightglassEngine
import SightglassHistory

/// How much a finding matters.
public enum Severity: Int, Sendable, Codable, CaseIterable, Comparable {
    /// Worth knowing; no action needed.
    case info = 0
    /// Something is costing the Mac noticeably.
    case warning = 1
    /// The Mac is or soon will be impaired.
    case critical = 2

    /// Orders by importance.
    public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The fixed rules that produce findings (PRD 7.4).
public enum FindingRule: String, Sendable, Codable, CaseIterable, Comparable {
    /// One owner held a high CPU share for a sustained stretch.
    case sustainedCPU = "sustained-cpu"
    /// Memory pressure rose, with the launch or growth that came just before it.
    case memoryPressure = "memory-pressure"
    /// Swap in use grew by a large amount.
    case swapGrowth = "swap-growth"
    /// One owner's memory grew steadily: a possible leak (an inference).
    case leakSuspect = "leak-suspect"
    /// Thermal pressure reached throttling, with the top energy users of that stretch.
    case thermalThrottling = "thermal-throttling"
    /// The battery drained, with owners ranked by energy.
    case batteryDrain = "battery-drain"
    /// Free disk space is falling, with the projected date it runs out (a forecast).
    case diskFilling = "disk-filling"
    /// One owner moved most of the network traffic.
    case networkDominance = "network-dominance"
    /// A container runtime, model server or worktree holds memory or disk while doing nothing.
    case idleCost = "idle-cost"
    /// The network connection dropped.
    case connectivityDrops = "connectivity-drops"
    /// The internet was slow or lossy for a sustained stretch (recorded probe rounds).
    case poorInternet = "poor-internet"

    /// A short title for the rule chip.
    public var title: String {
        switch self {
        case .sustainedCPU: "Sustained CPU"
        case .memoryPressure: "Memory pressure"
        case .swapGrowth: "Swap growth"
        case .leakSuspect: "Possible leak"
        case .thermalThrottling: "Thermal throttling"
        case .batteryDrain: "Battery drain"
        case .diskFilling: "Disk filling"
        case .networkDominance: "Network traffic"
        case .idleCost: "Idle cost"
        case .connectivityDrops: "Connection drops"
        case .poorInternet: "Poor internet quality"
        }
    }

    /// Orders rules by their stored name, for a stable output order.
    public static func < (lhs: FindingRule, rhs: FindingRule) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What a finding is about.
public enum InsightEntity: Sendable, Hashable, Codable {
    /// An owner: an app, an agent session, a container runtime, a model server.
    case owner(Owner)
    /// A git worktree, by path (nil: processes not in any worktree), with its title.
    case worktree(path: String?, title: String)
    /// A system series, such as swap or memory pressure.
    case series(SeriesKey)
    /// A disk volume, by mount point.
    case volume(String)
    /// The Mac as a whole (thermal state, battery, connection).
    case machine

    /// The identity used to tell findings apart. Owner names may change; their ids do not.
    public var key: String {
        switch self {
        case .owner(let owner): "owner:\(owner.id.kind.rawValue):\(owner.id.key)"
        case .worktree(let path, _): "worktree:\(path ?? "")"
        case .series(let key): "series:\(key.rawValue)"
        case .volume(let mount): "volume:\(mount)"
        case .machine: "machine"
        }
    }

    /// The name shown to a person.
    public var name: String {
        switch self {
        case .owner(let owner): owner.name
        case .worktree(_, let title): title
        case .series(let key): key.rawValue
        case .volume(let mount): mount
        case .machine: "This Mac"
        }
    }
}

/// Where a finding is in its life.
public enum FindingStatus: Sendable, Hashable, Codable {
    /// The condition holds; `since` is when the finding was first produced.
    case open(since: Date)
    /// The condition ended at `at`.
    case resolved(at: Date)
    /// The person dismissed it at `at`; it stays dismissed until its condition ends.
    case dismissed(at: Date)

    /// True for an open finding.
    public var isOpen: Bool { if case .open = self { true } else { false } }
}

/// One result of a fixed rule: who, what numbers, over which stretch of history.
///
/// A finding is reproducible: the same history and the same evaluation time give the same
/// finding, with the same identity, numbers and text.
public struct Finding: Sendable, Hashable, Codable, Identifiable {
    /// Stable identity: rule, entity and the start of the episode it was first seen in.
    /// `FindingLedger` keeps the first identity while the same episode continues.
    public var id: String
    /// The rule that produced it.
    public var rule: FindingRule
    /// How much it matters.
    public var severity: Severity
    /// What it is about.
    public var entity: InsightEntity
    /// One plain sentence with the numbers (DESIGN 12).
    public var summary: String
    /// The numbers behind the sentence.
    public var facts: [Fact]
    /// The stretch during which the condition held.
    public var episode: TimeRange
    /// Where to look in history.
    public var evidence: Evidence
    /// True while the condition still holds at the evaluation time.
    public var ongoing: Bool
    /// True when the finding is an inference or a forecast rather than a measurement.
    public var isEstimate: Bool
    /// Open, resolved or dismissed.
    public var status: FindingStatus

    /// Creates a finding. Its identity is derived from the rule, the entity and the episode
    /// start, and its status from `ongoing`.
    public init(rule: FindingRule, severity: Severity, entity: InsightEntity, summary: String, facts: [Fact],
                episode: TimeRange, evidence: Evidence, ongoing: Bool, isEstimate: Bool = false) {
        self.id = Finding.identity(rule: rule, entity: entity, start: episode.start)
        self.rule = rule; self.severity = severity; self.entity = entity; self.summary = summary
        self.facts = facts; self.episode = episode; self.evidence = evidence; self.ongoing = ongoing
        self.isEstimate = isEstimate
        self.status = ongoing ? .open(since: episode.start) : .resolved(at: episode.end)
    }

    /// "sustained-cpu|owner:app:com.spotify.client|1800000000".
    public static func identity(rule: FindingRule, entity: InsightEntity, start: Date) -> String {
        "\(rule.rawValue)|\(entity.key)|\(Int64(start.timeIntervalSince1970.rounded(.down)))"
    }

    /// The rule and the entity: two findings with the same pair can be the same episode.
    public var subjectKey: String { "\(rule.rawValue)|\(entity.key)" }
}

extension Array where Element == Finding {
    /// Most severe first, then by rule, entity and start: the order every output uses.
    func ordered() -> [Finding] {
        sorted {
            if $0.severity != $1.severity { return $0.severity > $1.severity }
            if $0.rule != $1.rule { return $0.rule < $1.rule }
            if $0.entity.key != $1.entity.key { return $0.entity.key < $1.entity.key }
            return $0.episode.start < $1.episode.start
        }
    }
}
