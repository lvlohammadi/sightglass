import Foundation
import SightglassEngine
import Testing
@testable import SightglassDeveloper

@Suite struct GitParserTests {
    @Test func statusWithUpstreamAndEveryEntryKind() {
        // Recorded from git 2.51 `status --porcelain=v2 --branch -z`, paths renamed.
        let output = [
            "# branch.oid 07a46eb1c0ffee00000000000000000000000000",
            "# branch.head feat/developer",
            "# branch.upstream origin/feat/developer",
            "# branch.ab +3 -1",
            "1 .M N... 100644 100644 100644 aaaa bbbb Package.swift",
            "1 M. N... 100644 100644 100644 aaaa bbbb Sources/A.swift",
            "1 MM N... 100644 100644 100644 aaaa bbbb Sources/B with space.swift",
            "2 R. N... 100644 100644 100644 aaaa bbbb R100 Sources/New Name.swift", "Sources/Old Name.swift",
            "u UU N... 100644 100644 100644 100644 aaaa bbbb cccc Conflict.swift",
            "? Tests/",
            "? notes.txt",
            "! .build/",
            "",
        ].joined(separator: "\0")
        let s = GitStatus.parse(porcelainV2: output)
        #expect(s.branch == "feat/developer")
        #expect(s.headOID == "07a46eb1c0ffee00000000000000000000000000")
        #expect(s.upstream == "origin/feat/developer")
        #expect(s.ahead == 3 && s.behind == 1)
        #expect(s.changedEntries == 7)       // the original path of the rename is not an entry; ignored is not counted
        #expect(s.staged == 3)               // M., MM, R.
        #expect(s.unstaged == 2)             // .M, MM
        #expect(s.conflicted == 1)
        #expect(s.untracked == 2)
    }

    @Test func detachedInitialAndNoUpstream() {
        let detached = GitStatus.parse(porcelainV2: "# branch.oid abc123\0# branch.head (detached)\0")
        #expect(detached.branch == nil && detached.headOID == "abc123" && detached.ahead == nil)
        let initial = GitStatus.parse(porcelainV2: "# branch.oid (initial)\0# branch.head main\0? a\0")
        #expect(initial.headOID == nil && initial.branch == "main" && initial.changedEntries == 1)
        let goneUpstream = GitStatus.parse(porcelainV2: "# branch.oid abc\0# branch.head x\0# branch.upstream origin/x\0")
        #expect(goneUpstream.upstream == "origin/x" && goneUpstream.ahead == nil)
        let unknownHeader = GitStatus.parse(porcelainV2: "# stash 3\0# branch.head x\0")
        #expect(unknownHeader.branch == "x" && unknownHeader.changedEntries == 0)
    }

    @Test func worktreeListEveryKind() {
        let output = [
            "worktree /Users/dev/shop", "HEAD 1111111111111111111111111111111111111111", "branch refs/heads/main", "",
            "worktree /Users/dev/shop-wt/feature", "HEAD 2222222222222222222222222222222222222222", "branch refs/heads/feat/x", "locked", "",
            "worktree /Users/dev/shop-wt/detached", "HEAD 3333333333333333333333333333333333333333", "detached", "",
            "worktree /private/tmp/gone", "HEAD 4444444444444444444444444444444444444444", "branch refs/heads/old", "prunable gitdir file points to non-existent location", "",
            "",
        ].joined(separator: "\0")
        let list = GitWorktreeEntry.parse(porcelain: output)
        #expect(list.count == 4)
        #expect(list[0] == GitWorktreeEntry(path: "/Users/dev/shop", head: String(repeating: "1", count: 40), branch: "main"))
        #expect(list[1].branch == "feat/x" && list[1].isLocked)
        #expect(list[2].branch == nil && list[2].isDetached)
        #expect(list[3].isPrunable && list[3].branch == "old")

        let bare = GitWorktreeEntry.parse(porcelain: "worktree /srv/repo.git\0bare\0\0worktree /srv/wt\0HEAD 5555\0branch refs/heads/dev\0\0")
        #expect(bare.count == 2 && bare[0].isBare && bare[1].branch == "dev")
    }

    @Test func branchTips() {
        let tips = GitBranchTip.parse("refs/heads/main\0abc\01795800000\nrefs/heads/feat/a b\0def\01795700000\ngarbage\n")
        #expect(tips.map(\.name) == ["main", "feat/a b"])
        #expect(tips[0].committedAt == Date(timeIntervalSince1970: 1_795_800_000))
    }

