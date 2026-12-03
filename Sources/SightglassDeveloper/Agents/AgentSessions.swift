import Foundation
import SightglassEngine

/// Whether a coding agent seems to be doing something or waiting for the user.
public enum AgentActivity: String, Sendable, Codable, Equatable {
    case working, waiting
}

/// One running coding-agent session and everything it started.
public struct AgentSession: Sendable, Codable, Equatable, Identifiable {
    /// Stable across samples: tool, root pid and start time.
    public var id: String
    /// "Claude Code", "Codex", "Cursor Agent" …
    public var tool: String
    /// The engine's key for the tool, such as `claude-code`.
    public var toolKey: String
    /// The session's root process.
    public var pid: Int32
    /// When the root process started.
    public var startedAt: Date
    /// Seconds since the root process started.
    public var elapsedSeconds: Double
    /// The root process's working directory.
    public var workingDirectory: String?
    /// Path of the worktree the session runs in.
    public var worktree: String?
    /// The root and every process it started that is still running.
    public var pids: [Int32]
    /// Share of one core over the window; 1.0 is one core fully busy.
    public var cpu: Reading<Double>
    /// Physical footprint of all its processes.
    public var memoryBytes: UInt64
    /// Watts over the window, from the per-process energy counters.
    public var energyWatts: Reading<Double>
    /// CPU time its current processes have used since they started.
    public var cpuTimeSeconds: Double
    /// Always an estimate.
    public var activity: Reading<AgentActivity>
    /// What `activity` rests on, in plain words.
    public var activityBasis: String
    /// When the tool itself recorded that the state in `activity` began (Claude Code writes it
    /// to its session file). Nil when the state is inferred from CPU, which has no such moment.
    public var activitySince: Date?

    /// How many processes the session has.
    public var processCount: Int { pids.count }

    /// A value with every field given.
    public init(id: String, tool: String, toolKey: String, pid: Int32, startedAt: Date, elapsedSeconds: Double, workingDirectory: String? = nil, worktree: String? = nil, pids: [Int32], cpu: Reading<Double>, memoryBytes: UInt64, energyWatts: Reading<Double>, cpuTimeSeconds: Double, activity: Reading<AgentActivity>, activityBasis: String, activitySince: Date? = nil) {
        self.id = id
        self.tool = tool
        self.toolKey = toolKey
        self.pid = pid
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
        self.workingDirectory = workingDirectory
        self.worktree = worktree
        self.pids = pids
        self.cpu = cpu
        self.memoryBytes = memoryBytes
        self.energyWatts = energyWatts
        self.cpuTimeSeconds = cpuTimeSeconds
        self.activity = activity
        self.activityBasis = activityBasis
        self.activitySince = activitySince
    }
}

/// Finds coding-agent sessions in the process table.
///
/// Which processes are agents comes from the engine's `OwnerClassifier`, the
/// same table that gives every process one owner, so the developer view and
/// the attribution never disagree. Each process charged to an agent is grouped
/// under the nearest session root above it.
public struct AgentSessionDetector: Sendable {
    /// CPU above this share of one core, over the window, counts as working.
    public var workingCPUThreshold: Double = 0.05
    /// Reader for Claude Code's session files; nil to rely on CPU alone.
    public let claudeSessions: ClaudeSessionFiles?

    /// A detector; `claudeSessions` adds Claude Code's own busy or waiting flag.
    public init(claudeSessions: ClaudeSessionFiles? = ClaudeSessionFiles()) {
        self.claudeSessions = claudeSessions
    }

    /// Sessions in `window`, using `classification` from the engine for the same sweep.
    public func sessions(in window: ProcessWindow, classification: Classification,
                         resolver: inout WorktreeResolver, now: Date = Date()) -> [AgentSession] {
        let owners = classification.owners
        var roots: [Int32: Owner] = [:]
        for (ownerID, pids) in classification.sessionRoots where ownerID.kind == .agentSession {
            for pid in pids { if let owner = owners[pid] { roots[pid] = owner } }
        }
        guard !roots.isEmpty else { return [] }

        // Each agent-owned process goes to the nearest root above it (itself included).
        var members: [Int32: [Int32]] = [:]
        for (pid, owner) in owners where owner.id.kind == .agentSession {
            var cursor: Int32? = pid
            var depth = 0
            while let current = cursor, depth < 128 {
                if let root = roots[current], root.id == owner.id { members[current, default: []].append(pid); break }
                guard let parent = window.byPid[current]?.parentPid, parent != current, parent > 0 else { break }
                cursor = parent
                depth += 1
            }
        }

        let nowMicros = window.current.takenAtMicroseconds
        var sessions: [AgentSession] = []
        for (rootPid, owner) in roots {
            guard let root = window.byPid[rootPid] else { continue }
            let pids = (members[rootPid] ?? [rootPid]).sorted()
            let startedAt = Date(timeIntervalSince1970: Double(root.startTimeMicroseconds) / 1e6)
            let elapsed = nowMicros > root.startTimeMicroseconds ? Double(nowMicros - root.startTimeMicroseconds) / 1e6 : 0
            let cpu = window.cpu(pids)
            let cpuTime = pids.reduce(0.0) { $0 + Double(window.byPid[$1]?.cpuTimeNanoseconds ?? 0) / 1e9 }
            let worktree = root.workingDirectory.flatMap { resolver.worktree(for: $0)?.path }
            let state = inferred(tool: owner.id.key, root: root, cpu: cpu, window: window, now: now)
            sessions.append(AgentSession(
                id: "\(owner.id.key):\(rootPid):\(root.startTimeMicroseconds)", tool: owner.name, toolKey: owner.id.key,
                pid: rootPid, startedAt: startedAt, elapsedSeconds: elapsed, workingDirectory: root.workingDirectory,
                worktree: worktree, pids: pids, cpu: cpu, memoryBytes: window.memory(pids),
                energyWatts: window.energy(pids), cpuTimeSeconds: cpuTime, activity: state.activity, activityBasis: state.basis,
                activitySince: state.since))
        }
        return sessions.sorted { ($0.startedAt, $0.pid) < ($1.startedAt, $1.pid) }
    }

