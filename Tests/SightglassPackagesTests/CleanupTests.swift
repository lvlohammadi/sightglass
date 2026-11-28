import Darwin
import Foundation
import SightglassEngine
import Testing
@testable import SightglassPackages

/// Every test here works on temporary fixtures. None runs a clean-up against the real home folder,
/// and tool commands go to a fake runner that only records them.
@Suite("Clean-up guards")
struct CleanupTests {
    func project(_ f: Fixture, lockfile: Bool = true, manifest: Bool = true) -> DependencyFolder {
        if manifest { f.file("root/app/package.json", text: "{}") }
        if lockfile { f.file("root/app/pnpm-lock.yaml", text: "") }
        f.file("root/app/node_modules/pkg/index.js", bytes: 4_000)
        f.file("root/app/node_modules/pkg/lib/util.js", bytes: 1_000)
        return DependencyFinder.classify(path: f.path("root/app/node_modules"), name: "node_modules", root: f.path("root"))
            ?? DependencyFolder(path: f.path("root/app/node_modules"), kind: .nodeModules, projectPath: f.path("root/app"),
                                rebuildSource: nil, installedBy: nil, linkedStore: nil)
    }

    func planner(_ uses: [FolderUse] = []) -> CleanupPlanner { CleanupPlanner(usage: FakeUsage(result: uses)) }

    @Test("A folder with a lockfile, not in use, inside the root, is allowed")
    func allowed() {
        let f = Fixture()
        let p = planner().propose(folder: project(f), root: f.path("root"))
        #expect(p.isAllowed)
        #expect(p.preview.contains("Move to the Trash: \(f.path("root/app/node_modules"))"))
        #expect(p.preview.contains("pnpm install"))
    }

    @Test("A manifest alone is enough to rebuild")
    func manifestOnly() {
        let f = Fixture()
        #expect(planner().propose(folder: project(f, lockfile: false), root: f.path("root")).isAllowed)
    }

    @Test("Nothing to rebuild from: refused")
    func noRebuildSource() {
        let f = Fixture()
        let p = planner().propose(folder: project(f, lockfile: false, manifest: false), root: f.path("root"))
        #expect(p.blockers == [.noRebuildSource])
    }

    @Test("The lockfile disappears after the plan: refused at execution")
    func rebuildSourceGone() {
        let f = Fixture()
        let folder = project(f, lockfile: true, manifest: false)
        let p = planner().propose(folder: folder, root: f.path("root"))
        #expect(p.isAllowed)
        f.remove("root/app/pnpm-lock.yaml")
        let outcome = CleanupExecutor(planner: planner(), runner: FakeRunner(), remover: FakeRemover())
            .execute(p, confirmedPreview: p.preview, dryRun: false, mode: .delete)
        #expect(outcome == .refused([.rebuildSourceGone(f.path("root/app/pnpm-lock.yaml"))]))
        #expect(FileManager.default.fileExists(atPath: f.path("root/app/node_modules/pkg/index.js")))
    }

    @Test("In use by a process: refused")
    func inUse() {
        let f = Fixture()
        let use = FolderUse(pid: 9, name: "node", how: "working directory", path: f.path("root/app"))
        let p = planner([use]).propose(folder: project(f), root: f.path("root"))
        #expect(p.blockers == [.inUse([use])])
        #expect(!p.isAllowed)
    }

    @Test("The real process probe sees this test process when its working directory is inside")
    func realProbeWorkingDirectory() {
        let f = Fixture()
        let folder = project(f)
        let me = getpid()
        let listing = FakeProcesses(entries: [ProcessEntry(pid: me, name: "tests", executablePath: nil, arguments: [],
                                                           workingDirectory: f.path("root/app"), startedAt: nil)])
        let uses = SystemFolderUseProbe(listing: listing).uses(folder: folder.path, project: folder.projectPath)
        #expect(uses.map(\.pid) == [me])
    }

    @Test("The real process probe sees an open file inside the folder")
    func realProbeOpenFile() throws {
        let f = Fixture()
        let folder = project(f)
        let handle = try #require(FileHandle(forReadingAtPath: f.path("root/app/node_modules/pkg/index.js")))
        defer { try? handle.close() }
        let open = SystemFolderUseProbe.openFile(pid: getpid(), inside: folder.path)
        #expect(open == f.path("root/app/node_modules/pkg/index.js"))
    }

    @Test("A folder that is a symbolic link is refused, even if its target is inside the root")
    func symlinkFolder() {
        let f = Fixture()
        f.file("root/app/package.json", text: "{}")
        f.dir("root/real-modules/x")
        f.symlink(f.path("root/real-modules"), "root/app/node_modules")
        let folder = DependencyFolder(path: f.path("root/app/node_modules"), kind: .nodeModules, projectPath: f.path("root/app"),
                                      rebuildSource: RebuildSource(manifest: f.path("root/app/package.json"), lockfile: nil, toolID: nil, rebuildHint: nil),
                                      installedBy: nil, linkedStore: nil)
        let p = planner().propose(folder: folder, root: f.path("root"))
        #expect(p.blockers == [.symbolicLink(f.path("root/app/node_modules"))])
    }

