import Foundation
import Testing
@testable import SightglassEngine

/// Builds process fixtures tersely.
func proc(_ pid: Int32, parent: Int32 = 1, responsible: Int32? = nil, uid: UInt32 = 501, start: UInt64 = 1_000,
          name: String, path: String? = nil, args: [String]? = nil, cwd: String? = nil,
          cpu: UInt64 = 0, mem: UInt64 = 0, read: UInt64 = 0, written: UInt64 = 0,
          energy: UInt64 = 0, wakeups: UInt64 = 0, threads: Int = 1) -> ProcessCounters {
    ProcessCounters(pid: pid, parentPid: parent, responsiblePid: responsible, uid: uid, startTimeMicroseconds: start,
                    name: name, executablePath: path, arguments: args, workingDirectory: cwd,
                    cpuTimeNanoseconds: cpu, footprintBytes: mem, diskBytesRead: read, diskBytesWritten: written,
                    energyNanojoules: energy, wakeups: wakeups, threadCount: threads)
}

struct FakeBundleNames: BundleNameResolving {
    var names: [String: String] = [:]
    var identifiers: [String: String] = [:]
    func displayName(forBundleAt path: String) -> String? { names[path] }
    func identifier(forBundleAt path: String) -> String? { identifiers[path] }
}

@Suite struct OwnerClassifierTests {
    var classifier = OwnerClassifier(bundleNames: FakeBundleNames(names: ["/Applications/Google Chrome.app": "Google Chrome"]))

