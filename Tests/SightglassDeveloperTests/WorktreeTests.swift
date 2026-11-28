import Darwin
import Foundation
import SightglassEngine
import Testing
@testable import SightglassDeveloper

@Suite struct DiskUsageTests {
    @Test func hardLinksCountOnceAndMatchDu() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let big = String(repeating: "x", count: 200_000)
        try tmp.write("a/one.bin", big)
        try tmp.write("a/b/two.bin", String(repeating: "y", count: 50_000))
        // Three more names for one.bin: the same 200 KB must count once.
        #expect(link(tmp.path + "/a/one.bin", tmp.path + "/a/b/one-link") == 0)
        #expect(link(tmp.path + "/a/one.bin", tmp.path + "/a/one-link-2") == 0)
        #expect(link(tmp.path + "/a/one.bin", tmp.path + "/one-link-3") == 0)
        // A symbolic link to a large file outside is not followed.
        try tmp.write("../sgdev-outside-\(getpid()).bin", String(repeating: "z", count: 300_000))
        defer { unlink("/tmp/sgdev-outside-\(getpid()).bin") }
        try FileManager.default.createSymbolicLink(atPath: tmp.path + "/a/outside", withDestinationPath: "/tmp/sgdev-outside-\(getpid()).bin")

        let usage = try DiskUsageCalculator.measure(tmp.path)
        #expect(usage.hardLinkDuplicates == 3)
        #expect(usage.unreadableCount == 0)
        #expect(usage.allocatedBytes < 600_000)

        let du = try sh("/usr/bin/du", ["-sk", tmp.path])
        let duKB = try #require(UInt64(du.split(separator: "\t").first ?? ""))
        #expect(usage.kilobyteBlocks == duKB)

        // Without the links, the total is the same.
        for p in ["/a/b/one-link", "/a/one-link-2", "/one-link-3"] { unlink(tmp.path + p) }
        let withoutLinks = try DiskUsageCalculator.measure(tmp.path)
        #expect(withoutLinks.allocatedBytes == usage.allocatedBytes)
        #expect(withoutLinks.hardLinkDuplicates == 0)
    }

    @Test func missingFolderAndCancellation() throws {
        #expect(throws: CommandError.self) { try DiskUsageCalculator.measure("/nonexistent/sightglass") }
        let tmp = try TempDir(); defer { tmp.cleanup() }
        for i in 0..<2_100 { try tmp.write("f\(i)", "") }
        #expect(throws: CancellationError.self) { try DiskUsageCalculator.measure(tmp.path, shouldContinue: { false }) }
    }

    @Test func cacheMeasuresInTheBackgroundAndGoesStale() async throws {
        let calls = CallCounter()
        let cache = WorktreeSizeCache(maxAge: 60) { _ in
            _ = calls.next("m")
            return DiskUsage(allocatedBytes: 8192, entryCount: 2, hardLinkDuplicates: 0, unreadableCount: 0)
        }
        let start = Date()
        let (first, at) = cache.size(of: "/w", now: start)
        #expect(first.reason == "Measuring at low priority" && at == nil)
        for _ in 0..<200 where cache.isBusy { try await Task.sleep(for: .milliseconds(5)) }
        let (fresh, _) = cache.size(of: "/w", now: Date())
        #expect(fresh == .measured(8192))
        let (stale, _) = cache.size(of: "/w", now: Date().addingTimeInterval(120))
        #expect(stale == .estimated(8192))
        for _ in 0..<200 where cache.isBusy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(calls.next("m") == 3)       // one at start, one re-measure after going stale
    }
}

@Suite struct ActivityMapperTests {
    func worktree(_ path: String) -> Worktree {
        Worktree(path: path, repository: "r", repositoryRoot: "/p/r", isMain: path == "/p/r", branch: "b", head: nil,
                 isDetached: false, isLocked: false, isPrunable: false, changedFiles: .measured(0), changes: nil,
                 upstream: nil, ahead: .measured(0), behind: .measured(0), lastCommit: .unavailable(""), defaultBranch: nil,
                 isDefaultBranch: false, merged: .unavailable(""), mergedInto: [], size: .unavailable(""),
                 sizeMeasuredAt: nil, activity: .none)
    }

    func container(_ id: String, compose: String? = nil, binds: [String] = []) -> ContainerInfo {
        ContainerInfo(id: id, name: id, image: nil, state: "running", statusText: nil, createdAt: nil,
                      compose: compose.map { ComposeInfo(project: "p", service: nil, workingDirectory: $0, configFiles: []) },
                      ports: [], bindSources: binds, health: nil, restartCount: .measured(0), oomKilled: nil, exitCode: nil,
                      limits: nil, figures: nil, figuresUnavailableReason: nil, worktree: nil)
    }

    @Test func processesPortsAndContainersGoToTheDeepestWorktree() {
        var worktrees = [worktree("/p/r"), worktree("/p/r/.worktrees/feat"), worktree("/p/rx")]
        let processes = [
            process(10, name: "node", path: "/usr/local/bin/node", cwd: "/p/r/.worktrees/feat/web"),
            process(11, name: "vim", cwd: "/p/r/src"),
            process(12, name: "rx", cwd: "/p/rx"),
            process(13, name: "other", cwd: "/p/r-other"),        // a sibling sharing a prefix, not inside
            process(14, name: "nocwd"),
        ]
        let ports = [ListeningPort(port: 3000, proto: "tcp", addresses: ["127.0.0.1"], pid: 10, processName: "node"),
                     ListeningPort(port: 9999, proto: "tcp", addresses: ["*"], pid: 13, processName: "other")]
        var containers = [container("c1", compose: "/p/r/.worktrees/feat"), container("c2", binds: ["/p/r/data", "/p/r/conf"]),
                          container("c3", binds: ["/p/r/data", "/p/rx/data"]), container("c4", compose: "/elsewhere")]
        let owner = Owner(id: OwnerID(kind: .app, key: "x"), name: "Node")
        ActivityMapper.apply(processes: processes, owners: [10: owner], ports: ports, worktrees: &worktrees, containers: &containers)

        let feat = worktrees[1].activity
        #expect(feat.processes.map(\.pid) == [10] && feat.processes[0].owner == "Node")
        #expect(feat.ports.map(\.port) == [3000] && feat.ports[0].owner == owner)
        #expect(feat.containers == [.init(id: "c1", name: "c1", basis: "compose-working-dir")])
        #expect(worktrees[0].activity.processes.map(\.pid) == [11])
        #expect(worktrees[0].activity.containers == [.init(id: "c2", name: "c2", basis: "bind-mount")])
        #expect(worktrees[2].activity.processes.map(\.pid) == [12])
        #expect(containers.map(\.worktree) == ["/p/r/.worktrees/feat", "/p/r", nil, nil])
    }

    @Test func pathContainment() {
        #expect(Paths.contains("/a/b", "/a/b") && Paths.contains("/a/b", "/a/b/c") && !Paths.contains("/a/b", "/a/bc"))
        #expect(Paths.deepest(containing: "/a/b/c/d", in: ["/a", "/a/b/c", "/a/b"]) == "/a/b/c")
        #expect(Paths.real("/tmp") == "/private/tmp")
    }
}
