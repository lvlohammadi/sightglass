import Foundation
import SightglassEngine

/// The state machine behind work units. It is fed processes (from exec and fork events, and
/// from sweeps) and exits, and keeps every unit with the full set of processes that belonged
/// to it. A value type with no system calls, so recorded process lists can drive it in tests.
///
/// Rules:
/// - A process belongs to every open unit whose root (or, for an agent session, any member)
///   is among its ancestors. Children that exit quickly are kept once they were seen.
/// - A process that matches the pattern table opens a unit, unless it already runs inside
///   a unit that is not an agent session: `swift build` does not open a second unit for its
///   own `swift-build` child, and `make`'s lookup of `xcodebuild -find` is part of the make.
///   Work inside an agent session does open its own unit, with `parentUnitID` set.
/// - A unit ends when its root exits. The end is exact when the kernel reported the exit,
///   and an upper bound when the root was only found missing.
/// - A build-service burst ends once every process it ran has exited and the service has
///   started nothing for the row's idle time; its end is the last exit.
public struct WorkUnitEngine: Sendable {
    struct Service: Sendable {
        var root: ProcessIdentity
        var pattern: Int
        var open: String?
        var bursts = 0
    }

    /// The table units are matched against.
    public let patterns: [WorkUnitPattern]
    let worktreeFor: @Sendable (String) -> String?

    var known: [Int32: ProcessIdentity] = [:]
    var matched: Set<ProcessIdentity.Key> = []
    var active: [String: WorkUnit] = [:]
    var memberOf: [ProcessIdentity.Key: Set<String>] = [:]
    var services: [ProcessIdentity.Key: Service] = [:]
    var sessionRules: [String: @Sendable (ProcessIdentity) -> Bool] = [:]
    var finished: [WorkUnit] = []

    /// An engine using `patterns`; `worktreeFor` maps a working directory to its worktree.
    public init(patterns: [WorkUnitPattern] = WorkUnitPatterns.all,
                worktreeFor: @escaping @Sendable (String) -> String? = { _ in nil }) {
        self.patterns = patterns; self.worktreeFor = worktreeFor
    }

