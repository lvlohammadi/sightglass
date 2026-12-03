import Foundation
import SightglassEngine

/// The `worktrees`, `agents` and `containers` commands of the `sightglass` tool.
public enum DeveloperCLI {
    /// Commands this module answers.
    public static let commands: Set<String> = ["worktrees", "agents", "containers", "units"]

    /// Lines for the tool's usage text.
    public static let usage = """
      worktrees   Git worktrees: branch, changes, ahead/behind, merged, size, what runs there
      agents      Running coding agents with their processes, CPU, memory, energy and state
      containers  Containers per runtime, computed as docker stats does, and the runtime's own cost
      units       Builds, tests, installs, pulls and agent sessions seen while watching
    """

    /// Runs `arguments` (command first) and returns the exit status.
    public static func run(_ arguments: [String]) async -> Int32 {
        if arguments.contains("--help") || arguments.contains("-h") {
            print(Options.help)
            return 0
        }
        do {
            let options = try Options.parse(arguments)
            switch options.command {
            case "worktrees": try await worktrees(options)
            case "agents": try await agents(options)
            case "units": try await units(options)
            default: try await containers(options)
            }
            return 0
        } catch let error as Options.Problem {
            FileHandle.standardError.write(Data(CLIUsage.error(error.message, command: arguments.first).utf8))
            return 64
        } catch {
            FileHandle.standardError.write(Data("sightglass: \(error)\n".utf8))
            return 1
        }
    }

    struct Options {
        struct Problem: Error { var message: String }
        var command = ""
        var json = false
        var interval: Double?
        var folders: [String] = []
        var excluded: [String] = []
        var size = false
        var duration: Double?

        static let help = """
        Usage: sightglass worktrees [--folder <path>]... [--exclude <path>]... [--size] [--json]
               sightglass agents [--interval <s>] [--json]
               sightglass containers [--interval <s>] [--json]
               sightglass units [--duration <s>] [--json]

          --folder <path>  Also look for repositories in this folder (three levels down)
          --exclude <path> Never read repositories or worktrees inside this folder
          --size           Measure each worktree's size on disk now (can take a while)
          --interval <s>   Seconds between the two samples a rate needs (0.2 to 60)
          --duration <s>   units: how long to watch (1 to 3600, default 10)
          --json           Machine-readable output
        """

        /// The options each command takes; any other is refused, not ignored.
        static let applicable: [String: Set<String>] = [
            "worktrees": ["--folder", "--exclude", "--size", "--json"],
            "agents": ["--interval", "--json"],
            "containers": ["--interval", "--json"],
            "units": ["--duration", "--json"],
        ]

        static func parse(_ argv: [String]) throws -> Options {
            var o = Options()
            var given: [String] = []
            var i = 0
            func value(_ flag: String) throws -> String {
                i += 1
                guard i < argv.count else { throw Problem(message: "\(flag) needs a value") }
                return argv[i]
            }
            while i < argv.count {
                let a = argv[i]
                if a.hasPrefix("-") { given.append(a) }
                switch a {
                case "--json": o.json = true
                case "--size": o.size = true
                case "--folder":
                    let path = try value(a)
                    if let problem = CLIUsage.folderProblem(a, path) { throw Problem(message: problem) }
                    // Stored as validated: "~/x" is not a folder name the scan can open.
                    o.folders.append((path as NSString).expandingTildeInPath)
                case "--exclude":
                    let path = try value(a)
                    // An empty folder would contain every path and hide every worktree.
                    guard !path.isEmpty else { throw Problem(message: "--exclude needs a folder, got an empty value") }
                    o.excluded.append(Paths.real((path as NSString).expandingTildeInPath))
                case "--duration":
                    let text = try value(a)
                    guard let d = Double(text), d >= 1, d <= 3600 else {
                        throw Problem(message: "--duration must be between 1 and 3600 seconds, got \"\(text)\"")
                    }
                    o.duration = d
                case "--interval":
                    let text = try value(a)
                    guard let s = Double(text), s >= 0.2, s <= 60 else {
                        throw Problem(message: "--interval must be between 0.2 and 60 seconds, got \"\(text)\"")
                    }
                    o.interval = s
                default:
                    if a.hasPrefix("-") { throw Problem(message: "Unknown option \(a)") }
                    guard o.command.isEmpty, DeveloperCLI.commands.contains(a) else {
                        throw Problem(message: "Unknown command \"\(a)\"")
                    }
                    o.command = a
                }
                i += 1
            }
            guard !o.command.isEmpty else { throw Problem(message: "No command") }
            if let allowed = applicable[o.command], let extra = given.first(where: { !allowed.contains($0) }) {
                throw Problem(message: "\(extra) does not apply to \(o.command)")
            }
            return o
        }
    }

