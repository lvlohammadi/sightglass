import Foundation
import SightglassDeveloper
import SightglassEngine

/// What the developer panel shows, derived from one update and the search text. Pure, so
/// the view-model tests check it without drawing.
struct DeveloperRows {
    struct Agent: Identifiable, Equatable {
        var id: String
        var tool: String
        var place: String
        var waiting: Bool
        var stateKnown: Bool
        var cpu: Shown
        var memory: Shown
    }

    struct WorktreeRow: Identifiable, Equatable {
        /// `unknown`: git's status has not been read yet (or could not be), so neither clean nor changed is claimed.
        enum State: Equatable { case active, changed, clean, merged, missing, unknown }
        var id: String
        var title: String
        /// The checked-out branch; nil when HEAD is detached.
        var branch: String? = nil
        /// The repository's main worktree, where git runs for a worktree whose own folder is gone.
        var repositoryRoot: String = ""
        var state: State
        var status: String
        var cpu: Shown
        var memory: Shown
        /// A merged, idle, clean linked worktree: nothing would be lost by removing it.
        var removable: Bool
        /// Whether and how the row's Remove is offered.
        var removal: WorktreeRemoval = .blocked("")
        /// The branch "Remove worktree and branch…" would delete too; nil when that is not offered.
        var branchToRemove: String? = nil
        /// "3 changed", "clean", "merged": the state in words, without the arrows `status` has.
        var changes = "—"
        /// Ahead of and behind the upstream ("↑2 ↓1"), a dash while unread; nil when level with it.
        var sync: Shown? = nil
        /// How long ago the last commit was made ("5 d ago"); a dash when it was not read.
        var age: Shown = .dash("")
        /// Clean, idle, and its last commit older than the age set in Settings › Developer.
        var stale = false

        /// Nothing running in it and no changes, as measured: what "Hide clean worktrees" leaves out.
        var isCleanAndIdle: Bool { state == .clean || state == .merged }
    }

    struct ContainerRow: Identifiable, Equatable {
        var id: String
        var name: String
        var running: Bool
        var memory: Shown
        var limit: Shown
        var fraction: Double?
        var cpu: Shown
        var runtime: ContainerRuntimeEndpoint
    }

    struct PortChip: Identifiable, Equatable {
        var id: String
        var port: UInt16
        var process: String
        var pid: Int32
        /// Bound to an address other Macs can reach.
        var reachable: Bool
        /// The port as the engine read it, for the open and copy actions.
        var source: ListeningPort? = nil
    }

    var agents: [Agent] = []
    var worktrees: [WorktreeRow] = []
    var containers: [ContainerRow] = []
    var ports: [PortChip] = []
    var gitUnavailable: String?
    var runtimeErrors: [String] = []
    /// Clean, idle worktrees left out of `worktrees` because Settings › Developer hides them.
    var hiddenCleanWorktrees = 0