    @Test mutating func dockerHelpersBelongToTheRuntime() {
        let ps = [
            proc(100, name: "com.docker.backend", path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend"),
            proc(101, parent: 100, name: "com.docker.build", path: "/Applications/Docker.app/Contents/Resources/bin/com.docker.build"),
            proc(102, responsible: 100, name: "com.apple.Virtualization.VirtualMachine",
                 path: "/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine"),
        ]
        let c = classifier.classify(ps)
        for pid in [Int32(100), 101, 102] {
            #expect(c.owners[pid]?.id.kind == .containerRuntime)
            #expect(c.owners[pid]?.name == "Docker")
        }
    }

    @Test mutating func modelServerStartedFromATerminal() {
        let ps = [
            proc(10, name: "Terminal", path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
            proc(11, parent: 10, responsible: 10, name: "zsh", path: "/bin/zsh"),
            proc(12, parent: 11, responsible: 10, name: "ollama", path: "/usr/local/bin/ollama", args: ["ollama", "serve"]),
        ]
        let c = classifier.classify(ps)
        #expect(c.owners[12]?.id.kind == .modelServer)
        #expect(c.owners[12]?.name == "Ollama")
        #expect(c.owners[11]?.id.kind == .app)
        #expect(c.owners[11]?.name == "Terminal")
    }

    @Test mutating func agentAndItsChildrenAreOneOwnerNotTheTerminal() {
        let ps = [
            proc(10, name: "Terminal", path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
            proc(11, parent: 10, responsible: 10, name: "zsh", path: "/bin/zsh"),
            proc(20, parent: 11, responsible: 10, name: "claude", path: "/Users/me/.local/share/claude/versions/2.1.0", args: ["claude"]),
            proc(21, parent: 20, responsible: 10, name: "node", path: "/opt/homebrew/bin/node", args: ["node", "server.js"]),
            proc(22, parent: 21, responsible: 10, name: "git", path: "/usr/bin/git"),
            proc(30, parent: 11, responsible: 10, name: "claude", path: "/Users/me/.local/share/claude/versions/2.1.0", args: ["claude", "--resume"]),
        ]
        let c = classifier.classify(ps)
        for pid in [Int32(20), 21, 22, 30] {
            #expect(c.owners[pid]?.id.kind == .agentSession)
            #expect(c.owners[pid]?.name == "Claude Code")
        }
        #expect(c.owners[11]?.name == "Terminal")
        let agent = try! #require(c.owners[20])
        #expect(c.sessionRoots[agent.id]?.sorted() == [20, 30])
    }

    @Test mutating func embeddedToolReExecIsPartOfTheSessionNotANewOne() throws {
        let binary = "/Users/me/Library/Application Support/Claude/claude-code/2.1.0/abc/claude.app/Contents/MacOS/claude"
        let ps = [
            proc(5, name: "Claude", path: "/Applications/Claude.app/Contents/MacOS/Claude"),
            proc(6, parent: 5, name: "disclaimer", path: "/Applications/Claude.app/Contents/Helpers/disclaimer"),
            proc(20, parent: 6, responsible: 20, name: "claude", path: binary, args: [binary, "--output-format", "stream-json"]),
            proc(21, parent: 20, responsible: 20, name: "claude", path: binary, args: ["ugrep", "-n"]),
        ]
        let c = classifier.classify(ps)
        #expect(c.owners[21]?.name == "Claude Code")
        #expect(c.owners[6]?.name == "Claude")
        let agent = try #require(c.owners[20])
        #expect(c.sessionRoots[agent.id] == [20])
    }

    /// `exec claude` in a shell keeps the pid and start time; the owner must follow the new program.
    @Test mutating func execIsReclassified() {
        let shell = proc(400, name: "zsh", path: "/bin/zsh", args: ["-zsh"])
        #expect(classifier.classify([shell]).owners[400]?.id.kind != .agentSession)
        var agent = shell
        agent.name = "claude"
        agent.executablePath = "/Users/me/.local/share/claude/versions/2.1.0"
        agent.arguments = ["claude"]
        #expect(classifier.classify([agent]).owners[400]?.name == "Claude Code")
    }

    /// Safari's cache extension alive while Safari is closed must not show Safari as open.
    @Test func extensionsOfClosedAppsAreNotShownAsTheApp() {
        var c = OwnerClassifier(bundleNames: FakeBundleNames(
            names: ["/Applications/Safari.app": "Safari", "/Applications/Figma.app": "Figma"],
            identifiers: ["/Applications/Safari.app": "com.apple.Safari", "/Applications/Figma.app": "com.figma.Desktop"]))
        let ps = [
            proc(70, name: "CacheDeleteExtension", path: "/Applications/Safari.app/Contents/PlugIns/CacheDeleteExtension.appex/Contents/MacOS/CacheDeleteExtension"),
            proc(71, name: "figma_agent", path: "/Applications/Figma.app/Contents/Library/LoginItems/figma_agent.app/Contents/MacOS/figma_agent"),
        ]
        let owners = c.classify(ps).owners
        #expect(owners[70]?.name == "macOS")
        // Labelled as an extension of its own kind, never as the app (audit D6).
        #expect(owners[71]?.name == "Figma (extension)")
        #expect(owners[71]?.id.kind == .appExtension)
        #expect(owners.values.allSatisfy { $0.id.kind != .app })
    }

    @Test func extensionsFoldIntoTheirAppWhileItRuns() {
        var c = OwnerClassifier(bundleNames: FakeBundleNames(names: ["/Applications/Safari.app": "Safari"],
                                                             identifiers: ["/Applications/Safari.app": "com.apple.Safari"]))
        let ps = [
            proc(69, name: "Safari", path: "/Applications/Safari.app/Contents/MacOS/Safari"),
            proc(70, name: "CacheDeleteExtension", path: "/Applications/Safari.app/Contents/PlugIns/CacheDeleteExtension.appex/Contents/MacOS/CacheDeleteExtension"),
        ]
        let owners = c.classify(ps).owners
        #expect(owners[69]?.name == "Safari")
        #expect(owners[70]?.name == "Safari")
    }

    @Test mutating func helpersFoldIntoTheirApp() {
        let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        let helper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        let ps = [
            proc(40, name: "Google Chrome", path: chrome),
            proc(41, parent: 40, responsible: 40, name: "Google Chrome Helper (Renderer)", path: helper),
            proc(42, parent: 1, responsible: 40, name: "com.apple.WebKit.Networking",
                 path: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking"),
        ]
        let c = classifier.classify(ps)
        for pid in [Int32(40), 41, 42] {
            #expect(c.owners[pid]?.id == OwnerID(kind: .app, key: "/Applications/Google Chrome.app"))
            #expect(c.owners[pid]?.name == "Google Chrome")
        }
    }

    @Test mutating func helperWithoutResponsiblePidStillFoldsByBundlePath() {
        let helper = "/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        let main = proc(40, name: "Google Chrome", path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        let c = classifier.classify([main, proc(41, name: "Google Chrome Helper", path: helper)])
        #expect(c.owners[41]?.id.key == "/Applications/Google Chrome.app")
    }

    @Test mutating func modelServerStartedByAnAgentIsAModelServer() {
        let ps = [
            proc(20, name: "claude", path: "/Users/me/.local/bin/claude", args: ["claude"]),
            proc(21, parent: 20, name: "ollama", path: "/opt/homebrew/bin/ollama", args: ["ollama", "serve"]),
            proc(22, parent: 21, name: "ollama_llama_server", path: "/opt/homebrew/lib/ollama/ollama_llama_server"),
        ]
        let c = classifier.classify(ps)
        #expect(c.owners[21]?.id.kind == .modelServer)
        #expect(c.owners[22]?.id.kind == .modelServer)
        #expect(c.owners[20]?.id.kind == .agentSession)
    }

    @Test mutating func systemDaemonsAndBareTools() {
        let ps = [
            proc(50, name: "cfprefsd", path: "/usr/sbin/cfprefsd"),
            proc(51, name: "mdworker_shared", path: "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/mdworker_shared"),
            proc(52, name: "nginx", path: "/opt/homebrew/Cellar/nginx/1.27/bin/nginx"),
            proc(53, name: "mystery", path: nil),
        ]
        let c = classifier.classify(ps)
        #expect(c.owners[50]?.id == OwnerID(kind: .system, key: "system"))
        #expect(c.owners[50]?.name == "macOS")
        #expect(c.owners[51]?.id.kind == .system)
        #expect(c.owners[52]?.id.kind == .process)
        #expect(c.owners[52]?.name == "nginx")
        #expect(c.owners[53]?.id.kind == .process)
        #expect(c.owners.count == ps.count)
    }

    @Test mutating func everyProcessGetsExactlyOneOwnerEvenWithCycles() {
        // A corrupt parent chain must not hang or drop a process.
        let ps = [proc(60, parent: 61, name: "a", path: "/tmp/a"), proc(61, parent: 60, name: "b", path: "/tmp/b")]
        let c = classifier.classify(ps)
        #expect(c.owners.count == 2)
    }

    @Test mutating func bundleNameFallsBackToTheFolderName() {
        let c = classifier.classify([proc(70, name: "Foo", path: "/Applications/Foo Bar.app/Contents/MacOS/Foo")])
        #expect(OwnerClassifier.isMainExecutable("/Applications/Foo Bar.app/Contents/MacOS/Foo", of: "/Applications/Foo Bar.app"))
        #expect(!OwnerClassifier.isMainExecutable("/Applications/Foo Bar.app/Contents/MacOS/Helper.app/Contents/MacOS/H", of: "/Applications/Foo Bar.app"))
        #expect(c.owners[70]?.name == "Foo Bar")
    }
}

@Suite struct OwnerAggregatorTests {
    func aggregator() -> OwnerAggregator {
        OwnerAggregator(classifier: OwnerClassifier(bundleNames: FakeBundleNames()),
                        worktrees: WorktreeResolver(files: FakeFiles()))
    }
    func sweep(_ ps: [ProcessCounters], at micros: UInt64, total: Int? = nil, unreadable: Int = 0) -> ProcessSweep {
        ProcessSweep(processes: ps, totalCount: total ?? ps.count + unreadable, unreadableCount: unreadable, takenAtMicroseconds: micros)
    }
    let t0 = MonotonicTime(nanoseconds: 10_000_000_000)
    var t2: MonotonicTime { t0.advanced(bySeconds: 2) }
    let app = "/Applications/Foo.app/Contents/MacOS/Foo"

    @Test func firstSweepHasNoRates() {
        var a = aggregator()
        let r = a.aggregate(sweep: sweep([proc(1_000, name: "Foo", path: app, cpu: 5_000_000_000, mem: 100)], at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        #expect(r == nil)
    }

    @Test func cpuIsCpuTimeOverElapsedTime() throws {
        var a = aggregator()
        _ = a.aggregate(sweep: sweep([proc(1_000, name: "Foo", path: app, cpu: 5_000_000_000, mem: 100, read: 1_000, written: 0, energy: 0, wakeups: 10)], at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        let result = a.aggregate(sweep: sweep([proc(1_000, name: "Foo", path: app, cpu: 6_000_000_000, mem: 300, read: 5_000, written: 2_000, energy: 4_000_000_000, wakeups: 30)], at: 7_000_000), at: t2, systemBusyCores: .measured(1.0))
        let r = try #require(result)
        let foo = try #require(r.owners.first)
        #expect(r.owners.count == 1)
        #expect(foo.cpu == .measured(0.5))
        #expect(foo.memoryBytes == 300)
        #expect(foo.diskReadBytesPerSecond == .measured(2_000))
        #expect(foo.diskWriteBytesPerSecond == .measured(1_000))
        #expect(foo.energyWatts == .measured(2.0))
        #expect(foo.wakeupsPerSecond == .measured(10))
        #expect(r.elapsedSeconds == 2)
        #expect(r.attributedCPUFraction == .measured(0.5))
    }

    @Test func reusedPidDoesNotInventUsage() throws {
        var a = aggregator()
        _ = a.aggregate(sweep: sweep([proc(1_000, start: 1_000, name: "Foo", path: app, cpu: 90_000_000_000)], at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        // Same pid, new process that started inside the interval with a small counter.
        let result = a.aggregate(sweep: sweep([proc(1_000, start: 6_000_000, name: "Foo", path: app, cpu: 200_000_000)], at: 7_000_000), at: t2, systemBusyCores: .unavailable(""))
        let r = try #require(result)
        #expect(r.owners[0].cpu == .measured(0.1))
    }

    @Test func processThatStartedInsideTheIntervalCountsAllItsCpu() throws {
        var a = aggregator()
        _ = a.aggregate(sweep: sweep([proc(1_000, name: "Foo", path: app, cpu: 0)], at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        let ps = [proc(1_000, name: "Foo", path: app, cpu: 0),
                  proc(1_001, parent: 1_000, responsible: 1_000, start: 6_500_000, name: "Foo Helper", path: app, cpu: 400_000_000)]
        let result = a.aggregate(sweep: sweep(ps, at: 7_000_000), at: t2, systemBusyCores: .unavailable(""))
        let r = try #require(result)
        #expect(r.owners.count == 1)
        #expect(r.owners[0].cpu == .measured(0.2))
        #expect(r.owners[0].processCount == 2)
    }

    @Test func processFirstSeenLateHasMemoryAndUnknownCpu() throws {
        var a = aggregator()
        _ = a.aggregate(sweep: sweep([proc(1_000, name: "Foo", path: app)], at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        // Started long before the previous sweep but was not readable then.
        let ps = [proc(1_000, name: "Foo", path: app), proc(2_000, start: 1_000, name: "Old", path: "/opt/old", cpu: 77_000_000_000, mem: 50)]
        let result = a.aggregate(sweep: sweep(ps, at: 7_000_000), at: t2, systemBusyCores: .unavailable(""))
        let r = try #require(result)
        let old = try #require(r.owners.first { $0.owner.name == "old" })
        #expect(!old.cpu.isAvailable)   // no baseline: unknown, not zero
        #expect(old.memoryBytes == 50)
    }

    @Test func ownersSumToTheProcessesNothingCountedTwice() throws {
        var a = aggregator()
        let before = [proc(1, name: "Foo", path: app, cpu: 0, mem: 10), proc(2, parent: 1, responsible: 1, name: "Helper", path: app, cpu: 0, mem: 20),
                      proc(3, name: "claude", path: "/usr/local/bin/claude", args: ["claude"], cpu: 0, mem: 30), proc(4, parent: 3, name: "node", path: "/usr/bin/node", cpu: 0, mem: 40)]
        var after = before
        for i in after.indices { after[i].cpuTimeNanoseconds = UInt64(i + 1) * 100_000_000 }
        _ = a.aggregate(sweep: sweep(before, at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        let result = a.aggregate(sweep: sweep(after, at: 7_000_000, unreadable: 3), at: t2, systemBusyCores: .unavailable(""))
        let r = try #require(result)
        #expect(r.owners.count == 2)
        let cpu = r.owners.compactMap(\.cpu.value).reduce(0, +)
        #expect(abs(cpu - 0.5) < 1e-9)   // (0.1 + 0.2 + 0.3 + 0.4) s over 2 s
        #expect(r.owners.map(\.memoryBytes).reduce(0, +) == 100)
        #expect(r.owners.map(\.processCount).reduce(0, +) == 4)
        #expect(r.unreadableProcessCount == 3)
        #expect(r.totalProcessCount == 7)
        #expect(!r.attributedCPUFraction.isAvailable)
        let agent = try #require(r.owners.first { $0.owner.id.kind == .agentSession })
        #expect(agent.sessionCount == 1)
        #expect(agent.processCount == 2)
    }

    @Test func ownersAreSortedByCpuThenMemory() throws {
        var a = aggregator()
        let before = [proc(1, name: "A", path: "/opt/a", mem: 900), proc(2, name: "B", path: "/opt/b", mem: 10), proc(3, name: "C", path: "/opt/c", mem: 500)]
        var after = before
        after[1].cpuTimeNanoseconds = 1_000_000_000
        _ = a.aggregate(sweep: sweep(before, at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        let result = a.aggregate(sweep: sweep(after, at: 7_000_000), at: t2, systemBusyCores: .unavailable(""))
        let r = try #require(result)
        #expect(r.owners.map(\.owner.name) == ["b", "a", "c"])
    }

    @Test func zeroElapsedGivesNoAttribution() {
        var a = aggregator()
        let ps = [proc(1, name: "A", path: "/opt/a")]
        _ = a.aggregate(sweep: sweep(ps, at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        #expect(a.aggregate(sweep: sweep(ps, at: 5_000_000), at: t0, systemBusyCores: .unavailable("")) == nil)
    }

    @Test func worktreeOverlayHasARemainderAndNeverAddsOwners() throws {
        var files = FakeFiles()
        files.directories = ["/Users/me/code/api/.git"]
        files.contents["/Users/me/code/api/.git/HEAD"] = "ref: refs/heads/feat-search\n"
        var a = OwnerAggregator(classifier: OwnerClassifier(bundleNames: FakeBundleNames()), worktrees: WorktreeResolver(files: files))
        let before = [proc(1, name: "node", path: "/usr/bin/node", cwd: "/Users/me/code/api/src", mem: 100),
                      proc(2, name: "vim", path: "/usr/bin/vim", cwd: "/Users/me", mem: 7),
                      proc(3, name: "nocwd", path: "/opt/x", mem: 5)]
        var after = before
        after[0].cpuTimeNanoseconds = 1_000_000_000
        _ = a.aggregate(sweep: sweep(before, at: 5_000_000), at: t0, systemBusyCores: .unavailable(""))
        let result = a.aggregate(sweep: sweep(after, at: 7_000_000), at: t2, systemBusyCores: .unavailable(""))
        let r = try #require(result)
        #expect(r.worktrees.count == 2)
        let api = try #require(r.worktrees.first { $0.path == "/Users/me/code/api" })
        #expect(api.repository == "api")
        #expect(api.branch == "feat-search")
        #expect(api.cpu == .measured(0.5))
        #expect(api.memoryBytes == 100)
        #expect(api.processCount == 1)
        let rest = try #require(r.worktrees.first { $0.path == nil })
        #expect(rest.processCount == 2)
        #expect(rest.memoryBytes == 12)
    }
}

struct FakeFiles: FileProbing {
    var directories: Set<String> = []
    var contents: [String: String] = [:]
    func kind(atPath path: String) -> FileKind? {
        if directories.contains(path) { return .directory }
        if contents[path] != nil { return .file }
        return nil
    }
    func text(atPath path: String) -> String? { contents[path] }
}

final class CountingFiles: FileProbing, @unchecked Sendable {
    // Test-only: mutated from one thread.
    var inner = FakeFiles()
    var calls = 0
    func kind(atPath path: String) -> FileKind? { calls += 1; return inner.kind(atPath: path) }
    func text(atPath path: String) -> String? { inner.text(atPath: path) }
}

@Suite struct WorktreeResolverTests {
    @Test func directoryInsideARepositoryResolvesToItsRoot() {
        var files = FakeFiles()
        files.directories = ["/Users/me/code/api/.git"]
        files.contents["/Users/me/code/api/.git/HEAD"] = "ref: refs/heads/main\n"
        var r = WorktreeResolver(files: files)
        let w = r.worktree(for: "/Users/me/code/api/src/lib")
        #expect(w == WorktreeRef(path: "/Users/me/code/api", repository: "api", branch: "main", isLinked: false))
        #expect(r.worktree(for: "/Users/me/code/api") == w)
    }

    @Test func linkedWorktreeUsesTheMainRepositoryName() {
        var files = FakeFiles()
        files.contents["/Users/me/wt/fix-login/.git"] = "gitdir: /Users/me/code/api/.git/worktrees/fix-login\n"
        files.contents["/Users/me/code/api/.git/worktrees/fix-login/HEAD"] = "ref: refs/heads/fix-login\n"
        files.contents["/Users/me/code/api/.git/worktrees/fix-login/commondir"] = "../..\n"
        var r = WorktreeResolver(files: files)
        #expect(r.worktree(for: "/Users/me/wt/fix-login/app") ==
                WorktreeRef(path: "/Users/me/wt/fix-login", repository: "api", branch: "fix-login", isLinked: true))
    }

    @Test func detachedHeadShowsAShortHash() {
        var files = FakeFiles()
        files.directories = ["/r/.git"]
        files.contents["/r/.git/HEAD"] = "0123456789abcdef0123456789abcdef01234567\n"
        var r = WorktreeResolver(files: files)
        #expect(r.worktree(for: "/r")?.branch == "0123456")
    }

    @Test func nonRepositoriesResolveToNil() {
        var r = WorktreeResolver(files: FakeFiles())
        #expect(r.worktree(for: "/") == nil)
        #expect(r.worktree(for: "/Users/me/Documents") == nil)
        #expect(r.worktree(for: "") == nil)
        #expect(r.worktree(for: "relative/path") == nil)
    }

    @Test func lookupsAreCached() {
        let files = CountingFiles()
        files.inner.directories = ["/a/b/.git"]
        files.inner.contents["/a/b/.git/HEAD"] = "ref: refs/heads/main\n"
        var r = WorktreeResolver(files: files)
        _ = r.worktree(for: "/a/b/c/d")
        let after = files.calls
        #expect(after > 0)
        _ = r.worktree(for: "/a/b/c/d")
        _ = r.worktree(for: "/a/b/c")
        #expect(files.calls == after)
    }
}

@Suite struct TopNTests {
    func usage(_ name: String, cpu: Double, mem: UInt64) -> OwnerUsage {
        var u = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: name), name: name))
        u.cpu = .measured(cpu); u.memoryBytes = mem; u.processCount = 1
        return u
    }

    @Test func restIsSummedAsOther() throws {
        let owners = [usage("a", cpu: 0.5, mem: 10), usage("b", cpu: 0.4, mem: 20), usage("c", cpu: 0.3, mem: 30),
                      usage("d", cpu: 0.2, mem: 40), usage("e", cpu: 0.1, mem: 50)]
        let r = TopN.top(owners, count: 3)
        #expect(r.top.map(\.owner.name) == ["a", "b", "c"])
        let other = try #require(r.other)
        #expect(abs(other.cpu.value! - 0.3) < 1e-9)
        #expect(other.memoryBytes == 90)
        #expect(other.processCount == 2)
        #expect(other.owner.id == OwnerID(kind: .other, key: "other"))
    }

    @Test func noOtherWhenEverythingFits() {
        let r = TopN.top([usage("a", cpu: 0.5, mem: 10)], count: 3)
        #expect(r.top.count == 1)
        #expect(r.other == nil)
    }
}

@Suite struct BandedRankingTests {
    @Test func ordersByValue() {
        var r = BandedRanking<String>(floor: 0.02)
        #expect(r.order([("a", 0.1), ("b", 1.2), ("c", 0.4)]) == ["b", "c", "a"])
    }

    /// Neither a key listed twice nor a zero value with no floor may stop the app.
    @Test func aRepeatedKeyAndAZeroWithNoFloorAreOrdered() {
        var r = BandedRanking<String>(floor: 0.02)
        #expect(r.order([("a", 0.1), ("b", 1.2), ("a", 0.1)]) == ["b", "a", "a"])
        #expect(r.order([("a", 0.1), ("b", 1.2), ("a", 0.1)]) == ["b", "a", "a"])
        var bare = BandedRanking<String>(floor: 0)
        #expect(bare.order([("idle", 0), ("busy", 1.2)]) == ["busy", "idle"])
        #expect(bare.order([("idle", 0), ("busy", 1.2)]) == ["busy", "idle"])
    }

    @Test func smallChangesKeepTheOrder() {
        var r = BandedRanking<String>(floor: 0.02)
        _ = r.order([("a", 1.00), ("b", 0.95)])
        // b edges past a by 4%: not enough to swap rows.
        #expect(r.order([("a", 0.97), ("b", 1.01)]) == ["a", "b"])
    }

    @Test func clearChangesReorderAtOnce() {
        var r = BandedRanking<String>(floor: 0.02)
        _ = r.order([("System", 0.06), ("Docker", 0.12), ("Claude Code", 0.13)])
        // The order the owner saw upside down: System 6%, Docker 12%, Claude Code 13%.
        let order = r.order([("System", 0.06), ("Docker", 0.12), ("Claude Code", 0.13)])
        #expect(order.last == "System")
        let flipped = r.order([("System", 0.9), ("Docker", 0.12), ("Claude Code", 0.13)])
        #expect(flipped.first == "System")
    }

    @Test func newAndRemovedRows() {
        var r = BandedRanking<String>(floor: 0.02)
        _ = r.order([("a", 1), ("b", 0.5)])
        #expect(r.order([("b", 0.5), ("c", 0.7)]) == ["c", "b"])
    }

    /// Random walks, fixed seed: whatever happened before, a row is never shown above one
    /// more than 1.5 bands larger (about 1.3× near each other on the default scale).
    @Test func neverUpsideDownByMoreThanABandAndAHalf() {
        var rng = UInt64(0x5EED)
        func next() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double(rng >> 11) / Double(1 << 53)
        }
        var r = BandedRanking<Int>(floor: 0.02)
        var values = (0..<12).map { _ in next() * 2 }
        for _ in 0..<5_000 {
            for i in values.indices {
                values[i] = max(0, values[i] * (0.8 + next() * 0.4) + (next() - 0.5) * 0.05)
                if next() < 0.02 { values[i] = next() * 3 }
            }
            let order = r.order(values.enumerated().map { ($0.offset, $0.element) })
            for (i, upper) in order.enumerated() {
                for lower in order[(i + 1)...] {
                    let gap = (r.scaled(values[lower]) - r.scaled(values[upper])) / r.width
                    #expect(gap < 1.5, "\(values[upper]) above \(values[lower])")
                }
            }
        }
    }

    @Test func jitterDoesNotReshuffle() {
        var r = BandedRanking<Int>(floor: 0.02)
        let base = [2.0, 1.0, 0.5, 0.25, 0.12]
        let first = r.order(base.enumerated().map { ($0.offset, $0.element) })
        var rng = UInt64(7)
        for _ in 0..<200 {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let wobble = 1 + (Double(rng >> 11) / Double(1 << 53) - 0.5) * 0.04   // ±2%
            #expect(r.order(base.enumerated().map { ($0.offset, $0.element * wobble) }) == first)
        }
    }
}

@Suite struct RemainderTests {
    func usage(_ cpu: Double, _ mem: UInt64, _ watts: Double) -> OwnerUsage {
        var u = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: "\(cpu)-\(mem)"), name: "x"))
        u.cpu = .measured(cpu); u.memoryBytes = mem; u.energyWatts = .measured(watts)
        return u
    }

    @Test func rowsPlusRemainderEqualTheTotals() throws {
        let owners = [usage(1.2, 4 << 30, 4.4), usage(0.7, 2 << 30, 1.5), usage(0.2, 1 << 30, 0.02)]
        let r = Remainder.compute(owners: owners, busyCores: .measured(6.4), memoryUsed: .measured(14 << 30), systemPower: .measured(14.8))
        let cpu = try #require(r.cpu.value), mem = try #require(r.memoryBytes.value), watts = try #require(r.energyWatts.value)
        #expect(abs(cpu + 2.1 - 6.4) < 1e-9)
        #expect(mem + (7 << 30) == 14 << 30)
        #expect(abs(watts + 5.92 - 14.8) < 1e-9)
        #expect(r.cpu.isEstimated && r.memoryBytes.isEstimated && r.energyWatts.isEstimated)
    }

    @Test func unknownTotalsGiveUnavailableNotZero() {
        let r = Remainder.compute(owners: [usage(1, 1, 1)], busyCores: .unavailable("a"), memoryUsed: .unavailable("b"), systemPower: .unavailable("c"))
        #expect(!r.cpu.isAvailable && !r.memoryBytes.isAvailable && !r.energyWatts.isAvailable)
    }

    @Test func rowsAboveTheTotalAreHandledHonestly() {
        let r = Remainder.compute(owners: [usage(2.05, 9 << 30, 3)], busyCores: .measured(2.0), memoryUsed: .measured(8 << 30), systemPower: .measured(2))
        #expect(r.cpu == .estimated(0))              // jitter between two reads of the same window
        #expect(!r.memoryBytes.isAvailable)          // shared memory counted twice: no false number
        #expect(r.energyWatts == .estimated(0))
    }

    /// Random owners and totals, fixed seed: whenever the totals cover the rows, rows plus
    /// remainder equal the total exactly.
    @Test func invariantHoldsForRandomInputs() throws {
        var state = UInt64(99)
        func next() -> Double { state = state &* 6364136223846793005 &+ 1442695040888963407; return Double(state >> 11) / Double(1 << 53) }
        for _ in 0..<1_000 {
            let owners = (0..<Int(next() * 40)).map { _ in usage(next() * 2, UInt64(next() * 2e9), next() * 3) }
            let rows = owners.compactMap(\.cpu.value).reduce(0, +)
            let busy = rows + next() * 4
            let r = Remainder.compute(owners: owners, busyCores: .measured(busy), memoryUsed: .unavailable(""), systemPower: .unavailable(""))
            #expect(abs(try #require(r.cpu.value) + rows - busy) < 1e-9)
        }
    }
}

@Suite struct DiskIOCalculatorTests {
    @Test func attachingADiskDoesNotFakeASpike() {
        let before: DiskIOSnapshot = [1: DiskIOCounters(bytesRead: 1_000, bytesWritten: 500)]
        let after: DiskIOSnapshot = [1: DiskIOCounters(bytesRead: 3_000, bytesWritten: 900),
                                     2: DiskIOCounters(bytesRead: 3_000_000_000, bytesWritten: 0)]   // new disk with history
        let r = DiskIOCalculator.rates(previous: before, current: after, elapsedSeconds: 1)
        #expect(r.read == .estimated(2_000))
        #expect(r.write == .estimated(400))
        // Next interval both disks have a baseline again: measured.
        let later: DiskIOSnapshot = [1: DiskIOCounters(bytesRead: 4_000, bytesWritten: 900),
                                     2: DiskIOCounters(bytesRead: 3_000_001_000, bytesWritten: 0)]
        #expect(DiskIOCalculator.rates(previous: after, current: later, elapsedSeconds: 2).read == .measured(1_000))
    }

    @Test func removingOrResettingADiskLeavesOnlyHonestRates() {
        let before: DiskIOSnapshot = [1: DiskIOCounters(bytesRead: 1_000, bytesWritten: 0), 2: DiskIOCounters(bytesRead: 9_000, bytesWritten: 0)]
        let removed = DiskIOCalculator.rates(previous: before, current: [1: DiskIOCounters(bytesRead: 2_000, bytesWritten: 0)], elapsedSeconds: 1)
        #expect(removed.read == .estimated(1_000))
        let reset = DiskIOCalculator.rates(previous: before, current: [2: DiskIOCounters(bytesRead: 10, bytesWritten: 0)], elapsedSeconds: 1)
        #expect(!reset.read.isAvailable)
    }

    @Test func firstSampleAndNoDisks() {
        #expect(!DiskIOCalculator.rates(previous: nil, current: [1: DiskIOCounters(bytesRead: 1, bytesWritten: 1)], elapsedSeconds: 1).read.isAvailable)
        #expect(!DiskIOCalculator.rates(previous: [:], current: [:], elapsedSeconds: 1).read.isAvailable)
    }
}


/// The remainder is not a second "system" row, and with the rows it never exceeds the busy
/// cores it was computed against.
@Suite struct RemainderNamingTests {
    @Test func nameIsNotSystem() {
        #expect(!Remainder.name.localizedCaseInsensitiveContains("system"))
        #expect(!Remainder.name.localizedCaseInsensitiveContains("macOS"))
    }

    @Test func rowsPlusRemainderNeverExceedBusyCores() {
        var rng = SplitMix64(seed: 77)
        for _ in 0..<300 {
            let busy = Double(rng.next() % 1_100) / 100
            let rows = (0..<Int(rng.next() % 12)).map { i -> OwnerUsage in
                var o = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: i == 0 ? .system : .app, key: "\(i)"), name: "\(i)"))
                o.cpu = .measured(Double(rng.next() % 300) / 100)
                return o
            }
            let r = Remainder.compute(owners: rows, busyCores: .measured(busy), memoryUsed: .unavailable(""), systemPower: .unavailable(""))
            let sum = rows.compactMap(\.cpu.value).reduce(0, +)
            let total = sum + (r.cpu.value ?? 0)
            #expect(total <= max(busy, sum) + 1e-9)
            if sum <= busy { #expect(abs(total - busy) < 1e-9) } else { #expect(r.cpu.value == 0) }
        }
    }
}
