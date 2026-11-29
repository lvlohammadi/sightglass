import Darwin
import Foundation
import SightglassEngine
import Synchronization
import Testing
@testable import SightglassDeveloper

/// A recorded process list: the command's subtree as `ps -axo pid,ppid,command` saw it every 20 ms.
struct RecordedRun {
    var root: Int32
    /// One entry per sample: the processes alive in it.
    var samples: [[ProcessIdentity]]
    /// Every pid that appeared under the root.
    var allPids: Set<Int32>

    static let base = Date(timeIntervalSince1970: 1_795_000_000)

    static func load(_ name: String) throws -> RecordedRun {
        let text = String(decoding: try Fixture.data("processes/\(name).txt"), as: UTF8.self)
        var root: Int32 = 0
        var blocks: [[(Int32, Int32, String)]] = [[]]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("#") || line.isEmpty { continue }
            if line.hasPrefix("root ") { root = Int32(line.dropFirst(5)) ?? 0; continue }
            if line == "---" { blocks.append([]); continue }
            let parts = line.split(separator: " ", maxSplits: 2)
            guard parts.count == 3, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { continue }
            blocks[blocks.count - 1].append((pid, ppid, String(parts[2])))
        }
        // ps gives no start times: a process starts at the sample it first appears in.
        var firstSeen: [Int32: Int] = [:]
        for (i, block) in blocks.enumerated() { for (pid, _, _) in block where firstSeen[pid] == nil { firstSeen[pid] = i } }
        let samples = blocks.enumerated().map { i, block in
            block.map { pid, ppid, command -> ProcessIdentity in
                let at = base.addingTimeInterval(Double(i) * 0.02)
                let start = UInt64((base.timeIntervalSince1970 + Double(firstSeen[pid] ?? i) * 0.02) * 1e6)
                if command.hasPrefix("("), command.hasSuffix(")") {
                    // A zombie or a process between fork and exec: only its short name.
                    return ProcessIdentity(pid: pid, startTimeMicroseconds: start, parentPid: ppid, name: String(command.dropFirst().dropLast()), seenAt: at)
                }
                let args = command.split(separator: " ").map(String.init)
                let exe = args.first ?? command
                return ProcessIdentity(pid: pid, startTimeMicroseconds: start, parentPid: ppid,
                                       name: String(ParsedCommand.base(exe).prefix(16)),
                                       executablePath: exe.hasPrefix("/") ? exe : nil, arguments: args,
                                       workingDirectory: "/Users/dev/proj", seenAt: at)
            }
        }
        return RecordedRun(root: root, samples: samples, allPids: Set(blocks.flatMap { $0.map(\.0) }))
    }

    /// Replays the samples through the sweep path, then one empty sample so the root is found gone.
    func replay(engine: inout WorkUnitEngine) -> [WorkUnit] {
        for (i, sample) in samples.enumerated() {
            engine.sweep(sample, at: Self.base.addingTimeInterval(Double(i) * 0.02), isAlive: { _, _ in false })
        }
        engine.sweep([], at: Self.base.addingTimeInterval(Double(samples.count) * 0.02), isAlive: { _, _ in false })
        return engine.drainFinished()
    }
}

@Suite struct WorkUnitRecordedTests {
    @Test(arguments: [
        ("swift-build", WorkUnitKind.build, "swift build", true),
        ("swift-test", .test, "swift test", true),
        ("xcodebuild", .build, "xcodebuild", true),
        ("go-build", .build, "go build", true),
        ("cargo-build", .build, "cargo build", true),
        ("tsc", .build, "tsc", true),
        ("npm-test", .test, "npm test", true),
        ("npm-run-build", .build, "npm run build", true),
        ("pytest", .test, "pytest", true),
        ("python-m-pytest", .test, "pytest", true),
        ("make", .build, "make", false),
    ])
    func recordedRunIsOneUnitWithEveryProcess(name: String, kind: WorkUnitKind, label: String, certain: Bool) throws {
        let run = try RecordedRun.load(name)
        var engine = WorkUnitEngine(worktreeFor: { $0.hasPrefix("/Users/dev/proj") ? "/Users/dev/proj" : nil })
        let units = run.replay(engine: &engine)
        // Exactly one unit: helpers inside it (xcodebuild's SWBBuildService, make's `xcodebuild -find`,
        // swift's compiler drivers) never open a unit of their own.
        #expect(units.count == 1, "\(units.map(\.label))")
        let unit = try #require(units.first)
        #expect(unit.kind == kind && unit.label == label && unit.certain == certain)
        #expect(unit.root.pid == run.root)
        #expect(Set(unit.processes.map(\.pid)) == run.allPids)
        #expect(unit.detection == .sweep && !unit.endExact)
        #expect(unit.worktree == "/Users/dev/proj")
        #expect((unit.endedAt ?? .distantPast) > unit.startedAt)
        #expect(engine.activeUnits.isEmpty)
    }