    @Test func gitLocatorNeverUsesTheInstallStub() {
        #expect(!GitLocator.candidates.contains("/usr/bin/git"))
        #expect(GitLocator.locate(isExecutable: { _ in false }) == nil)
        #expect(GitLocator.locate(override: "/x/git", isExecutable: { $0 == "/x/git" }) == "/x/git")
    }

    @Test func everyCallIsReadOnlyWithLocksOff() throws {
        let runner = ScriptedRunner { _ in CommandResult(status: 0, stdout: Data()) }
        let git = GitReader(executable: "/fake/git", runner: runner)
        _ = try git.status(at: "/r")
        _ = try git.worktrees(at: "/r")
        _ = try git.branchTips(at: "/r")
        _ = try git.branchesMerged(into: "origin/main", at: "/r")
        _ = try git.remoteDefaultBranch(at: "/r")
        _ = try git.headCommitTime(at: "/r")
        let readOnly: Set<String> = ["status", "worktree", "for-each-ref", "symbolic-ref", "show"]
        for call in runner.recorded {
            #expect(Array(call.prefix(GitReader.safetyOptions.count)) == GitReader.safetyOptions)
            let command = call[GitReader.safetyOptions.count]
            #expect(readOnly.contains(command), "unexpected git \(command)")
            if command == "worktree" { #expect(call.contains("list")) }
        }
        #expect(GitReader.environment()["GIT_OPTIONAL_LOCKS"] == "0")
        #expect(GitReader.environment()["GIT_NO_LAZY_FETCH"] == "1")
        #expect(GitReader.environment()["GIT_TERMINAL_PROMPT"] == "0")
    }

    @Test func timeoutBecomesAReason() {
        let runner = ScriptedRunner { _ in CommandResult(status: -9, stdout: Data(), timedOut: true) }
        let git = GitReader(executable: "/fake/git", runner: runner, timeout: .milliseconds(10))
        #expect(throws: GitError.self) { try git.status(at: "/r") }
    }

    @Test func runnerKillsAChildThatOverrunsItsDeadline() throws {
        let start = ContinuousClock.now
        let r = try SystemCommandRunner().run("/bin/sleep", ["5"], environment: [:], directory: nil, timeout: .milliseconds(200))
        #expect(r.timedOut)
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func runnerCapturesOutputAndStatus() throws {
        let r = try SystemCommandRunner().run("/bin/sh", ["-c", "printf 'a\\0b'; echo err >&2; exit 3"], environment: [:],
                                             directory: "/", timeout: .seconds(5))
        #expect(r.status == 3 && r.stdout == Data([97, 0, 98]) && r.stderr == Data("err\n".utf8))
        #expect(throws: CommandError.self) {
            try SystemCommandRunner().run("/nonexistent/tool", [], environment: [:], directory: nil, timeout: .seconds(1))
        }
    }
}

/// Builds real repositories in a temporary folder. Needs a git binary; skipped without one.
@Suite(.enabled(if: GitLocator.locate() != nil, "git is not installed"))
struct GitRepositoryTests {
    let git = GitLocator.locate()

    /// main with two commits and an origin/HEAD, a merged branch, an unmerged branch in a linked
    /// worktree with an upstream, a detached worktree, and uncommitted changes.
    func makeRepository(_ tmp: TempDir) throws -> (main: String, feature: String, detached: String) {
        let git = try #require(self.git)
        let origin = tmp.path + "/origin.git", main = tmp.path + "/shop"
        try sh(git, ["init", "-q", "--bare", "-b", "main", origin])
        try sh(git, ["init", "-q", "-b", "main", main])
        try tmp.write("shop/README", "one\n")
        try sh(git, ["add", "README"], in: main)
        try sh(git, ["commit", "-q", "-m", "one"], in: main)
        try sh(git, ["branch", "merged-topic"], in: main)
        try tmp.write("shop/README", "two\n")
        try sh(git, ["commit", "-q", "-am", "two"], in: main)
        try sh(git, ["remote", "add", "origin", origin], in: main)
        try sh(git, ["push", "-q", "-u", "origin", "main"], in: main)
        try sh(git, ["remote", "set-head", "origin", "main"], in: main)

        let feature = tmp.path + "/wt/feature"
        try sh(git, ["worktree", "add", "-q", "-b", "feat/x", feature], in: main)
        try tmp.write("wt/feature/new.txt", "x\n")
        try sh(git, ["add", "new.txt"], in: feature)
        try sh(git, ["commit", "-q", "-m", "feature"], in: feature)
        try sh(git, ["push", "-q", "-u", "origin", "feat/x"], in: feature)
        try tmp.write("wt/feature/new.txt", "x2\n")
        try sh(git, ["commit", "-q", "-am", "feature 2"], in: feature)     // ahead 1 of its upstream
        try tmp.write("wt/feature/untracked.txt", "u\n")
        try tmp.write("wt/feature/README", "changed\n")                    // unstaged

        let detached = tmp.path + "/wt/detached"
        try sh(git, ["worktree", "add", "-q", "--detach", detached, "HEAD~1"], in: main)
        try tmp.write("shop/staged.txt", "s\n")
        try sh(git, ["add", "staged.txt"], in: main)
        return (Paths.real(main), Paths.real(feature), Paths.real(detached))
    }

