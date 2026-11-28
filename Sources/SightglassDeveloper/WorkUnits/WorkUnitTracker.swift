import Foundation
import SightglassEngine
import Synchronization

/// Finds units of work as they start and end, by combining kernel process events with the
/// periodic process sweep.
///
/// Launchers are watched for forks: interactive shells, coding-agent processes, build services
/// and the roots of open units. Everything a watched process starts is watched in turn, so a
/// build started from a terminal or by an agent is seen within microseconds of its start, and
/// its short-lived compiler and linker children are kept. The sweep (every poll) catches what
/// events missed: units started by an unwatched parent, and exits that were never reported.
///
/// Finished units are handed over with `drainFinished()`. Nothing is totalled here.
public final class WorkUnitTracker: Sendable {
    /// Process names watched for forks even when they are not part of a unit.
    public static let launcherNames: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "nu", "tcsh", "ksh", "xonsh", "tmux", "screen", "Xcode"]

    private let engine: Mutex<WorkUnitEngine>
    private let events: (any ProcessEventSource)?
    private let isAlive: @Sendable (Int32, UInt64) -> Bool

    /// A tracker. `events` nil means sweeps only; `worktreeFor` maps a folder to its worktree.
    public init(patterns: [WorkUnitPattern] = WorkUnitPatterns.all,
                events: (any ProcessEventSource)? = KernelProcessEventWatcher(),
                worktreeFor: @escaping @Sendable (String) -> String? = WorkUnitTracker.defaultWorktree,
                isAlive: @escaping @Sendable (Int32, UInt64) -> Bool = { ProcessIdentityReader.isAlive($0, startTimeMicroseconds: $1) }) {
        self.engine = Mutex(WorkUnitEngine(patterns: patterns, worktreeFor: worktreeFor))
        self.events = events
        self.isAlive = isAlive
        events?.setHandler { [weak self] event in self?.handle(event) }
    }

    deinit { events?.stop() }

    /// The top folder of the worktree that contains `directory`, read from `.git` files.
    public static let defaultWorktree: @Sendable (String) -> String? = { directory in
        var resolver = WorktreeResolver()
        return resolver.worktree(for: directory)?.path
    }

    /// Units still running.
    public var active: [WorkUnit] { engine.withLock { $0.activeUnits } }

    /// Units that ended since the last call.
    public func drainFinished() -> [WorkUnit] { engine.withLock { $0.drainFinished() } }

    /// Stops the event thread. Sweeps still work afterwards.
    public func stop() { events?.stop() }

    /// Feeds one sweep. `classification` is the engine's for the same sweep (for agent sessions).
    public func ingest(_ sweep: ProcessSweep, classification: Classification, at now: Date = Date()) {
        var agents: [Int32: (name: String, key: String)] = [:]
        for (owner, roots) in classification.sessionRoots where owner.kind == .agentSession {
            for pid in roots { agents[pid] = (classification.owners[pid]?.name ?? owner.key, owner.key) }
        }
        let identities = sweep.processes.map { ProcessIdentity($0, seenAt: now) }
        let toWatch: [Int32] = engine.withLock { e in
            e.sweep(identities, at: now, agents: agents, isAlive: isAlive)
            return identities.compactMap { p in
                let owner = classification.owners[p.pid]
                let watch = Self.launcherNames.contains(p.name) || owner?.id.kind == .agentSession
                    || e.isMember(p.pid) || e.isService(p.pid)
                return watch ? p.pid : nil
            }
        }
        if let events { for pid in toWatch { events.watch(pid) } }
    }

    /// Closes quiet build-service bursts; call now and then between sweeps if needed.
    public func tick(at now: Date = Date()) { engine.withLock { $0.tick(at: now) } }

    private func handle(_ event: ProcessEvent) {
        switch event {
        case .spawned(let p), .exec(let p):
            let watch = engine.withLock { e -> Bool in
                e.observe(p, at: p.lastSeenAt, via: .processEvent)
                return e.isMember(p.pid) || e.isService(p.pid)
            }
            if watch { events?.watch(p.pid) }
        case .exited(let pid, let at, let status):
            engine.withLock { $0.exited(pid: pid, at: at, status: status, exact: true) }
        }
    }
}

/// Finds "the previous similar run" of a unit among earlier ones.
public enum WorkUnitHistory {
    /// How close the earlier run is.
    public enum Similarity: String, Sendable, Codable {
        /// Same kind, same worktree, same command shape.
        case sameCommand
        /// Same kind, worktree and tool with the same first word; flags differ. An estimate.
        case sameTool
    }

    /// An earlier run and how close it is.
    public struct Match: Sendable, Equatable {
        /// The earlier run.
        public var unit: WorkUnit
        /// How it was matched.
        public var similarity: Similarity
    }

    /// The most recent unit in `history` that finished before `unit` started and has the same
    /// kind, worktree and command shape; failing that, the same kind, worktree, tool and first word.
    public static func previous(similarTo unit: WorkUnit, in history: [WorkUnit]) -> Match? {
        let earlier = history.filter { other in
            other.id != unit.id && other.kind == unit.kind && other.worktree == unit.worktree
                && (other.endedAt.map { $0 <= unit.startedAt } ?? false)
        }.sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }
        if let exact = earlier.first(where: { $0.commandShape == unit.commandShape }) {
            return Match(unit: exact, similarity: .sameCommand)
        }
        let head = toolAndFirstWord(unit)
        if let loose = earlier.first(where: { toolAndFirstWord($0) == head }) {
            return Match(unit: loose, similarity: .sameTool)
        }
        return nil
    }

    static func toolAndFirstWord(_ unit: WorkUnit) -> String {
        let c = ParsedCommand(arguments: unit.command, executablePath: nil, name: unit.label)
        return [c.tool, c.first ?? ""].joined(separator: " ")
    }
}