    @Test func recordedRunsHaveRealShapes() throws {
        var engine = WorkUnitEngine()
        let unit = try #require(try RecordedRun.load("xcodebuild").replay(engine: &engine).first)
        #expect(unit.commandShape == "xcodebuild -scheme Hello -destination platform=macOS -derivedDataPath … build")
        var e2 = WorkUnitEngine()
        let go = try #require(try RecordedRun.load("go-build").replay(engine: &e2).first)
        #expect(go.commandShape == "go build -o out …")
    }
}

@Suite struct WorkUnitPatternTests {
    func identity(_ args: [String], path: String? = nil, name: String? = nil) -> ProcessIdentity {
        ProcessIdentity(pid: 10, startTimeMicroseconds: 1, parentPid: 1, name: name ?? ParsedCommand.base(args.first ?? ""),
                        executablePath: path, arguments: args, seenAt: Date())
    }

    @Test(arguments: [
        (["swift", "build", "-c", "release"], "swift build", WorkUnitKind.build),
        (["/usr/bin/xcrun", "swift", "test", "--parallel"], "swift test", .test),
        (["swift", "package", "resolve"], "swift package resolve", .install),
        (["/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild", "-scheme", "App", "test"], "xcodebuild test", .test),
        (["xcodebuild", "-resolvePackageDependencies"], "xcodebuild resolve packages", .install),
        (["xcodebuild", "-workspace", "A.xcworkspace", "-scheme", "A", "build"], "xcodebuild", .build),
        (["cargo", "build", "--release"], "cargo build", .build),
        (["cargo", "test"], "cargo test", .test),
        (["go", "test", "./..."], "go test", .test),
        (["node", "/x/node_modules/.bin/tsc", "-p", "."], "tsc", .build),
        (["node", "/x/node_modules/vite/bin/vite.js", "build"], "vite build", .build),
        (["npx", "vite", "build"], "vite build", .build),
        (["node", "/x/bin/npm", "test"], "npm test", .test),
        (["node", "/x/bin/npm", "run", "test"], "npm test", .test),
        (["pnpm", "install"], "npm install", .install),
        (["node", "/x/bin/npm", "ci"], "npm install", .install),
        (["yarn"], "yarn", .install),
        (["/Library/Frameworks/Python.framework/Versions/3.14/bin/python3", "/x/bin/pytest", "-q"], "pytest", .test),
        (["/x/Python.app/Contents/MacOS/Python", "-m", "pytest"], "pytest", .test),
        (["python3", "-m", "pip", "install", "requests"], "pip install", .install),
        (["docker", "pull", "redis:7"], "docker pull", .pull),
        (["docker", "compose", "-f", "x.yml", "pull"], "docker pull", .pull),
        (["docker", "buildx", "build", "."], "docker build", .build),
        (["brew", "upgrade"], "brew install", .install),
        (["/usr/bin/make", "-j8"], "make", .build),
        (["ollama", "pull", "llama3"], "ollama pull", .pull),
    ])
    func matches(args: [String], label: String, kind: WorkUnitKind) throws {
        let (row, _) = try #require(WorkUnitPatterns.match(identity(args)))
        #expect(row.label == label && row.kind == kind)
    }