    init(update: DeveloperUpdate?, query: String, settings: DeveloperSettings = DeveloperSettings(), now: Date = Date()) {
        guard let update else { return }
        let s = update.snapshot
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        func matches(_ fields: String?...) -> Bool {
            q.isEmpty || fields.contains { $0?.lowercased().contains(q) ?? false }
        }

        agents = s.agents.filter { matches($0.tool, $0.worktree, $0.workingDirectory) }.map { a in
            Agent(id: a.id, tool: a.tool, place: Self.folderName(a.worktree ?? a.workingDirectory),
                  waiting: a.activity.value == .waiting, stateKnown: a.activity.isAvailable,
                  cpu: Shown.from(a.cpu, unit: "%") { Format.cpuPercent($0) },
                  memory: Shown.bytes(.measured(a.memoryBytes)))
        }

        let byPath = Dictionary(s.agents.compactMap { a in a.worktree.map { ($0, a) } }, uniquingKeysWith: { a, _ in a })
        // From every worktree, not only the ones the search leaves: a branch stays protected while its row is filtered out.
        let mainBranches = WorktreeRemoval.mainBranches(s.worktrees)
        let ordered = settings.worktreeOrder.sorted(s.worktrees, busy: Set(byPath.keys))
        worktrees = ordered.filter { matches($0.repository, $0.branch, $0.path) }.map { w in
            let busy = !w.activity.processes.isEmpty || byPath[w.path] != nil
            let changed = w.changedFiles.value ?? 0
            // Remove needs a measured "no changes": an unread or cached count is not enough.
            let knownClean = w.changedFiles == .measured(0)
            // An unread status is unknown, never "clean": an unavailable count is not zero.
            let state: WorktreeRow.State = w.isPrunable ? .missing : busy ? .active : !w.changedFiles.isAvailable ? .unknown
                : changed > 0 ? .changed : w.merged.value == true ? .merged : .clean
            let removal = WorktreeRemoval.of(w, busy: busy)
            return WorktreeRow(id: w.path, title: w.title, branch: w.branch, repositoryRoot: w.repositoryRoot,
                               state: state, status: Self.status(w),
                               cpu: .dash("Per-worktree CPU comes from the attribution"),
                               memory: w.size.isAvailable ? Shown.diskBytes(w.size) : .dash(w.size.reason ?? ""),
                               removable: !w.isMain && !busy && w.merged.value == true && knownClean && !w.isLocked,
                               removal: removal,
                               branchToRemove: WorktreeRemoval.branchRemoved(with: w, removal: removal, mainBranch: mainBranches[w.repositoryRoot]),
                               changes: Self.changesText(w), sync: Self.sync(w), age: Self.commitAge(w, now: now),
                               stale: Self.isStale(w, busy: busy, now: now, after: settings.staleWorktreeAge))
        }
        // A search looks through every worktree; without one, the clean idle ones can be left out and counted.
        if settings.hidesCleanWorktrees, q.isEmpty {
            let kept = worktrees.filter { !$0.isCleanAndIdle }
            hiddenCleanWorktrees = worktrees.count - kept.count
            worktrees = kept
        }

        for r in s.runtimes {
            if let error = r.error { runtimeErrors.append("\(r.name): \(error)") }
            for c in r.containers where matches(c.name, c.image, c.compose?.project) {
                let used = c.figures?.memoryUsedBytes ?? .unavailable(c.figuresUnavailableReason ?? "")
                let limit = c.figures?.memoryLimitBytes ?? .unavailable(c.figuresUnavailableReason ?? "")
                let fraction = used.value.flatMap { u in limit.value.map { Double(u) / Double(max($0, 1)) } }
                containers.append(ContainerRow(id: c.id, name: c.name, running: c.state == "running", memory: Shown.bytes(used),
                                               limit: Shown.bytes(limit), fraction: fraction,
                                               cpu: Shown.from(c.figures?.cpuPercent ?? .unavailable(c.figuresUnavailableReason ?? "Not running"),
                                                               unit: "%") { Format.fixed($0, decimals: 1) },
                                               runtime: r.endpoint))
            }
        }
        containers.sort { ($0.running ? 0 : 1, $0.name) < ($1.running ? 0 : 1, $1.name) }

        ports = update.ports.filter { matches(String($0.port), $0.processName) }.map { p in
            PortChip(id: p.id, port: p.port, process: p.processName, pid: p.pid, reachable: !p.isLocalOnly, source: p)
        }
        gitUnavailable = s.gitUnavailableReason
    }

    var isEmpty: Bool { agents.isEmpty && worktrees.isEmpty && hiddenCleanWorktrees == 0 && containers.isEmpty && ports.isEmpty }

    /// Every worktree found, listed or hidden, so the header's count and the list add up.
    var worktreeCount: Int { worktrees.count + hiddenCleanWorktrees }

    /// The rows a section shows under its limit, and how many it leaves for "N more" (a limit of 0 shows every row).
    static func limited<Row>(_ rows: [Row], to limit: Int) -> (shown: [Row], more: Int) {
        guard limit > 0, rows.count > limit else { return (rows, 0) }
        return (Array(rows.prefix(limit)), rows.count - limit)
    }

    /// "1 clean worktree hidden", "4 clean worktrees hidden".
    static func hiddenCleanText(_ count: Int) -> String {
        count == 1 ? String(localized: "1 clean worktree hidden") : String(localized: "\(count) clean worktrees hidden")
    }