    /// Units still running.
    public var activeUnits: [WorkUnit] { active.values.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) } }

    /// Units that ended since the last call, oldest first.
    public mutating func drainFinished() -> [WorkUnit] {
        defer { finished.removeAll() }
        return finished
    }

    /// True when `pid` is a member of an open unit.
    public func isMember(_ pid: Int32) -> Bool {
        guard let p = known[pid] else { return false }
        return !(memberOf[p.key] ?? []).isEmpty
    }

    /// True when `pid` is a build service being watched for bursts.
    public func isService(_ pid: Int32) -> Bool {
        guard let p = known[pid] else { return false }
        return services[p.key] != nil
    }

    // MARK: Input

    /// Records that `process` exists (or exec'd into a new image). `agent` names the coding
    /// agent when the engine's classifier says this process is the root of an agent session.
    public mutating func observe(_ process: ProcessIdentity, at now: Date, via: WorkUnitDetection,
                                 agent: (name: String, key: String)? = nil) {
        var p = process
        if let old = known[p.pid] {
            if old.startTimeMicroseconds != p.startTimeMicroseconds {
                // The pid was reused: the old process ended before this one started.
                if old.exitedAt == nil { exited(pid: old.pid, at: max(old.lastSeenAt, p.startedAt), status: nil, exact: false) }
                known[p.pid] = nil
            } else {
                if old.exitedAt != nil { return }      // a late sighting of a process already gone
                p.firstSeenAt = min(old.firstSeenAt, p.firstSeenAt)
                if p.arguments == nil { p.arguments = old.arguments }
                if p.executablePath == nil { p.executablePath = old.executablePath }
                if p.workingDirectory == nil { p.workingDirectory = old.workingDirectory }
                let execd = p.executablePath != old.executablePath || p.arguments != old.arguments || p.name != old.name
                if execd { matched.remove(p.key) }    // a new image may match a row the old one did not
            }
        }
        p.lastSeenAt = max(p.lastSeenAt, now)
        known[p.pid] = p

        // Units it belongs to through its ancestors, and the nearest build service above it.
        var containing = memberOf[p.key] ?? []
        var service: ProcessIdentity.Key?
        var cursor = p.parentPid
        var depth = 0
        while depth < 64, cursor > 1, let a = known[cursor], a.startTimeMicroseconds <= p.startTimeMicroseconds {
            containing.formUnion(memberOf[a.key] ?? [])
            if service == nil, services[a.key] != nil { service = a.key }
            cursor = a.parentPid
            depth += 1
        }
        if let key = service, var s = services[key] {
            if s.open == nil, case .burst(let tools, _) = patterns[s.pattern].mode,
               Self.toolName(p).map(tools.contains) == true {
                s.bursts += 1
                let row = patterns[s.pattern]
                let id = "\(row.kind.rawValue):\(s.root.pid):\(s.root.startTimeMicroseconds):\(s.bursts)"
                active[id] = WorkUnit(id: id, kind: row.kind, label: row.label, command: s.root.arguments ?? [s.root.name],
                                      commandShape: row.label, worktree: p.workingDirectory.flatMap(worktreeFor),
                                      workingDirectory: p.workingDirectory, root: s.root, processes: [],
                                      startedAt: p.startedAt, endedAt: nil, endExact: false, exitStatus: nil, certain: false,
                                      detection: via, parentUnitID: nil)
                s.open = id
            }
            services[key] = s
            if let open = s.open { containing.insert(open) }
        }
        for (id, rule) in sessionRules where rule(p) { containing.insert(id) }
        for id in containing { add(p, to: id) }

        // A new unit?
        let insideWork = containing.contains { active[$0].map { $0.kind != .agentSession } ?? false }
        if let agent, !insideWork {
            let id = "\(WorkUnitKind.agentSession.rawValue):\(p.pid):\(p.startTimeMicroseconds)"
            if active[id] == nil {
                open(id: id, kind: .agentSession, label: agent.name, command: ParsedCommand(arguments: p.arguments, executablePath: p.executablePath, name: p.name),
                     root: p, certain: true, via: via, parent: nil)
            }
            return
        }
        guard !insideWork, !matched.contains(p.key) else { return }
        matched.insert(p.key)
        guard let index = patterns.firstIndex(where: {
            $0.matches(ParsedCommand(arguments: p.arguments, executablePath: p.executablePath, name: p.name), p)
        }) else { return }
        let row = patterns[index]
        let command = ParsedCommand(arguments: p.arguments, executablePath: p.executablePath, name: p.name)
        let parent = containing.first { active[$0]?.kind == .agentSession }
        let id = "\(row.kind.rawValue):\(p.pid):\(p.startTimeMicroseconds)"
        switch row.mode {
        case .process:
            open(id: id, kind: row.kind, label: row.label, command: command, root: p, certain: row.certain, via: via, parent: parent)
        case .burst:
            if services[p.key] == nil { services[p.key] = Service(root: p, pattern: index) }
        case .session(let associate):
            open(id: id, kind: row.kind, label: row.label, command: command, root: p, certain: row.certain, via: via, parent: parent)
            sessionRules[id] = associate
            for other in known.values where other.exitedAt == nil && other.key != p.key && associate(other) { add(other, to: id) }
        }
    }

    /// Records that `pid` exited at `at`. `exact` is true for a kernel exit notification.
    public mutating func exited(pid: Int32, at: Date, status: Int32?, exact: Bool) {
        guard var p = known[pid], p.exitedAt == nil else { return }
        p.exitedAt = at; p.exitExact = exact; p.exitStatus = status
        known[pid] = p
        for id in memberOf[p.key] ?? [] { add(p, to: id) }
        for id in memberOf[p.key] ?? [] where active[id]?.root.key == p.key {
            close(id, at: at, exact: exact, status: status)
        }
        if let s = services.removeValue(forKey: p.key), let open = s.open, let unit = active[open] {
            // The service itself went away: its burst ends with its last process.
            let last = unit.processes.compactMap(\.exitedAt).max() ?? at
            close(open, at: min(last, at), exact: unit.processes.allSatisfy(\.exitExact), status: nil)
        }
    }

    /// A sweep's view: every process in `seen` is observed; known processes missing from it
    /// that `isAlive` confirms are gone are marked exited (inexactly) at `at`. `agents` maps an
    /// agent session root pid to its name and key.
    public mutating func sweep(_ seen: [ProcessIdentity], at: Date, agents: [Int32: (name: String, key: String)] = [:],
                               isAlive: (Int32, UInt64) -> Bool) {
        // Parents before children, so a whole new tree is classified top-down.
        let ordered = seen.sorted { ($0.startTimeMicroseconds, $0.pid) < ($1.startTimeMicroseconds, $1.pid) }
        for p in ordered { observe(p, at: at, via: .sweep, agent: agents[p.pid]) }
        let present = Set(seen.map(\.key))
        for p in known.values where p.exitedAt == nil && !present.contains(p.key) && !isAlive(p.pid, p.startTimeMicroseconds) {
            exited(pid: p.pid, at: at, status: nil, exact: false)
        }
        tick(at: at)
        forgetIdle(at: at)
    }

    /// Closes build-service bursts that have gone quiet.
    public mutating func tick(at now: Date) {
        for (key, s) in services {
            guard let open = s.open, let unit = active[open], case .burst(_, let idle) = patterns[s.pattern].mode else { continue }
            guard !unit.processes.isEmpty, unit.processes.allSatisfy({ $0.exitedAt != nil }) else { continue }
            let last = unit.processes.compactMap(\.exitedAt).max() ?? now
            if now.timeIntervalSince(last) >= idle {
                close(open, at: last, exact: unit.processes.allSatisfy(\.exitExact), status: nil)
                services[key]?.open = nil
            }
        }
    }

    // MARK: Units

    private mutating func open(id: String, kind: WorkUnitKind, label: String, command: ParsedCommand, root: ProcessIdentity,
                               certain: Bool, via: WorkUnitDetection, parent: String?) {
        var cwd = root.workingDirectory
        // xcodebuild names its project; when run from elsewhere, the project's folder is where it ran.
        if command.tool == "xcodebuild", let flag = command.rest.firstIndex(where: { $0 == "-project" || $0 == "-workspace" }),
           flag + 1 < command.rest.count {
            let path = command.rest[flag + 1]
            let absolute = path.hasPrefix("/") ? path : (root.workingDirectory ?? "") + "/" + path
            cwd = (absolute as NSString).deletingLastPathComponent
        }
        active[id] = WorkUnit(id: id, kind: kind, label: label, command: root.arguments ?? [root.name], commandShape: command.shape,
                              worktree: cwd.flatMap(worktreeFor), workingDirectory: root.workingDirectory, root: root,
                              processes: [], startedAt: root.startedAt, endedAt: nil, endExact: false, exitStatus: nil,
                              certain: certain, detection: via, parentUnitID: parent)
        add(root, to: id)
        // Descendants already known (a unit found by a sweep after it started children).
        for other in known.values where other.key != root.key && isDescendant(other, of: root) { add(other, to: id) }
    }

    private func isDescendant(_ p: ProcessIdentity, of root: ProcessIdentity) -> Bool {
        var cursor = p.parentPid
        var depth = 0
        while depth < 64, cursor > 1, let a = known[cursor], a.startTimeMicroseconds <= p.startTimeMicroseconds {
            if a.key == root.key { return true }
            cursor = a.parentPid
            depth += 1
        }
        return false
    }

    private mutating func add(_ p: ProcessIdentity, to id: String) {
        guard var unit = active[id] else { return }
        if let i = unit.processes.firstIndex(where: { $0.key == p.key }) {
            unit.processes[i] = p
        } else {
            unit.processes.append(p)
        }
        if unit.root.key == p.key { unit.root = p }
        if unit.worktree == nil, let cwd = p.workingDirectory, let w = worktreeFor(cwd) { unit.worktree = w; unit.workingDirectory = unit.workingDirectory ?? cwd }
        active[id] = unit
        memberOf[p.key, default: []].insert(id)
    }

    private mutating func close(_ id: String, at: Date, exact: Bool, status: Int32?) {
        guard var unit = active.removeValue(forKey: id) else { return }
        unit.endedAt = at; unit.endExact = exact; unit.exitStatus = status
        unit.processes.sort { ($0.startTimeMicroseconds, $0.pid) < ($1.startTimeMicroseconds, $1.pid) }
        finished.append(unit)
        sessionRules[id] = nil
        for p in unit.processes { memberOf[p.key]?.remove(id); if memberOf[p.key]?.isEmpty == true { memberOf[p.key] = nil } }
        for (key, s) in services where s.open == id { services[key]?.open = nil }
    }

    /// Drops exited processes that no open unit needs, so memory stays bounded.
    private mutating func forgetIdle(at now: Date) {
        for (pid, p) in known where p.exitedAt != nil && memberOf[p.key] == nil && services[p.key] == nil {
            known[pid] = nil
            matched.remove(p.key)
        }
    }

    static func toolName(_ p: ProcessIdentity) -> String? {
        ParsedCommand(arguments: p.arguments, executablePath: p.executablePath, name: p.name).tool
    }
}