    @Test(arguments: [
        ["swift", "--version"], ["swift", "run"], ["node", "/x/vite.js"], ["node", "/x/bin/npm", "start"],
        ["xcodebuild", "-sdk", "", "-find", "make"], ["xcodebuild", "-version"], ["docker", "ps"], ["tsc", "--watch"],
        ["git", "status"], ["cargo", "run"], ["make", "--version"], ["zsh"],
    ])
    func doesNotMatch(args: [String]) {
        #expect(WorkUnitPatterns.match(identity(args)) == nil, "\(args)")
    }

    @Test func uncertainRowsAreMarked() throws {
        #expect(try #require(WorkUnitPatterns.match(identity(["make"]))).0.certain == false)
        #expect(try #require(WorkUnitPatterns.match(identity(["yarn"]))).0.certain == false)
        #expect(try #require(WorkUnitPatterns.match(identity(["swift", "build"]))).0.certain == true)
        let service = identity(["SWBBuildService"], path: "/Applications/Xcode.app/Contents/SharedFrameworks/SwiftBuild.framework/Versions/A/PlugIns/SWBBuildService.bundle/Contents/MacOS/SWBBuildService")
        #expect(try #require(WorkUnitPatterns.match(service)).0.certain == false)
        let simulator = identity(["Simulator"], path: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator")
        #expect(try #require(WorkUnitPatterns.match(simulator)).0.kind == .simulator)
    }

    @Test func shapesIgnorePathsAndNumbers() {
        func shape(_ args: [String]) -> String { ParsedCommand(arguments: args, executablePath: nil, name: "").shape }
        #expect(shape(["swift", "build", "-c", "release", "--product", "Foo"]) == "swift build -c release --product Foo")
        #expect(shape(["pytest", "tests/test_a.py", "tests/test_b.py", "-k", "fast"]) == "pytest … -k fast")
        #expect(shape(["node", "/a/b/npm", "test", "--", "--shard=1/4"]) == "npm test -- --shard")
        #expect(shape(["cargo", "build", "-j", "8"]) == "cargo build -j …")
        #expect(shape(["docker", "pull", "redis:7"]) == "docker pull redis:7")
        #expect(shape(["tsc", "-p", "tsconfig.json"]) == "tsc -p …")
    }
}

@Suite struct WorkUnitEngineTests {
    let t0 = Date(timeIntervalSince1970: 1_795_000_000)
    func p(_ pid: Int32, _ parent: Int32, _ args: [String], at offset: Double, cwd: String = "/w/app", path: String? = nil) -> ProcessIdentity {
        ProcessIdentity(pid: pid, startTimeMicroseconds: UInt64((t0.timeIntervalSince1970 + offset) * 1e6), parentPid: parent,
                        name: String(ParsedCommand.base(args.first ?? "").prefix(16)), executablePath: path, arguments: args,
                        workingDirectory: cwd, seenAt: t0.addingTimeInterval(offset))
    }

    @Test func eventsGiveExactTimesAndKeepQuickChildren() throws {
        var e = WorkUnitEngine(worktreeFor: { $0.hasPrefix("/w/app") ? "/w/app" : nil })
        e.observe(p(100, 1, ["zsh"], at: 0), at: t0, via: .sweep)
        e.observe(p(200, 100, ["swift", "build"], at: 1), at: t0.addingTimeInterval(1), via: .processEvent)
        e.observe(p(201, 200, ["swift-frontend", "-frontend", "-c"], at: 1.5), at: t0.addingTimeInterval(1.5), via: .processEvent)
        e.exited(pid: 201, at: t0.addingTimeInterval(1.503), status: 0, exact: true)      // lived 3 ms
        e.observe(p(202, 200, ["ld"], at: 2), at: t0.addingTimeInterval(2), via: .processEvent)
        e.exited(pid: 202, at: t0.addingTimeInterval(2.1), status: 0, exact: true)
        #expect(e.activeUnits.map(\.label) == ["swift build"])
        e.exited(pid: 200, at: t0.addingTimeInterval(3), status: 0, exact: true)
        let unit = try #require(e.drainFinished().first)
        #expect(unit.processes.map(\.pid) == [200, 201, 202])
        #expect(unit.startedAt == t0.addingTimeInterval(1) && unit.endedAt == t0.addingTimeInterval(3) && unit.endExact)
        #expect(unit.exitStatus == 0 && unit.detection == .processEvent && unit.worktree == "/w/app")
        #expect(unit.processes.first { $0.pid == 201 }?.exitedAt == t0.addingTimeInterval(1.503))
        // The shell is not part of anything.
        #expect(!e.isMember(100))
    }