    // MARK: worktrees

    struct WorktreesOutput: Encodable {
        var worktrees: [Worktree]
        var gitUnavailableReason: String?
        var note = "behind is as of the last fetch: Sightglass never fetches. size is allocated bytes, hard links counted once."
    }

    /// The WORKTREE column: the worktree, or a dash when the process is not in one (a working
    /// directory such as `/` is not a worktree).
    static func worktreeCell(_ worktree: String?) -> String {
        guard let worktree, worktree != "/", !worktree.isEmpty else { return "—" }
        return shortenHome(worktree)
    }

    static func worktrees(_ o: Options) async throws {
        guard let git = GitReader.system() else {
            let reason = "git is not installed (looked in \(GitLocator.candidates.joined(separator: ", ")))"
            if o.json { return try printJSON(WorktreesOutput(worktrees: [], gitUnavailableReason: reason)) }
            print(reason)
            return
        }
        let sizes = WorktreeSizeCache()
        let scanner = WorktreeScanner(git: git, sizes: sizes)
        let sweep = SystemProcessSource().sweep(includeThreads: false)
        var resolver = WorktreeResolver()
        var candidates = RepositoryDiscovery.worktreeRoots(inFolders: o.folders + [FileManager.default.currentDirectoryPath])
        candidates += RepositoryDiscovery.worktreeRoots(fromWorkingDirectories: sweep.processes.compactMap(\.workingDirectory),
                                                        resolver: &resolver)
        let outside: (String) -> Bool = { path in !o.excluded.contains { Paths.contains($0, path) } }
        let repositories = scanner.repositories(for: candidates.filter(outside))
        if o.size {
            for entries in repositories {
                for e in entries where !e.isBare && !e.isPrunable && outside(e.path) { _ = try? sizes.measureNow(e.path) }
            }
        }
        var list: [Worktree] = []
        for entries in repositories {
            list += await scanner.read(repository: entries, measureSizes: o.size, excluded: o.excluded)
        }
        if !o.size {
            for i in list.indices { list[i].size = .unavailable(String(localized: "Not measured; pass --size", bundle: .sightglass)) }
        }
        let derived = DerivedData.folders()
        if o.size { for f in derived where list.contains(where: { Paths.contains($0.path, f.workspacePath) }) { _ = try? sizes.measureNow(f.path) } }
        DerivedData.attach(derived, to: &list, sizes: o.size ? sizes : nil)

        var classifier = OwnerClassifier()
        let owners = classifier.classify(sweep.processes).owners
        var containers: [ContainerInfo] = []
        let sampler = ContainerSampler()
        for endpoint in ContainerRuntimeLocator().locate() { containers += sampler.sample(endpoint).containers }
        ActivityMapper.apply(processes: sweep.processes, owners: owners, ports: SystemPortSource().listeningPorts(includeUDP: false),
                             worktrees: &list, containers: &containers)

        if o.json { return try printJSON(WorktreesOutput(worktrees: list, gitUnavailableReason: nil)) }
        guard !list.isEmpty else {
            print("No git worktrees found. Add a folder with --folder, or run from inside a repository.")
            return
        }
        var t = Table(["WORKTREE", "BRANCH", "CHANGED", "AHEAD", "BEHIND", "LAST COMMIT", "MERGED", "SIZE", "DERIVED", "PROCS", "PORTS", "CTRS", "PATH"],
                      right: [2, 3, 4, 7, 8, 9, 11])
        for w in list {
            let merged: String = w.isDefaultBranch ? "default" : text(w.merged) { $0 ? "yes" : "no" }
            t.add([w.repository + (w.isMain ? "" : " ⋯"), w.branch ?? "(detached \(w.head.map { String($0.prefix(7)) } ?? "?"))",
                   text(w.changedFiles) { String($0) }, text(w.ahead) { String($0) }, text(w.behind) { String($0) },
                   text(w.lastCommit) { age($0) }, merged, text(w.size) { Format.diskBytes($0).text },
                   w.derivedData.isEmpty ? "" : text(w.derivedDataSize) { Format.diskBytes($0).text },
                   String(w.activity.processes.count), w.activity.ports.map { String($0.port) }.joined(separator: ","),
                   String(w.activity.containers.count), shortenHome(w.path)])
        }
        print(t.render())
        print("\n⋯ linked worktree. Behind is as of the last fetch (never fetched here). DERIVED is Xcode's DerivedData for it, not in SIZE.")
        print("— unavailable; run with --json for reasons.")
    }

