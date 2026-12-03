import Foundation
import SightglassDeveloper

/// How long an agent session has been in its state, as far as that is known.
struct AgentStateTime: Equatable {
    /// Seconds in the state.
    var seconds: TimeInterval
    /// False when the session was already in this state when it was first seen: it has then
    /// been so for at least `seconds`.
    var exact: Bool
}

/// When each agent session entered its current state. Claude Code records that moment itself
/// (`AgentSession.activitySince`); for a state inferred from CPU the only source is watching:
/// this remembers the snapshot in which each session was first seen in its state. Kept in
/// memory by the view model, from the snapshots it is given anyway; nothing is read or stored.
struct AgentStateClock: Equatable {
    struct Entry: Equatable {
        var activity: AgentActivity
        /// The snapshot in which the session was first seen in this state.
        var since: Date
        /// True when the change into this state was seen (or the session began while watched);
        /// false when it was already so at first sight, which makes `since` a latest possible start.
        var observed: Bool
    }

    private(set) var entries: [String: Entry] = [:]
    /// The time of the last snapshot recorded.
    private(set) var recordedAt: Date?

    /// Snapshots further apart than this are not one unbroken watch (the store reads every 2 s):
    /// the view was closed or the Mac slept, and a state may have changed unseen in between.
    static let longestGap: TimeInterval = 30

    /// Takes the sessions of the snapshot taken at `now`.
    mutating func record(_ agents: [AgentSession], at now: Date) {
        let last = recordedAt
        let unbroken = last.map { now >= $0 && now.timeIntervalSince($0) <= Self.longestGap } ?? false
        var next: [String: Entry] = [:]
        for agent in agents {
            guard let activity = agent.activity.value else { continue }
            if unbroken, let entry = entries[agent.id] {
                next[agent.id] = entry.activity == activity ? entry : Entry(activity: activity, since: now, observed: true)
            } else {
                // First sight. A session that began after the last snapshot entered its state in between.
                let beganWatched = unbroken && (last.map { agent.startedAt > $0 } ?? false)
                next[agent.id] = Entry(activity: activity, since: now, observed: beganWatched)
            }
        }
        entries = next
        recordedAt = now
    }

    /// How long `agent` has been in its state as of `now`: from the tool's own record when it
    /// has one, else from what was watched. Nil while the state itself is unknown, or was never recorded here.
    func time(of agent: AgentSession, now: Date) -> AgentStateTime? {
        guard let activity = agent.activity.value else { return nil }
        if let since = agent.activitySince {
            return AgentStateTime(seconds: max(0, now.timeIntervalSince(since)), exact: true)
        }
        guard let entry = entries[agent.id], entry.activity == activity else { return nil }
        return AgentStateTime(seconds: max(0, now.timeIntervalSince(entry.since)), exact: entry.observed)
    }
}