    @Test func workInsideAnAgentSessionIsItsOwnUnitWithAParent() throws {
        var e = WorkUnitEngine()
        e.observe(p(50, 1, ["claude"], at: 0), at: t0, via: .sweep, agent: (name: "Claude Code", key: "claude-code"))
        e.observe(p(51, 50, ["zsh", "-c", "npm test"], at: 1), at: t0.addingTimeInterval(1), via: .processEvent)
        e.observe(p(52, 51, ["node", "/x/bin/npm", "test"], at: 1.1), at: t0.addingTimeInterval(1.1), via: .processEvent)
        e.observe(p(53, 52, ["node", "-e", "1"], at: 1.2), at: t0.addingTimeInterval(1.2), via: .processEvent)
        let units = e.activeUnits
        #expect(Set(units.map(\.kind)) == [.agentSession, .test])
        let test = try #require(units.first { $0.kind == .test })
        let agent = try #require(units.first { $0.kind == .agentSession })
        #expect(test.parentUnitID == agent.id)
        #expect(test.processes.map(\.pid) == [52, 53])
        #expect(Set(agent.processes.map(\.pid)) == [50, 51, 52, 53])
        e.exited(pid: 52, at: t0.addingTimeInterval(2), status: 1, exact: true)
        #expect(e.drainFinished().map { ($0.label, $0.exitStatus) }.first! == ("npm test", 1))
        #expect(e.activeUnits.map(\.kind) == [.agentSession])
    }

    @Test func nestedBuildToolsDoNotOpenSecondUnits() {
        var e = WorkUnitEngine()
        e.observe(p(10, 1, ["make"], at: 0), at: t0, via: .processEvent)
        e.observe(p(11, 10, ["cargo", "build"], at: 0.1), at: t0, via: .processEvent)
        e.observe(p(12, 11, ["rustc", "--crate-name", "x"], at: 0.2), at: t0, via: .processEvent)
        #expect(e.activeUnits.map(\.label) == ["make"])
        #expect(e.activeUnits.first?.processes.count == 3)
    }

    @Test func reusedPidIsANewProcess() throws {
        var e = WorkUnitEngine()
        e.observe(p(10, 1, ["go", "build"], at: 0), at: t0, via: .sweep)
        // Same pid, later start: the build ended before the new process began.
        e.observe(p(10, 1, ["vim"], at: 5), at: t0.addingTimeInterval(5), via: .sweep)
        let unit = try #require(e.drainFinished().first)
        #expect(unit.label == "go build" && !unit.endExact)
        #expect(e.activeUnits.isEmpty)
    }

    @Test func sweepEndsAUnitWhoseExitWasNotReported() throws {
        var e = WorkUnitEngine()
        let root = p(10, 1, ["pytest"], at: 0)
        e.sweep([root], at: t0.addingTimeInterval(1), isAlive: { _, _ in true })
        e.sweep([], at: t0.addingTimeInterval(3), isAlive: { pid, _ in pid != 10 })
        let unit = try #require(e.drainFinished().first)
        #expect(unit.endedAt == t0.addingTimeInterval(3) && !unit.endExact)
        #expect(unit.root.lastSeenAt == t0.addingTimeInterval(1))
        // A process the sweep cannot read but which is alive is not ended.
        var e2 = WorkUnitEngine()
        e2.sweep([root], at: t0, isAlive: { _, _ in true })
        e2.sweep([], at: t0.addingTimeInterval(2), isAlive: { _, _ in true })
        #expect(e2.activeUnits.count == 1)
    }