    // MARK: agents

    struct AgentsOutput: Encodable {
        var windowSeconds: Double
        var agents: [AgentSession]
        var cpuConvention = "share of one core; 1.0 is one core fully busy"
        var activityConvention = "always an estimate; activityBasis says what it rests on"
    }

    static func agents(_ o: Options) async throws {
        let interval = o.interval ?? 2
        let source = SystemProcessSource()
        let clock = SystemClock()
        let first = source.sweep(includeThreads: false)
        let start = clock.now()
        try await Task.sleep(for: .seconds(interval))
        let second = source.sweep(includeThreads: false)
        let elapsed = clock.now().seconds(since: start)
        var classifier = OwnerClassifier()
        let classification = classifier.classify(second.processes)
        var resolver = WorktreeResolver()
        let sessions = AgentSessionDetector().sessions(
            in: ProcessWindow(previous: first, current: second, elapsedSeconds: elapsed),
            classification: classification, resolver: &resolver)

        if o.json { return try printJSON(AgentsOutput(windowSeconds: elapsed, agents: sessions)) }
        guard !sessions.isEmpty else { print("No coding agents are running."); return }
        var t = Table(["TOOL", "PID", "STATE", "CPU", "MEM", "ENERGY", "PROCS", "UPTIME", "WORKTREE"], right: [1, 3, 4, 5, 6, 7])
        for s in sessions {
            let state = s.activity.value.map { "≈" + $0.rawValue } ?? "—"
            t.add([s.tool, String(s.pid), state, text(s.cpu) { Format.cpuPercent($0) + "%" }, Format.bytes(s.memoryBytes).text,
                   text(s.energyWatts) { Format.power($0).text }, String(s.processCount),
                   Format.duration(seconds: s.elapsedSeconds), worktreeCell(s.worktree)])
        }
        print(t.render())
        print(String(format: "\nWindow %.2f s. CPU is a share of one core. State (≈) is an estimate; --json gives its basis.", elapsed))
    }

    // MARK: containers

    struct ContainersOutput: Encodable {
        var windowSeconds: Double
        var runtimes: [RuntimeState]
        var cpuConvention = "cpuPercent as docker stats: 100 is one CPU of the runtime's virtual machine; hostCost.cpu is a share of one Mac core"
        var memoryConvention = "memoryUsedBytes as docker stats: usage minus inactive file cache"
    }