    @Test func scannerReadsEveryWorktreeAndMatchesGitItself() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let paths = try makeRepository(tmp)
        let git = try #require(self.git)
        let scanner = WorktreeScanner(git: GitReader(executable: git), sizes: WorktreeSizeCache(measure: { _ in
            DiskUsage(allocatedBytes: 4096, entryCount: 1, hardLinkDuplicates: 0, unreadableCount: 0)
        }))
        // Any worktree of the repository finds all of them, once.
        let list = await scanner.scan(candidates: [paths.feature, paths.main, paths.detached], measureSizes: false)
        #expect(list.count == 3)
        #expect(list.first?.path == paths.main)
        #expect(Set(list.map(\.path)) == [paths.main, paths.detached, paths.feature])
        let byPath = Dictionary(uniqueKeysWithValues: list.map { ($0.path, $0) })

        let main = try #require(byPath[paths.main])
        #expect(main.isMain && main.branch == "main" && main.isDefaultBranch)
        #expect(main.changedFiles == .measured(1) && main.changes?.staged == 1)
        #expect(main.ahead == .measured(0) && main.behind == .measured(0))
        #expect(main.repository == "shop")

        let feature = try #require(byPath[paths.feature])
        #expect(!feature.isMain && feature.branch == "feat/x")
        #expect(feature.changedFiles == .measured(2))
        #expect(feature.ahead == .measured(1) && feature.behind == .measured(0))
        #expect(feature.merged == .measured(false) && feature.defaultBranch == "main")
        #expect(feature.lastCommit.isAvailable)

        let detached = try #require(byPath[paths.detached])
        #expect(detached.branch == nil && detached.isDetached)
        #expect(detached.ahead.reason != nil && detached.merged.reason != nil)
        #expect(detached.lastCommit.isAvailable)

        // The same numbers straight from git.
        for w in list {
            let reference = GitStatus.parse(porcelainV2: try sh(git, ["status", "--porcelain=v2", "--branch", "-z"], in: w.path))
            #expect(w.changedFiles.value == reference.changedEntries)
            #expect(w.ahead.value == reference.ahead && w.behind.value == reference.behind)
        }
        let mergedReference = Set(try sh(git, ["branch", "--merged", "main", "--format=%(refname:short)"], in: paths.main)
            .split(separator: "\n").map(String.init))
        #expect(mergedReference.contains("merged-topic") && !mergedReference.contains("feat/x"))
    }