    @Test func xcodeBuildServiceBurstsOpenAndCloseOnIdle() throws {
        var e = WorkUnitEngine(worktreeFor: { $0.hasPrefix("/w/app") ? "/w/app" : nil })
        let servicePath = "/Applications/Xcode.app/Contents/SharedFrameworks/SwiftBuild.framework/Versions/A/PlugIns/SWBBuildService.bundle/Contents/MacOS/SWBBuildService"
        e.observe(p(5, 1, ["/Applications/Xcode.app/Contents/MacOS/Xcode"], at: 0, cwd: "/"), at: t0, via: .sweep)
        e.observe(p(6, 5, [servicePath], at: 0.5, cwd: "/", path: servicePath), at: t0, via: .sweep)
        #expect(e.isService(6) && e.activeUnits.isEmpty)
        // A non-compiler child (a helper) does not start a build.
        e.observe(p(7, 6, ["sh", "-c", "echo"], at: 1), at: t0.addingTimeInterval(1), via: .processEvent)
        #expect(e.activeUnits.isEmpty)
        e.observe(p(8, 6, ["clang", "-c", "a.m"], at: 2, cwd: "/w/app"), at: t0.addingTimeInterval(2), via: .processEvent)
        e.observe(p(9, 6, ["ld", "-o", "App"], at: 3, cwd: "/w/app"), at: t0.addingTimeInterval(3), via: .processEvent)
        let open = try #require(e.activeUnits.first)
        #expect(open.label == "Xcode build" && !open.certain && open.worktree == "/w/app" && open.startedAt == t0.addingTimeInterval(2))
        e.exited(pid: 8, at: t0.addingTimeInterval(2.5), status: 0, exact: true)
        e.exited(pid: 9, at: t0.addingTimeInterval(4), status: 0, exact: true)
        e.tick(at: t0.addingTimeInterval(5))            // 1 s quiet: still open
        #expect(e.activeUnits.count == 1)
        e.tick(at: t0.addingTimeInterval(7.5))          // 3.5 s quiet: closed at the last exit
        let unit = try #require(e.drainFinished().first)
        #expect(unit.endedAt == t0.addingTimeInterval(4) && unit.endExact)
        #expect(unit.processes.map(\.pid) == [8, 9])     // the service itself is not charged
        #expect(unit.root.pid == 6)
        // The next compile starts a second burst.
        e.observe(p(10, 6, ["swift-frontend", "-c"], at: 10, cwd: "/w/app"), at: t0.addingTimeInterval(10), via: .processEvent)
        #expect(e.activeUnits.first?.id.hasSuffix(":2") == true)
    }

    @Test func simulatorSessionCollectsItsDevices() throws {
        var e = WorkUnitEngine()
        let sim = "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator"
        let launchdSim = ProcessIdentity(pid: 31, startTimeMicroseconds: 1, parentPid: 1, name: "launchd_sim",
                                         executablePath: "/Library/Developer/CoreSimulator/Volumes/iOS/launchd_sim", arguments: ["launchd_sim"], seenAt: t0)
        e.observe(launchdSim, at: t0, via: .sweep)
        e.observe(p(30, 1, [sim], at: 1, path: sim), at: t0.addingTimeInterval(1), via: .sweep)
        let app = ProcessIdentity(pid: 32, startTimeMicroseconds: UInt64((t0.timeIntervalSince1970 + 2) * 1e6), parentPid: 31, name: "MyApp",
                                  executablePath: "/Users/dev/Library/Developer/CoreSimulator/Devices/ABC/data/Containers/Bundle/Application/X/MyApp.app/MyApp",
                                  arguments: ["MyApp"], seenAt: t0)
        e.observe(app, at: t0.addingTimeInterval(2), via: .processEvent)
        let unit = try #require(e.activeUnits.first)
        #expect(unit.kind == .simulator && !unit.certain)
        #expect(Set(unit.processes.map(\.pid)) == [30, 31, 32])
        e.exited(pid: 30, at: t0.addingTimeInterval(9), status: 0, exact: true)
        #expect(e.drainFinished().first?.endedAt == t0.addingTimeInterval(9))
    }