    static func containers(_ o: Options) async throws {
        let interval = o.interval ?? 1
        let endpoints = ContainerRuntimeLocator().locate()
        let source = SystemProcessSource()
        let clock = SystemClock()
        let sampler = ContainerSampler()
        let firstSweep = source.sweep(includeThreads: false)
        let start = clock.now()
        for e in endpoints { _ = sampler.sample(e) }
        try await Task.sleep(for: .seconds(interval))
        let secondSweep = source.sweep(includeThreads: false)
        let elapsed = clock.now().seconds(since: start)
        var runtimes = endpoints.map { sampler.sample($0) }
        var classifier = OwnerClassifier()
        let owners = classifier.classify(secondSweep.processes).owners
        let window = ProcessWindow(previous: firstSweep, current: secondSweep, elapsedSeconds: elapsed)
        // Apple's `container` has no socket: it is read through its own command, as the app does.
        if let apple = AppleContainerRuntime() {
            var state = apple.sample()
            if state.error == nil, state.containers.contains(where: { $0.state == "running" }) {
                // The first reading only starts the statistics read; this command waits for it.
                apple.readStatistics()
                state = apple.sample()
            }
            runtimes.append(state)
        }
        for i in runtimes.indices {
            if let key = runtimes[i].endpoint.kind.ownerKey { runtimes[i].hostCost = window.hostCost(ownerKey: key, owners: owners) }
        }

        if o.json { return try printJSON(ContainersOutput(windowSeconds: elapsed, runtimes: runtimes)) }
        guard !runtimes.isEmpty else {
            print("No container runtime found (Docker Desktop, OrbStack, Colima, Rancher Desktop, Podman or Apple container).")
            return
        }
        for r in runtimes {
            var header = "\(r.name)\(r.version.map { " \($0)" } ?? "") · \(shortenHome(r.endpoint.socketPath))"
            if let cpus = r.machineCPUs, let mem = r.machineMemoryBytes { header += " · VM \(cpus) CPUs, \(Format.bytes(UInt64(max(0, mem))).text)" }
            print(header)
            if let error = r.error { print("  \(error)\n"); continue }
            if let cost = r.hostCost {
                print("  On the Mac: \(text(cost.cpu) { Format.cpuPercent($0) + "%" }) of a core, \(Format.bytes(cost.memoryBytes).text), "
                      + "\(text(cost.energyWatts) { Format.power($0).text }), \(cost.processCount) processes")
            }
            var t = Table(["NAME", "STATE", "CPU %", "MEM USAGE / LIMIT", "MEM %", "NET I/O", "BLOCK I/O", "PIDS", "RESTARTS", "HEALTH", "PORTS", "PROJECT"],
                          right: [2, 3, 4, 5, 6, 7, 8])
            for c in r.containers {
                let f = c.figures
                let fmt = DockerStatsFormat.self
                let mem = f.map { "\(text($0.memoryUsedBytes) { fmt.binary(Double($0)) }) / \(text($0.memoryLimitBytes) { fmt.binary(Double($0)) })" } ?? "—"
                let net = f.map { "\(text($0.networkReceivedBytes) { fmt.decimal(Double($0)) }) / \(text($0.networkSentBytes) { fmt.decimal(Double($0)) })" } ?? "—"
                let block = f.map { "\(text($0.blockReadBytes) { fmt.decimal(Double($0)) }) / \(text($0.blockWrittenBytes) { fmt.decimal(Double($0)) })" } ?? "—"
                t.add([c.name, c.state, f.map { text($0.cpuPercent) { fmt.percent($0) } } ?? "—", mem,
                       f.map { text($0.memoryPercent) { fmt.percent($0) } } ?? "—", net, block,
                       f.map { text($0.pids) { String($0) } } ?? "—", text(c.restartCount) { String($0) }, c.health ?? "",
                       c.ports.map(\.dockerText).joined(separator: ", "), c.compose?.project ?? ""])
            }
            print(t.render().split(separator: "\n").map { "  " + $0 }.joined(separator: "\n"))
            print("")
        }
        print(String(format: "CPU %% and memory as docker stats computes them, over %.2f s. CPU %% is of one VM CPU; the Mac line is of one Mac core.", elapsed))
    }

    // MARK: units

    struct UnitsOutput: Encodable {
        var watchedSeconds: Double
        var finished: [UnitRow]
        var running: [WorkUnit]
        var note = "processes are identities (pid and start time) for the history store to total; nothing is totalled here"
    }

