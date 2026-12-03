import Darwin
import Foundation
import SightglassEngine
import Testing
@testable import SightglassDeveloper

@Suite struct AgentSessionTests {
    static let claude = "/Users/dev/.local/share/claude/versions/2.1.0/claude"

    /// A terminal running two Claude Code sessions (one with a dev server under it), a Codex session, and an editor.
    func sweeps(start: UInt64 = 1_000_000_000_000) -> (ProcessSweep, ProcessSweep) {
        func table(cpu: (UInt64, UInt64, UInt64, UInt64), energy: UInt64) -> [ProcessCounters] {
            [
                process(100, parent: 1, name: "zsh", path: "/bin/zsh", cwd: "/Users/dev"),
                process(200, parent: 100, name: "claude", path: Self.claude, args: ["claude"], cwd: "/Users/dev/shop",
                        cpuNs: cpu.0, footprint: 300_000_000, energyNj: energy, start: start),
                process(201, parent: 200, name: "node", path: "/usr/local/bin/node", args: ["node", "vite"], cwd: "/Users/dev/shop",
                        cpuNs: cpu.1, footprint: 100_000_000, start: start + 5_000_000),
                process(202, parent: 201, name: "esbuild", path: "/x/esbuild", cwd: "/Users/dev/shop", cpuNs: 0, footprint: 10_000_000,
                        start: start + 6_000_000),
                process(300, parent: 100, name: "claude", path: Self.claude, args: ["claude"], cwd: "/Users/dev/blog",
                        cpuNs: cpu.2, footprint: 250_000_000, start: start + 60_000_000),
                process(400, parent: 100, name: "codex", path: "/opt/homebrew/bin/codex", cwd: "/Users/dev/api",
                        cpuNs: cpu.3, footprint: 80_000_000, start: start + 120_000_000),
                process(500, parent: 1, name: "Code", path: "/Applications/Visual Studio Code.app/Contents/MacOS/Code", cwd: "/"),
            ]
        }
        let a = ProcessSweep(processes: table(cpu: (1_000_000_000, 500_000_000, 0, 10), energy: 1_000_000_000),
                             totalCount: 7, unreadableCount: 0, takenAtMicroseconds: start + 600_000_000)
        // Two seconds later: session 200 used 0.3 s + its child 0.1 s; session 300 0.01 s; codex 0.2 s.
        let b = ProcessSweep(processes: table(cpu: (1_300_000_000, 600_000_000, 10_000_000, 200_000_010), energy: 3_000_000_000),
                             totalCount: 7, unreadableCount: 0, takenAtMicroseconds: start + 602_000_000)
        return (a, b)
    }

    @Test func groupsEachSessionWithItsChildrenAndMeasuresIt() throws {
        let (a, b) = sweeps()
        var classifier = OwnerClassifier(bundleNames: NoBundleNames())
        let classification = classifier.classify(b.processes)
        var resolver = WorktreeResolver(files: NoFiles())
        let detector = AgentSessionDetector(claudeSessions: nil)
        let sessions = detector.sessions(in: ProcessWindow(previous: a, current: b, elapsedSeconds: 2),
                                         classification: classification, resolver: &resolver)
        #expect(sessions.map(\.pid) == [200, 300, 400])
        #expect(sessions.map(\.tool) == ["Claude Code", "Claude Code", "Codex"])

        let first = sessions[0]
        #expect(first.pids == [200, 201, 202])
        #expect(first.cpu == .measured(0.2))                 // (0.3 + 0.1) s / 2 s
        #expect(first.memoryBytes == 410_000_000)
        #expect(first.energyWatts == .measured(1.0))         // 2 J / 2 s
        #expect(first.elapsedSeconds == 602)     // the second sweep was taken 602 s after the start
        #expect(first.workingDirectory == "/Users/dev/shop")
        #expect(first.activity == .estimated(.working))
        #expect(first.activityBasis.contains("20.0% of a core"))

        #expect(sessions[1].pids == [300] && sessions[1].activity == .estimated(.waiting))
        #expect(sessions[2].cpu == .measured(0.1) && sessions[2].activity == .estimated(.working))
    }