    @Test func previousSimilarRun() throws {
        func unit(_ id: String, _ args: [String], worktree: String = "/w/app", start: Double, end: Double?, kind: WorkUnitKind = .build) -> WorkUnit {
            let c = ParsedCommand(arguments: args, executablePath: nil, name: "")
            let root = p(1, 0, args, at: start)
            return WorkUnit(id: id, kind: kind, label: c.tool, command: args, commandShape: c.shape, worktree: worktree,
                            workingDirectory: worktree, root: root, processes: [root], startedAt: t0.addingTimeInterval(start),
                            endedAt: end.map { t0.addingTimeInterval($0) }, endExact: true, exitStatus: 0, certain: true,
                            detection: .processEvent, parentUnitID: nil)
        }
        let history = [
            unit("a", ["swift", "build", "-c", "release"], start: 0, end: 10),
            unit("b", ["swift", "build"], start: 20, end: 30),
            unit("c", ["swift", "build"], worktree: "/w/other", start: 40, end: 50),
            unit("d", ["swift", "test"], start: 60, end: 70, kind: .test),
            unit("e", ["swift", "build"], start: 100, end: nil),           // still running
        ]
        let now = unit("n", ["swift", "build"], start: 200, end: 210)
        #expect(WorkUnitHistory.previous(similarTo: now, in: history) == .init(unit: history[1], similarity: .sameCommand))
        let release = unit("r", ["swift", "build", "-c", "release", "-v"], start: 200, end: 210)
        // Different flags: same tool and first word, an estimate; the newest such run wins.
        #expect(WorkUnitHistory.previous(similarTo: release, in: history) == .init(unit: history[1], similarity: .sameTool))
        let elsewhere = unit("x", ["swift", "build"], worktree: "/w/none", start: 200, end: 210)
        #expect(WorkUnitHistory.previous(similarTo: elsewhere, in: history) == nil)
        let first = unit("f", ["swift", "build"], start: 5, end: 9)
        #expect(WorkUnitHistory.previous(similarTo: first, in: history) == nil)       // nothing ended before it began
    }
}

/// Starts `/bin/sh -c script` and returns its pid; the caller waits for it.
func spawnShell(_ script: String) throws -> pid_t {
    var pid: pid_t = 0
    let argv = CStringArray(["/bin/sh", "-c", script])
    let envp = CStringArray(["PATH=/usr/bin:/bin"])
    let r = posix_spawn(&pid, "/bin/sh", nil, nil, argv.pointers, envp.pointers)
    guard r == 0 else { throw CommandError("posix_spawn failed: \(r)") }
    return pid
}

func waitFor(_ pid: pid_t) -> Int32 {
    var status: Int32 = 0
    while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
    return status
}

@Suite(.serialized) struct KernelWatcherTests {
    @Test func catchesChildrenThatExitWithinMilliseconds() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let file = tmp.path + "/pids"
        let seen = Mutex<Set<Int32>>([])
        let exits = Mutex<Int>(0)
        let watcher = KernelProcessEventWatcher()
        watcher.setHandler { event in
            switch event {
            case .spawned(let p): seen.withLock { _ = $0.insert(p.pid) }
            case .exited: exits.withLock { $0 += 1 }
            case .exec: break
            }
        }
        // 300 children, each a shell that writes its own pid and exits at once.
        let root = try spawnShell("sleep 0.3; i=0; while [ $i -lt 300 ]; do /bin/sh -c 'echo $$ >> \(file)'; i=$((i+1)); done")
        watcher.watch(root)
        _ = waitFor(root)
        usleep(200_000)
        watcher.stop()
        let truth = Set(try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").compactMap { Int32($0) })
        #expect(truth.count == 300)
        let caught = truth.intersection(seen.withLock { $0 })
        print("WATCHER quick children caught: \(caught.count) of \(truth.count); exits reported: \(exits.withLock { $0 })")
        #expect(caught.count == truth.count)
    }