    struct UnitRow: Encodable {
        var unit: WorkUnit
        var previousSimilarRun: String?
        var similarity: String?
    }

    static func units(_ o: Options) async throws {
        let duration = o.duration ?? 10
        let tracker = WorkUnitTracker()
        let source = SystemProcessSource()
        var classifier = OwnerClassifier()
        let clock = SystemClock()
        let start = clock.now()
        var finished: [WorkUnit] = []
        while true {
            let sweep = source.sweep(includeThreads: false)
            tracker.ingest(sweep, classification: classifier.classify(sweep.processes))
            finished += tracker.drainFinished()
            if clock.now().seconds(since: start) >= duration { break }
            try await Task.sleep(for: .seconds(1))
        }
        // The time actually watched: the loop ends on the first sweep past `duration`, which is later than it.
        let watched = watchedSeconds(since: start, clock: clock)
        let rows = finished.map { u -> UnitRow in
            let match = WorkUnitHistory.previous(similarTo: u, in: finished)
            return UnitRow(unit: u, previousSimilarRun: match?.unit.id, similarity: match?.similarity.rawValue)
        }
        tracker.stop()
        if o.json { return try printJSON(UnitsOutput(watchedSeconds: watched, finished: rows, running: tracker.active)) }
        var t = Table(["KIND", "UNIT", "STATE", "DURATION", "PROCS", "WORKTREE", "SHAPE"], right: [3, 4])
        func add(_ u: WorkUnit, _ state: String) {
            let mark = u.certain ? "" : "≈"
            t.add([u.kind.rawValue, mark + u.label, state, Format.duration(seconds: u.duration()) + (u.endedAt != nil && !u.endExact ? " ≤" : ""),
                   String(u.processes.count), worktreeCell(u.worktree),
                   String(u.commandShape.prefix(48))])
        }
        for u in finished { add(u, "ended") }
        for u in tracker.active { add(u, "running") }
        guard !finished.isEmpty || !tracker.active.isEmpty else { print("No units of work in \(Int(duration)) s."); return }
        print(t.render())
        print("\n≈ heuristic match. ≤ end found by a sweep (an upper bound), not by the exit event. --json lists every process.")
    }

    /// Seconds from `start` to now on `clock`: what `units --json` reports as watched, measured
    /// rather than the duration that was asked for.
    static func watchedSeconds(since start: MonotonicTime, clock: any EngineClock) -> Double {
        clock.now().seconds(since: start)
    }

    // MARK: helpers

    static func printJSON<T: Encodable>(_ value: T) throws {
        let encoder = JSONOutput.encoder()
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    static func text<T: Sendable>(_ reading: Reading<T>, _ format: (T) -> String) -> String {
        switch reading {
        case .measured(let v): format(v)
        case .estimated(let v): "≈" + format(v)
        case .unavailable: "—"
        }
    }

    static func age(_ date: Date) -> String {
        Format.duration(seconds: max(0, Date().timeIntervalSince(date))) + " ago"
    }

    static func shortenHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        // On a path-component boundary only: another account's "/Users/dev2" is not "~2".
        guard home.count > 1 else { return path }
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// A plain aligned table.
    struct Table {
        var header: [String]
        var right: Set<Int>
        var rows: [[String]] = []
        init(_ header: [String], right: Set<Int> = []) { self.header = header; self.right = right }
        mutating func add(_ row: [String]) { rows.append(row) }
        func render() -> String {
            let all = [header] + rows
            let widths = header.indices.map { i in all.map { i < $0.count ? $0[i].count : 0 }.max() ?? 0 }
            return all.map { row in
                header.indices.map { i in
                    let cell = i < row.count ? row[i] : ""
                    let pad = String(repeating: " ", count: max(0, widths[i] - cell.count))
                    return right.contains(i) ? pad + cell : cell + pad
                }.joined(separator: "  ").trimmingCharacters(in: .whitespaces)
            }.joined(separator: "\n")
        }
    }
}
