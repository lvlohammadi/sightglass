import Foundation
import SightglassDeveloper
import SightglassEngine

/// Containers of one Compose project (or none), for the area's grouped table.
struct ContainerGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var containers: [ContainerInfo]
}

/// A finished unit's receipt (DESIGN 15.5) with the previous similar run beside it.
/// Core-time, peak memory, energy and bytes are totalled by the history store over the
/// unit's process identities; until that store is wired in they are unavailable, with that reason.
struct Receipt: Identifiable, Equatable {
    var id: String
    var kind: WorkUnitKind
    var label: String
    var place: String
    var endedAt: Date?
    var duration: Shown
    var processes: Int
    var coreTime: Shown
    var peakMemory: Shown
    var energy: Shown
    var bytes: Shown
    var previousDuration: Shown?
    var similarity: WorkUnitHistory.Similarity?
    var failed: Bool

    static let needsHistory = String(localized: "Totalled by the history store from this unit's processes")

    init(_ unit: WorkUnit, history: [WorkUnit]) {
        id = unit.id; kind = unit.kind; label = unit.label; endedAt = unit.endedAt
        place = DeveloperRows.folderName(unit.worktree ?? unit.workingDirectory)
        let seconds = unit.duration()
        duration = unit.endExact || unit.endedAt == nil ? Shown(text: Format.duration(seconds: seconds)) : Shown(text: Format.duration(seconds: seconds), state: .estimated)
        processes = unit.processes.count
        coreTime = .dash(Self.needsHistory); peakMemory = .dash(Self.needsHistory)
        energy = .dash(Self.needsHistory); bytes = .dash(Self.needsHistory)
        if let match = WorkUnitHistory.previous(similarTo: unit, in: history) {
            let d = Format.duration(seconds: match.unit.duration())
            previousDuration = match.similarity == .sameCommand ? Shown(text: d) : Shown(text: d, state: .estimated)
            similarity = match.similarity
        }
        failed = (unit.exitStatus ?? 0) != 0
    }
}

/// The area's derived data. Pure, so tests check it without drawing.
struct DeveloperAreaRows {
    var worktrees: [Worktree] = []
    /// The branch each repository's main worktree has checked out, from every worktree (not only
    /// the ones the search leaves): such a branch is never offered for deletion.
    var mainBranches: [String: String] = [:]
    var agents: [AgentSession] = []
    /// Each listed agent's state in words with the time in it, by session id; a session whose state is unknown has none.
    var agentStates: [String: DeveloperRows.AgentState] = [:]
    var groups: [ContainerGroup] = []
    var runtimes: [RuntimeState] = []
    var ports: [ListeningPort] = []
    var running: [WorkUnit] = []
    var receipts: [Receipt] = []

    init(update: DeveloperUpdate?, finished: [WorkUnit], query: String, settings: DeveloperSettings = DeveloperSettings(),
         clock: AgentStateClock = AgentStateClock()) {
        guard let update else { return }
        let s = update.snapshot
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        func ok(_ fields: String?...) -> Bool { q.isEmpty || fields.contains { $0?.lowercased().contains(q) ?? false } }
        let busy = Set(s.agents.compactMap(\.worktree))
        worktrees = settings.worktreeOrder.sorted(s.worktrees, busy: busy).filter { ok($0.repository, $0.branch, $0.path) }
        mainBranches = WorktreeRemoval.mainBranches(s.worktrees)
        agents = s.agents.filter { ok($0.tool, $0.worktree) }
        for agent in agents {
            agentStates[agent.id] = DeveloperRows.agentState(agent, clock: clock, now: s.takenAt, waitingAfter: settings.agentWaitingThreshold)
        }
        runtimes = s.runtimes
        var byProject: [String: [ContainerInfo]] = [:]
        for c in s.runtimes.flatMap(\.containers) where ok(c.name, c.image, c.compose?.project) {
            byProject[c.compose?.project ?? "", default: []].append(c)
        }
        let keys = byProject.keys.sorted { a, b in
            if a.isEmpty != b.isEmpty { return b.isEmpty }
            return a < b
        }
        groups = keys.map { key in
            let members = (byProject[key] ?? []).sorted { a, b in
                let ra = a.state == "running", rb = b.state == "running"
                return ra != rb ? ra : a.name < b.name
            }
            return ContainerGroup(id: key, title: key.isEmpty ? String(localized: "No Compose project") : key, containers: members)
        }
        ports = update.ports.filter { ok(String($0.port), $0.processName) }
        running = s.workUnits.filter { $0.kind != .agentSession && ok($0.label, $0.worktree) }
        receipts = finished.filter { ok($0.label, $0.worktree) }.map { Receipt($0, history: finished) }
    }

    /// `selection` while a listed row still matches it, else nil: the detail of a worktree or
    /// container that is gone (or that the search leaves out) is closed for good, and does not
    /// open again by itself when the item comes back.
    func kept(_ selection: DeveloperSelection?) -> DeveloperSelection? {
        switch selection {
        case .worktree(let path):
            return worktrees.contains { $0.path == path } ? selection : nil
        case .container(let id):
            return groups.contains { group in group.containers.contains { $0.id == id } } ? selection : nil
        case nil:
            return nil
        }
    }
}