    @Test func firstSampleHasNoRatesAndSaysWhy() {
        let (_, b) = sweeps()
        var classifier = OwnerClassifier(bundleNames: NoBundleNames())
        var resolver = WorktreeResolver(files: NoFiles())
        let sessions = AgentSessionDetector(claudeSessions: nil).sessions(
            in: ProcessWindow(previous: nil, current: b, elapsedSeconds: 0), classification: classifier.classify(b.processes),
            resolver: &resolver)
        #expect(sessions.count == 3)
        #expect(sessions.allSatisfy { !$0.cpu.isAvailable && !$0.energyWatts.isAvailable && !$0.activity.isAvailable })
    }

    @Test func noAgentsMeansNoSessions() {
        let sweep = ProcessSweep(processes: [process(1, parent: 0, name: "launchd")], totalCount: 1, unreadableCount: 0, takenAtMicroseconds: 0)
        var classifier = OwnerClassifier(bundleNames: NoBundleNames())
        var resolver = WorktreeResolver(files: NoFiles())
        #expect(AgentSessionDetector(claudeSessions: nil).sessions(
            in: ProcessWindow(previous: sweep, current: sweep, elapsedSeconds: 1), classification: classifier.classify(sweep.processes),
            resolver: &resolver).isEmpty)
    }

    @Test func claudeSessionFileWinsWhenItBelongsToTheSameProcess() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let files = ClaudeSessionFiles(directory: tmp.path)
        // 2026-11-28 17:53:43 UTC, as Claude Code writes it.
        let start: UInt64 = 1_795_888_423 * 1_000_000
        try tmp.write("200.json", #"{"pid":200,"procStart":"Sat Nov 28 17:53:43 2026","status":"busy","statusUpdatedAt":1795888500000,"cwd":"/x","secret":"not read"}"#)
        let status = try #require(files.status(for: 200, startMicroseconds: start))
        #expect(status.status == "busy" && status.updatedAt == Date(timeIntervalSince1970: 1_795_888_500))
        // A reused pid: the file was written by an earlier process.
        #expect(files.status(for: 200, startMicroseconds: start + 3_600_000_000) == nil)
        // A file that names another pid, and a missing file.
        try tmp.write("201.json", #"{"pid":999,"status":"busy"}"#)
        #expect(files.status(for: 201, startMicroseconds: start) == nil)
        #expect(files.status(for: 202, startMicroseconds: start) == nil)
        // Single-digit days are space-padded.
        #expect(ClaudeSessionFiles.parseProcStart("Mon Dec  7 01:02:03 2026", timeZone: TimeZone(identifier: "UTC") ?? .current) != nil)

        let detector = AgentSessionDetector(claudeSessions: files)
        let root = process(200, name: "claude", path: Self.claude, start: start)
        let window = ProcessWindow(previous: nil, current: ProcessSweep(processes: [root], totalCount: 1, unreadableCount: 0,
                                                                        takenAtMicroseconds: start), elapsedSeconds: 0)
        let (activity, basis) = detector.activity(tool: "claude-code", root: root, cpu: .unavailable("x"), window: window,
                                                  now: Date(timeIntervalSince1970: 1_795_888_510))
        #expect(activity == .estimated(.working))
        #expect(basis == "Claude Code's session file says \"busy\" (updated 10 s ago)")
        // The moment Claude Code changed its status is when the state began.
        let state = detector.inferred(tool: "claude-code", root: root, cpu: .unavailable("x"), window: window,
                                      now: Date(timeIntervalSince1970: 1_795_888_510))
        #expect(state.activity == .estimated(.working) && state.since == Date(timeIntervalSince1970: 1_795_888_500))
        // A status time after now is no moment a state can have begun; the status still counts.
        let early = detector.inferred(tool: "claude-code", root: root, cpu: .unavailable("x"), window: window,
                                      now: Date(timeIntervalSince1970: 1_795_888_490))
        #expect(early.activity == .estimated(.working) && early.since == nil)
        // A file without the time gives the status only.
        try tmp.write("200.json", #"{"pid":200,"procStart":"Sat Nov 28 17:53:43 2026","status":"waiting"}"#)
        let untimed = detector.inferred(tool: "claude-code", root: root, cpu: .unavailable("x"), window: window,
                                        now: Date(timeIntervalSince1970: 1_795_888_510))
        #expect(untimed.activity == .estimated(.waiting) && untimed.since == nil)
        // Inferred from CPU: no tool recorded when the state began.
        let other = detector.inferred(tool: "codex", root: root, cpu: .measured(0.5), window: window,
                                      now: Date(timeIntervalSince1970: 1_795_888_510))
        #expect(other.activity == .estimated(.working) && other.since == nil)
    }
}

struct NoBundleNames: BundleNameResolving {
    func displayName(forBundleAt path: String) -> String? { nil }
}

struct NoFiles: FileProbing {
    func kind(atPath path: String) -> FileKind? { nil }
    func text(atPath path: String) -> String? { nil }
}

/// A clock the test moves by hand.
final class ManualClock: EngineClock, @unchecked Sendable {
    private let lock = NSLock()
    private var t: UInt64 = 1_000_000_000
    func now() -> MonotonicTime { lock.withLock { MonotonicTime(nanoseconds: t) } }
    func advance(seconds: Double) { lock.withLock { t += UInt64(seconds * 1e9) } }
}

@Suite struct MonitorLifecycleTests {
    func emptyMonitor(processes: FakeProcessSource, runner: ScriptedRunner, home: String, interval: Duration = .milliseconds(20)) -> DeveloperMonitor {
        DeveloperMonitor(configuration: DeveloperConfiguration(interval: interval, measureSizes: false), processes: processes,
                         ports: NoPorts(), git: GitReader(executable: "/fake/git", runner: runner),
                         locator: ContainerRuntimeLocator(candidates: ContainerRuntimeLocator(home: home, environment: [:])
                            .candidates.filter { $0.path.hasPrefix(home) }),
                         detector: AgentSessionDetector(claudeSessions: nil))
    }

    @Test func nothingRunsUntilWatchedAndStopsWhenTheLastWatcherLeaves() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let processes = FakeProcessSource([ProcessSweep(processes: [], totalCount: 0, unreadableCount: 0, takenAtMicroseconds: 0)])
        let runner = ScriptedRunner { _ in CommandResult(status: 0, stdout: Data()) }
        let monitor = emptyMonitor(processes: processes, runner: runner, home: tmp.path)

        try await Task.sleep(for: .milliseconds(100))
        #expect(processes.calls == 0)
        #expect(await monitor.isPolling == false)

        var received = 0
        for await _ in await monitor.snapshots() {
            received += 1
            if received == 3 { break }
        }
        #expect(received == 3)
        // Leaving the loop ends the stream; polling stops shortly after.
        for _ in 0..<100 where await monitor.isPolling { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await monitor.isPolling == false)
        let callsAfterStop = processes.calls
        try await Task.sleep(for: .milliseconds(150))
        #expect(processes.calls == callsAfterStop)
    }

    @Test func withNothingPresentNoGitRunsAndNoSocketOpens() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let sweep = ProcessSweep(processes: [process(10, name: "zsh", path: "/bin/zsh", cwd: tmp.path)], totalCount: 1,
                                 unreadableCount: 0, takenAtMicroseconds: 0)
        let processes = FakeProcessSource([sweep])
        let runner = ScriptedRunner { _ in CommandResult(status: 0, stdout: Data()) }
        let monitor = emptyMonitor(processes: processes, runner: runner, home: tmp.path)
        let first = await monitor.poll()
        let second = await monitor.poll()
        #expect(first.worktrees.isEmpty && first.agents.isEmpty && first.runtimes.isEmpty && first.gitUnavailableReason == nil)
        #expect(second.windowSeconds != nil)
        #expect(runner.recorded.isEmpty)
    }

    @Test func withoutGitWorktreesSayWhy() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let monitor = DeveloperMonitor(configuration: DeveloperConfiguration(measureSizes: false),
                                       processes: FakeProcessSource([]), ports: NoPorts(), git: nil,
                                       locator: ContainerRuntimeLocator(candidates: []), detector: AgentSessionDetector(claudeSessions: nil))
        let snapshot = await monitor.poll()
        #expect(snapshot.worktrees.isEmpty)
        #expect(snapshot.gitUnavailableReason?.hasPrefix("git is not installed") == true)
    }

    @Test func runtimeAppearingIsFoundOnTheNextProbe() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let clock = ManualClock()
        let path = tmp.path + "/.orbstack/run/docker.sock"
        let monitor = DeveloperMonitor(
            configuration: DeveloperConfiguration(runtimeProbeInterval: .seconds(10), measureSizes: false),
            processes: FakeProcessSource([]), ports: NoPorts(), git: nil,
            locator: ContainerRuntimeLocator(candidates: [.init(kind: .orbStack, path: path)]),
            detector: AgentSessionDetector(claudeSessions: nil), clock: clock)
        #expect(await monitor.poll().runtimes.isEmpty)
        try FileManager.default.createDirectory(atPath: tmp.path + "/.orbstack/run", withIntermediateDirectories: true)
        let server = try MockSocketServer(path: path) { _, p in p.hasPrefix("/containers/json") ? .json("[]") : .json("{}") }
        defer { server.stop() }
        clock.advance(seconds: 1)
        #expect(await monitor.poll().runtimes.isEmpty)          // not probed again yet
        #expect(server.requests.isEmpty)
        clock.advance(seconds: 10)
        let found = await monitor.poll()
        #expect(found.runtimes.map(\.name) == ["OrbStack"])
        #expect(found.runtimes.first?.error == nil)
    }

    @Test func secondRuntimeIsDiscoveredWhileFirstStaysHealthyAndErrorsRespectProbeInterval() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let clock = ManualClock()
        let firstPath = tmp.path + "/orb.sock"
        let secondPath = tmp.path + "/colima.sock"
        let thirdPath = tmp.path + "/docker.sock"
        let firstServer = try MockSocketServer(path: firstPath) { _, p in p.hasPrefix("/containers/json") ? .json("[]") : .json("{}") }
        var firstStopped = false
        defer { if !firstStopped { firstServer.stop() } }

        let monitor = DeveloperMonitor(
            configuration: DeveloperConfiguration(runtimeProbeInterval: .seconds(10), measureSizes: false),
            processes: FakeProcessSource([]), ports: NoPorts(), git: nil,
            locator: ContainerRuntimeLocator(candidates: [
                .init(kind: .orbStack, path: firstPath),
                .init(kind: .colima, path: secondPath),
                .init(kind: .dockerDesktop, path: thirdPath),
            ]),
            detector: AgentSessionDetector(claudeSessions: nil),
            workUnits: nil,
            appleContainer: nil,
            clock: clock)

        let initial = await monitor.poll()
        #expect(initial.runtimes.map(\.name) == ["OrbStack"])
        #expect(initial.runtimes.first?.error == nil)

        // Start a second runtime while the first stays healthy: discovered on the next probe interval.
        let secondServer = try MockSocketServer(path: secondPath) { _, p in p.hasPrefix("/containers/json") ? .json("[]") : .json("{}") }
        defer { secondServer.stop() }
        clock.advance(seconds: 1)
        #expect(await monitor.poll().runtimes.map(\.name) == ["OrbStack"])
        #expect(secondServer.requests.isEmpty)
        clock.advance(seconds: 10)
        let both = await monitor.poll()
        #expect(both.runtimes.map(\.name) == ["OrbStack", "Colima"])
        #expect(both.runtimes.allSatisfy { $0.error == nil })

        // Stop the first runtime so it errors, and start a third; probing still waits for the probe interval.
        firstServer.stop()
        firstStopped = true
        let thirdServer = try MockSocketServer(path: thirdPath) { _, p in p.hasPrefix("/containers/json") ? .json("[]") : .json("{}") }
        defer { thirdServer.stop() }
        clock.advance(seconds: 1)
        let afterError = await monitor.poll()
        #expect(afterError.runtimes.first?.error != nil)
        clock.advance(seconds: 1)
        _ = await monitor.poll()
        #expect(thirdServer.requests.isEmpty)

        // Once the probe interval elapses, the stopped runtime is dropped and the third is found.
        clock.advance(seconds: 10)
        let recovered = await monitor.poll()
        #expect(recovered.runtimes.map(\.name) == ["Colima", "Docker Desktop"])
        #expect(recovered.runtimes.allSatisfy { $0.error == nil })
    }
}