    /// "3 changed · ↑2 ↓1", "clean", "merged".
    static func status(_ w: Worktree) -> String {
        if w.isPrunable { return "missing" }
        var parts: [String] = []
        if let n = w.changedFiles.value, n > 0 { parts.append("\(n) changed") }
        if let a = w.ahead.value, a > 0 { parts.append("↑\(a)") }
        if let b = w.behind.value, b > 0 { parts.append("↓\(b)") }
        if parts.isEmpty {
            // Nothing read yet is a dash, not "clean".
            guard w.changedFiles.isAvailable else { return "—" }
            parts.append(w.merged.value == true ? "merged" : w.isDefaultBranch ? "default" : "clean")
        }
        return parts.joined(separator: " · ")
    }

    /// The state in words: "3 changed", "clean", "merged", "default", "missing"; a dash while git's
    /// status is unread, which is not "clean".
    static func changesText(_ w: Worktree) -> String {
        if w.isPrunable { return String(localized: "missing") }
        guard let changed = w.changedFiles.value else { return "—" }
        if changed > 0 { return String(localized: "\(changed) changed") }
        if w.merged.value == true { return String(localized: "merged") }
        return w.isDefaultBranch ? String(localized: "default") : String(localized: "clean")
    }

    /// Commits ahead of and behind the upstream as "↑2 ↓1". A dash with the reason while either
    /// count is unread (or there is no upstream); nil when the branch is level with its upstream,
    /// which needs no mark.
    static func sync(_ w: Worktree) -> Shown? {
        if w.ahead.value == 0, w.behind.value == 0 { return nil }
        return Shown.from(w.ahead.combined(with: w.behind) { "↑\($0) ↓\($1)" }) { $0 }
    }

    /// An age in its largest whole unit: "45 s", "12 m", "5 h", "3 d". Whole units that have
    /// passed, so "29 d" is not yet 30 days old.
    static func age(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let total = Int(min(seconds, 1e15))
        if total >= 86_400 { return "\(total / 86_400) d" }
        if total >= 3_600 { return "\(total / 3_600) h" }
        if total >= 60 { return "\(total / 60) m" }
        return "\(total) s"
    }

    /// The last commit's age as "5 d ago"; a dash with the reason when the commit time was not read.
    static func commitAge(_ w: Worktree, now: Date) -> Shown {
        Shown.from(w.lastCommit) { commit in
            let passed = Self.age(max(0, now.timeIntervalSince(commit)))
            return String(localized: "\(passed) ago")
        }
    }

    /// A linked worktree with nothing running, no changes as measured or cached, and a last
    /// commit older than `age`. An unread status or commit time never makes a worktree stale.
    static func isStale(_ w: Worktree, busy: Bool, now: Date, after age: TimeInterval) -> Bool {
        guard !w.isMain, !w.isPrunable, !busy, w.changedFiles.value == 0, let last = w.lastCommit.value else { return false }
        return now.timeIntervalSince(last) > age
    }

    /// The last folder of a path: agents are told apart by their worktree's name.
    static func folderName(_ path: String?) -> String {
        guard let path else { return "—" }
        return (path as NSString).lastPathComponent
    }

    /// The folder written as `~` in paths. Renders set it to the fixtures' home, so their
    /// paths read as this Mac's would; set once at launch, before any view reads it.
    nonisolated(unsafe) static var displayHome = NSHomeDirectory()

    static func shortPath(_ path: String?) -> String {
        guard let path else { return "—" }
        let home = displayHome
        return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

extension Shown {
    /// Space on disk in decimal units, as Finder shows it (memory uses `bytes`, in binary units).
    static func diskBytes(_ reading: Reading<UInt64>) -> Shown {
        switch reading {
        case .measured(let v): let q = Format.diskBytes(v).panel; return Shown(text: q.value, unit: q.unit, state: .measured)
        case .estimated(let v): let q = Format.diskBytes(v).panel; return Shown(text: q.value, unit: q.unit, state: .estimated)
        case .unavailable(let reason): return .dash(reason)
        }
    }
}