    @Test func trackerOpensAUnitFromAWatchedShellWithExactTimes() throws {
        let candidates: [String] = ["/Applications/Xcode.app/Contents/Developer/usr/bin/make", "/Library/Developer/CommandLineTools/usr/bin/make"]
        guard let make = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
        let tmp = try TempDir(); defer { tmp.cleanup() }
        try tmp.write("Makefile", "all:\n\t@i=0; while [ $$i -lt 50 ]; do /bin/sh -c 'echo $$$$ >> pids'; i=$$((i+1)); done\n")
        let tracker = WorkUnitTracker(worktreeFor: { _ in nil })
        let shell = try spawnShell("sleep 0.3; cd \(tmp.path) && \(make) -s")
        // The shell is a launcher: the tracker watches it as a sweep would.
        let identity = try #require(ProcessIdentityReader.read(shell))
        let counters = ProcessCounters(pid: shell, parentPid: identity.parentPid, responsiblePid: nil, uid: getuid(),
                                       startTimeMicroseconds: identity.startTimeMicroseconds, name: "sh", executablePath: "/bin/sh",
                                       arguments: ["/bin/sh", "-c", "…"], workingDirectory: tmp.path, cpuTimeNanoseconds: 0,
                                       footprintBytes: 0, diskBytesRead: 0, diskBytesWritten: 0, energyNanojoules: 0, wakeups: 0, threadCount: 1)
        var classifier = OwnerClassifier(bundleNames: NoBundleNames())
        tracker.ingest(ProcessSweep(processes: [counters], totalCount: 1, unreadableCount: 0, takenAtMicroseconds: 0),
                       classification: classifier.classify([counters]))
        let before = Date()
        _ = waitFor(shell)
        let after = Date()
        usleep(200_000)
        tracker.stop()
        let units = tracker.drainFinished()
        let unit = try #require(units.first { $0.label == "make" })
        let truth = Set(try String(contentsOfFile: tmp.path + "/pids", encoding: .utf8).split(separator: "\n").compactMap { Int32($0) })
        let members = Set(unit.processes.map(\.pid))
        print("TRACKER make unit: \(unit.processes.count) processes, \(truth.intersection(members).count) of \(truth.count) recipe shells, end exact: \(unit.endExact)")
        #expect(truth.isSubset(of: members))
        #expect(unit.detection == .processEvent && unit.endExact && unit.exitStatus == 0)
        #expect(unit.startedAt >= before.addingTimeInterval(-1) && (unit.endedAt ?? .distantFuture) <= after.addingTimeInterval(0.1))
        #expect(units.filter { $0.label == "make" }.count == 1)
    }
}

@Suite struct DerivedDataTests {
    @Test func foldersMapToTheWorktreeThatHoldsTheirWorkspace() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let root = tmp.path + "/DerivedData"
        func folder(_ name: String, workspace: String?) throws {
            try FileManager.default.createDirectory(atPath: root + "/" + name + "/Build", withIntermediateDirectories: true)
            if let workspace {
                let plist = try PropertyListSerialization.data(fromPropertyList: ["WorkspacePath": workspace, "LastAccessedDate": Date()],
                                                               format: .xml, options: 0)
                try plist.write(to: URL(fileURLWithPath: root + "/" + name + "/info.plist"))
            }
            try tmp.write("DerivedData/\(name)/Build/out.o", String(repeating: "o", count: 40_000))
        }
        try FileManager.default.createDirectory(atPath: tmp.path + "/w/app/App.xcodeproj", withIntermediateDirectories: true)
        try folder("App-abc", workspace: tmp.path + "/w/app/App.xcodeproj")
        try folder("Pkg-def", workspace: tmp.path + "/w/app")
        try folder("Other-ghi", workspace: "/elsewhere/Other.xcworkspace")
        try folder("Unsaved_Xcode_Document-xyz", workspace: nil)
        let found = DerivedData.folders(in: root)
        #expect(found.map { ($0.path as NSString).lastPathComponent } == ["App-abc", "Other-ghi", "Pkg-def"])

        var worktrees = [ActivityMapperTests().worktree(Paths.real(tmp.path + "/w/app")), ActivityMapperTests().worktree("/w/none")]
        let sizes = WorktreeSizeCache()
        for f in found { try sizes.measureNow(f.path) }
        DerivedData.attach(found, to: &worktrees, sizes: sizes)
        #expect(worktrees[0].derivedData.map { ($0 as NSString).lastPathComponent }.sorted() == ["App-abc", "Pkg-def"])
        let expected = try found.filter { !$0.path.hasSuffix("Other-ghi") }.reduce(UInt64(0)) { $0 + (try DiskUsageCalculator.measure($1.path)).allocatedBytes }
        #expect(worktrees[0].derivedDataSize == .measured(expected))
        #expect(worktrees[1].derivedData.isEmpty && worktrees[1].derivedDataSize == .measured(0))
        // The worktree's own size is untouched: DerivedData is reported beside it.
        #expect(worktrees[0].size == .unavailable(""))
    }
}