    @Test("A folder reached through a linked parent that leaves the root is refused")
    func linkedParentOutsideRoot() {
        let f = Fixture()
        f.file("outside/app/package.json", text: "{}")
        f.dir("outside/app/node_modules/x")
        f.symlink(f.path("outside/app"), "root/app")
        let folder = DependencyFolder(path: f.path("root/app/node_modules"), kind: .nodeModules, projectPath: f.path("root/app"),
                                      rebuildSource: RebuildSource(manifest: f.path("root/app/package.json"), lockfile: nil, toolID: nil, rebuildHint: nil),
                                      installedBy: nil, linkedStore: nil)
        let p = planner().propose(folder: folder, root: f.path("root"))
        #expect(p.blockers == [.outsideRoot(path: f.path("outside/app/node_modules"), root: f.path("root"))])
    }

    @Test("Outside the root, the root itself, / as root, missing, not a folder, wrong name: refused")
    func pathGuards() {
        let f = Fixture()
        let folder = project(f)
        let outside = planner().folderBlockers(FolderTarget(folder, root: f.path("root/other")))
        #expect(outside == [.missing(f.path("root/other"))])
        f.dir("root/other")
        #expect(planner().folderBlockers(FolderTarget(folder, root: f.path("root/other")))
                == [.outsideRoot(path: folder.path, root: f.path("root/other"))])
        #expect(planner().folderBlockers(FolderTarget(folder, root: folder.path)) == [.isRoot(folder.path)])
        #expect(planner().folderBlockers(FolderTarget(folder, root: "/")) == [.isRoot("/")])