    @Test func mergedBranchIsReportedAgainstLocalAndRemoteDefault() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let paths = try makeRepository(tmp)
        let git = try #require(self.git)
        let topic = tmp.path + "/wt/topic"
        try sh(git, ["worktree", "add", "-q", topic, "merged-topic"], in: paths.main)
        let list = await WorktreeScanner(git: GitReader(executable: git)).scan(candidates: [paths.main], measureSizes: false)
        let w = try #require(list.first { $0.branch == "merged-topic" })
        #expect(w.merged == .measured(true))
        #expect(Set(w.mergedInto) == ["main", "origin/main"])
        #expect(w.ahead.reason == "No upstream branch")
    }

    @Test func readingNeverWritesToTheRepository() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let paths = try makeRepository(tmp)
        let git = try #require(self.git)
        // Touch a tracked file so its stat data in the index is stale: a plain `git status` would rewrite the index.
        let readme = paths.feature + "/README"
        let future = Date().addingTimeInterval(5)
        try FileManager.default.setAttributes([.modificationDate: future], ofItemAtPath: readme)
        let gitDir = paths.main + "/.git"
        func snapshot() throws -> [String: Date] {
            var result: [String: Date] = [:]
            let walker = FileManager.default.enumerator(atPath: gitDir)
            while let rel = walker?.nextObject() as? String {
                let attrs = try FileManager.default.attributesOfItem(atPath: gitDir + "/" + rel)
                result[rel] = attrs[.modificationDate] as? Date
            }
            return result
        }
        let before = try snapshot()
        _ = await WorktreeScanner(git: GitReader(executable: git)).scan(candidates: [paths.main], measureSizes: false)
        let after = try snapshot()
        #expect(before == after, "files under .git changed: \(Set(after.keys).symmetricDifference(before.keys))")
    }

    @Test func discoveryFindsRepositoriesInFoldersAndFromWorkingDirectories() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let paths = try makeRepository(tmp)
        try FileManager.default.createDirectory(atPath: tmp.path + "/node_modules/pkg/.git", withIntermediateDirectories: true)
        let fromFolder = RepositoryDiscovery.worktreeRoots(inFolders: [tmp.path])
        #expect(Set(fromFolder) == [paths.main, paths.feature, paths.detached])
        var resolver = WorktreeResolver()
        let fromProcesses = RepositoryDiscovery.worktreeRoots(
            fromWorkingDirectories: [paths.feature + "/deep/er", paths.main, "/", tmp.path], resolver: &resolver,
            home: "/nonexistent-home")
        #expect(fromProcesses == [paths.main, paths.feature].sorted())
        var resolver2 = WorktreeResolver()
        #expect(RepositoryDiscovery.worktreeRoots(fromWorkingDirectories: [paths.main], resolver: &resolver2, home: paths.main).isEmpty)
    }

    @Test func excludedFoldersAreNeverRead() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let paths = try makeRepository(tmp)
        let git = try #require(self.git)
        let runner = DirectoryRecordingRunner()
        let list = await WorktreeScanner(git: GitReader(executable: git, runner: runner))
            .scan(candidates: [paths.main], measureSizes: false, excluded: [Paths.real(tmp.path + "/wt")])
        #expect(list.map(\.path) == [paths.main])
        #expect(!runner.directories.contains { $0.hasPrefix(Paths.real(tmp.path + "/wt")) })
        // Excluding the main worktree leaves the linked ones, read from one of them.
        let linkedOnly = await WorktreeScanner(git: GitReader(executable: git, runner: runner))
            .scan(candidates: [paths.feature], measureSizes: false, excluded: [paths.main])
        #expect(Set(linkedOnly.map(\.path)) == [paths.feature, paths.detached])
        #expect(linkedOnly.allSatisfy { !$0.isMain })
    }

    @Test func statusPolicyHoldsBackIdleWorktrees() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let paths = try makeRepository(tmp)
        let git = try #require(self.git)
        let runner = CountingRunner()
        let scanner = WorktreeScanner(git: GitReader(executable: git, runner: runner))
        let policy = StatusPolicy(activeInterval: 0, idleInterval: 3600, idleBudget: 1)

        // First poll: only the active worktree is read; the others wait their turn.
        policy.begin(active: [paths.feature], candidates: [])
        var list = await scanner.scan(candidates: [paths.main], measureSizes: false, policy: policy)
        #expect(runner.statusCalls == 1)
        #expect(list.first { $0.path == paths.main }?.changedFiles.reason == "Waiting for its turn to be read")

        // Second poll: the active one again, plus one never-read idle worktree.
        policy.begin(active: [paths.feature], candidates: list.map(\.path))
        list = await scanner.scan(candidates: [paths.main], measureSizes: false, policy: policy)
        #expect(runner.statusCalls == 3)

        // An idle worktree whose index changed is read at once; cached ones are estimates.
        try sh(git, ["reset", "-q"], in: paths.main)
        policy.begin(active: [], candidates: list.map(\.path))
        list = await scanner.scan(candidates: [paths.main], measureSizes: false, policy: policy)
        let main = try #require(list.first { $0.path == paths.main })
        #expect(main.changedFiles == .measured(1))     // staged.txt is now untracked
        #expect(list.contains { $0.changedFiles.isEstimated })
    }
}

/// Runs real git and counts `status` calls.
final class CountingRunner: CommandRunning, @unchecked Sendable {
    private let inner = SystemCommandRunner()
    private let lock = NSLock()
    private var count = 0
    var statusCalls: Int { lock.withLock { count } }
    func run(_ executable: String, _ arguments: [String], environment: [String: String], directory: String?,
             timeout: Duration) throws -> CommandResult {
        if arguments.contains("status") { lock.withLock { count += 1 } }
        return try inner.run(executable, arguments, environment: environment, directory: directory, timeout: timeout)
    }
}

/// Runs real git and records the folder of every call.
final class DirectoryRecordingRunner: CommandRunning, @unchecked Sendable {
    private let inner = SystemCommandRunner()
    private let lock = NSLock()
    private var dirs: [String] = []
    var directories: [String] { lock.withLock { dirs } }
    func run(_ executable: String, _ arguments: [String], environment: [String: String], directory: String?,
             timeout: Duration) throws -> CommandResult {
        lock.withLock { dirs.append(directory ?? "") }
        return try inner.run(executable, arguments, environment: environment, directory: directory, timeout: timeout)
    }
}