    func activity(tool: String, root: ProcessCounters, cpu: Reading<Double>, window: ProcessWindow,
                  now: Date) -> (Reading<AgentActivity>, String) {
        let state = inferred(tool: tool, root: root, cpu: cpu, window: window, now: now)
        return (state.activity, state.basis)
    }

    /// The activity, what it rests on, and when the tool recorded that the state began: the
    /// moment Claude Code last changed its status, nil for a state inferred from CPU.
    func inferred(tool: String, root: ProcessCounters, cpu: Reading<Double>, window: ProcessWindow,
                  now: Date) -> (activity: Reading<AgentActivity>, basis: String, since: Date?) {
        if tool == "claude-code", let file = claudeSessions?.status(for: root.pid, startMicroseconds: root.startTimeMicroseconds) {
            let age = Int(max(0, now.timeIntervalSince(file.updatedAt)).rounded())
            // A file without the time, or with one after now, gives the status but no moment.
            let since: Date? = file.updatedAt.timeIntervalSince1970 > 0 && file.updatedAt <= now ? file.updatedAt : nil
            switch file.status {
            case "busy":
                return (.estimated(.working), "Claude Code's session file says \"busy\" (updated \(age) s ago)", since)
            case "waiting", "idle":
                return (.estimated(.waiting), "Claude Code's session file says \"\(file.status)\" (updated \(age) s ago)", since)
            default:
                break
            }
        }
        guard let share = cpu.value else {
            return (.unavailable(String(localized: "Needs two samples to see whether it is busy", bundle: .sightglass)), "CPU over a window, which needs two samples", nil)
        }
        let percent = String(format: "%.1f%%", share * 100)
        let threshold = String(format: "%.0f%%", workingCPUThreshold * 100)
        let seconds = String(format: "%.1f s", window.elapsedSeconds)
        if share >= workingCPUThreshold {
            return (.estimated(.working), "Its processes used \(percent) of a core over \(seconds) (working at \(threshold) or more)", nil)
        }
        return (.estimated(.waiting), "Its processes used \(percent) of a core over \(seconds) (below \(threshold))", nil)
    }
}

/// Reads the status Claude Code writes for each running session to
/// `~/.claude/sessions/<pid>.json`. Only `pid`, `procStart`, `status` and
/// `statusUpdatedAt` are read; nothing else in the file is kept.
public struct ClaudeSessionFiles: Sendable {
    /// What a session file says.
    public struct Status: Sendable, Equatable {
        /// "busy", "waiting" or "idle", as Claude Code writes it.
        public var status: String
        /// When Claude Code last changed the status.
        public var updatedAt: Date
    }

    /// The folder holding `<pid>.json` files.
    public let directory: String

    /// Reads files from `directory`.
    public init(directory: String = NSHomeDirectory() + "/.claude/sessions") { self.directory = directory }

    /// The status for `pid`, if a file exists for it and was written by the same process
    /// (its recorded start matches within two seconds, so a reused pid is not mistaken).
    public func status(for pid: Int32, startMicroseconds: UInt64) -> Status? {
        let path = "\(directory)/\(pid).json"
        guard let data = FileManager.default.contents(atPath: path), data.count < 1 << 20 else { return nil }
        struct File: Decodable {
            var pid: Int32?
            var procStart: String?
            var status: String?
            var statusUpdatedAt: Double?
            var updatedAt: Double?
        }
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.pid == pid,
              let status = file.status else { return nil }
        if let text = file.procStart {
            // Written in UTC by current versions; local time is accepted too.
            let processStart = Double(startMicroseconds) / 1e6
            let matches = [TimeZone(identifier: "UTC"), TimeZone.current].contains { zone in
                guard let zone, let started = Self.parseProcStart(text, timeZone: zone) else { return false }
                return abs(started.timeIntervalSince1970 - processStart) < 2
            }
            guard matches else { return nil }
        }
        let millis = file.statusUpdatedAt ?? file.updatedAt ?? 0
        return Status(status: status, updatedAt: Date(timeIntervalSince1970: millis / 1000))
    }

    /// `ctime` format: "Sat Nov 28 17:53:43 2026" (a single-digit day is space-padded).
    static func parseProcStart(_ text: String, timeZone: TimeZone) -> Date? {
        let collapsed = text.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return f.date(from: collapsed)
    }
}