        var missing = folder
        missing.path = f.path("root/app/gone")
        #expect(planner().folderBlockers(FolderTarget(missing, root: f.path("root"))) == [.missing(f.path("root/app/gone"))])
        var file = folder
        file.path = f.path("root/app/package.json")
        #expect(planner().folderBlockers(FolderTarget(file, root: f.path("root"))) == [.notADirectory(f.path("root/app/package.json"))])
        var renamed = folder
        f.dir("root/app/src")
        renamed.path = f.path("root/app/src")
        #expect(planner().folderBlockers(FolderTarget(renamed, root: f.path("root"))) == [.unexpectedName(expected: "node_modules", found: "src")])
    }

    @Test("The confirmation must match the preview exactly")
    func confirmation() {
        let f = Fixture()
        let p = planner().propose(folder: project(f), root: f.path("root"))
        let executor = CleanupExecutor(planner: planner(), runner: FakeRunner(), remover: FakeRemover())
        #expect(executor.execute(p, confirmedPreview: "yes", dryRun: false) == .notConfirmed)
        #expect(FileManager.default.fileExists(atPath: f.path("root/app/node_modules")))
    }

    @Test("A dry run reports and changes nothing")
    func dryRun() {
        let f = Fixture()
        let p = planner().propose(folder: project(f), root: f.path("root"))
        let remover = FakeRemover()
        let outcome = CleanupExecutor(planner: planner(), runner: FakeRunner(), remover: remover)
            .execute(p, confirmedPreview: p.preview, dryRun: true, mode: .delete)
        // node_modules, pkg, lib, index.js, util.js
        #expect(outcome == .dryRun(preview: p.preview, entries: 5))
        #expect(remover.trashed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: f.path("root/app/node_modules/pkg/lib/util.js")))
    }

    @Test("Trash mode hands the folder to the Trash, nothing else")
    func trash() {
        let f = Fixture()
        let p = planner().propose(folder: project(f), root: f.path("root"))
        let remover = FakeRemover()
        let outcome = CleanupExecutor(planner: planner(), runner: FakeRunner(), remover: remover)
            .execute(p, confirmedPreview: p.preview, dryRun: false, mode: .moveToTrash)
        #expect(remover.trashed == [f.path("root/app/node_modules")])
        #expect(outcome == .removed(path: f.path("root/app/node_modules"), entries: 5, mode: .moveToTrash, trashLocation: "/fake/Trash/node_modules"))
    }

    @Test("Deleting removes the folder but never what its links point to")
    func deleteKeepsLinkTargets() {
        let f = Fixture()
        let folder = project(f)
        f.file("keep/precious.txt", text: "keep me")
        f.dir("keep/dir/inner")
        f.symlink(f.path("keep/precious.txt"), "root/app/node_modules/link-to-file")
        f.symlink(f.path("keep/dir"), "root/app/node_modules/link-to-dir")
        f.hardLink("keep/precious.txt", "root/app/node_modules/hard-link")
        let p = planner().propose(folder: folder, root: f.path("root"))
        let outcome = CleanupExecutor(planner: planner(), runner: FakeRunner(), remover: SafeFolderRemover())
            .execute(p, confirmedPreview: p.preview, dryRun: false, mode: .delete)
        guard case .removed(_, let entries, .delete, nil) = outcome else {
            Issue.record("Expected removal, got \(outcome)")
            return
        }
        #expect(entries == 8)
        #expect(!FileManager.default.fileExists(atPath: f.path("root/app/node_modules")))
        #expect(FileManager.default.fileExists(atPath: f.path("root/app/package.json")))
        #expect((try? String(contentsOfFile: f.path("keep/precious.txt"), encoding: .utf8)) == "keep me")
        #expect(FileManager.default.fileExists(atPath: f.path("keep/dir/inner")))
    }

    @Test("A folder with an unreadable part is refused before anything is deleted")
    func unreadableInside() {
        let f = Fixture()
        let folder = project(f)
        f.file("root/app/node_modules/locked/secret", bytes: 10)
        chmod(f.path("root/app/node_modules/locked"), 0)
        defer { chmod(f.path("root/app/node_modules/locked"), 0o755) }
        let p = planner().propose(folder: folder, root: f.path("root"))
        let outcome = CleanupExecutor(planner: planner(), runner: FakeRunner(), remover: SafeFolderRemover())
            .execute(p, confirmedPreview: p.preview, dryRun: false, mode: .delete)
        guard case .refused(let blockers) = outcome, case .unreadableInside = blockers.first else {
            Issue.record("Expected a refusal, got \(outcome)")
            return
        }
        #expect(FileManager.default.fileExists(atPath: f.path("root/app/node_modules/pkg/index.js")))
    }

    @Test("Cache clean-up runs only the tool's own command, exactly as previewed")
    func cacheCommand() {
        let f = Fixture()
        f.file("bin/pnpm", text: "", executable: true)
        let command = ToolCommand(executable: f.path("bin/pnpm"), arguments: ["store", "prune"], effect: "Prunes")
        let cache = SharedCache(id: "pnpm.store.v10", toolID: "pnpm", ecosystem: .javascript, name: "pnpm store v10", kind: .packageStore,
                                path: f.path("store"), locationSource: "test", cleanCommand: command)
        let p = planner().propose(cache: cache)
        #expect(p.isAllowed)
        #expect(p.preview == "\(f.path("bin/pnpm")) store prune\nPrunes")
        let runner = FakeRunner()
        let executor = CleanupExecutor(planner: planner(), runner: runner, remover: FakeRemover())
        #expect(executor.execute(p, confirmedPreview: p.preview, dryRun: true) == .dryRun(preview: p.preview, entries: nil))
        #expect(runner.calls.isEmpty)
        _ = executor.execute(p, confirmedPreview: p.preview, dryRun: false)
        #expect(runner.calls.count == 1)
        #expect(runner.calls.first?.0 == f.path("bin/pnpm"))
        #expect(runner.calls.first?.1 == ["store", "prune"])
    }

    @Test("No command or a missing tool: refused, nothing runs")
    func cacheRefusals() {
        let f = Fixture()
        let none = SharedCache(id: "cargo.registry", toolID: "cargo", ecosystem: .rust, name: "Cargo registry", kind: .downloadCache,
                               path: f.path("r"), locationSource: "test", noCommandReason: "No command")
        #expect(planner().propose(cache: none).blockers == [.noCommand("No command")])
        let gone = SharedCache(id: "x", toolID: "x", ecosystem: .go, name: "x", kind: .buildCache, path: f.path("x"), locationSource: "test",
                               cleanCommand: ToolCommand(executable: f.path("bin/missing"), arguments: ["clean"], effect: ""))
        let p = planner().propose(cache: gone)
        #expect(p.blockers == [.toolMissing(f.path("bin/missing"))])
        let runner = FakeRunner()
        #expect(CleanupExecutor(planner: planner(), runner: runner, remover: FakeRemover())
                    .execute(p, confirmedPreview: p.preview, dryRun: false) == .refused([.toolMissing(f.path("bin/missing"))]))
        #expect(runner.calls.isEmpty)
    }

    @Test("A running toolchain is not uninstalled")
    func runningToolchain() {
        let f = Fixture()
        f.file("bin/rustup", text: "", executable: true)
        var t = Toolchain(managerID: "rustup", runtime: "rust", ecosystem: .rust, version: DetectedVersion(version: "1.90.0", source: ""),
                          path: f.path("tc"), executablePath: nil, isDefault: false,
                          uninstallCommand: ToolCommand(executable: f.path("bin/rustup"), arguments: ["toolchain", "uninstall", "stable"], effect: ""))
        #expect(planner().propose(toolchain: t).isAllowed)
        t.lastUsed = LastUsed(date: .measured(Date()), evidence: .runningProcess(pid: 3, name: "rustc"))
        let p = planner().propose(toolchain: t)
        #expect(!p.isAllowed)
        let runner = FakeRunner()
        _ = CleanupExecutor(planner: planner(), runner: runner, remover: FakeRemover()).execute(p, confirmedPreview: p.preview, dryRun: false)
        #expect(runner.calls.isEmpty)
    }
}
