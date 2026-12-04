import Foundation
import SightglassDeveloper
@testable import SightglassInsights
import SightglassPackages
import Testing
@testable import SightglassUI

@MainActor @Suite struct SweepUITests {
    private func worktree(changed: Int, processes: [WorktreeActivity.Process] = []) -> Worktree {
        DeveloperPreviewData.worktree("/Users/dev/shop-wt/old", branch: "feat/old", changed: changed, processes: processes)
    }

    @Test func overrideIsOfferedOnlyWhenChangesAreTheOnlyBlocker() {
        #expect(WorktreeDetail(worktree: worktree(changed: 3), agents: [], onRemove: {}).overridable)
        #expect(!WorktreeDetail(worktree: worktree(changed: 0), agents: [], onRemove: {}).overridable)
        #expect(!WorktreeDetail(worktree: worktree(changed: 3, processes: [.init(pid: 1, name: "node", owner: nil)]), agents: [], onRemove: {}).overridable)
    }

    @Test func overrideNeedsTwoConfirmationsNamingTheFiles() async {
        let feed = PreviewDeveloperFeed()
        let vm = DeveloperViewModel(feed: feed)
        vm.pending = .removeWorktreeDiscardingChanges(path: "/Users/dev/shop-wt/old", branch: "feat/old", changedFiles: 3)
        #expect(vm.pendingConfirmation?.lines.first == "git -C /Users/dev/shop-wt/old worktree remove --force /Users/dev/shop-wt/old")
        await vm.confirm()
        #expect(feed.actions.isEmpty)                                  // the first card only leads to the second
        #expect(vm.pendingConfirmation?.title == "Delete 3 changed files for good?")
        #expect(vm.pendingConfirmation?.verb == "Delete 3 changed files and remove")
        await vm.confirm()
        #expect(feed.actions.count == 1 && vm.pending == nil)
        vm.pending = .removeWorktreeDiscardingChanges(path: "/x", branch: nil, changedFiles: 1)
        await vm.confirm(); vm.cancelPending()
        #expect(feed.actions.count == 1 && vm.pendingConfirmation == nil)
        #expect(Confirmation.second(.removeWorktreeDiscardingChanges(path: "/x", branch: nil, changedFiles: 1))?.title == "Delete 1 changed file for good?")
    }

    @Test func processesFormATree() {
        let ps: [WorktreeActivity.Process] = [.init(pid: 30, name: "esbuild", owner: nil, parentPid: 20),
                                              .init(pid: 10, name: "claude", owner: "Claude Code", parentPid: 1),
                                              .init(pid: 20, name: "node", owner: nil, parentPid: 10),
                                              .init(pid: 40, name: "vim", owner: nil, parentPid: 2)]
        #expect(ProcessTree.flatten(ps).map { "\($0.depth)\($0.process.name)" } == ["0claude", "1node", "2esbuild", "0vim"])
        // A loop from pid reuse still shows every process.
        #expect(ProcessTree.flatten([.init(pid: 1, name: "a", owner: nil, parentPid: 2), .init(pid: 2, name: "b", owner: nil, parentPid: 1)]).count == 2)
    }

    @Test func diskBreakdownLeavesTheRest() {
        let b = WorktreeDiskBreakdown(git: .measured(100), dependencies: [.init(name: "node_modules", bytes: 300)])
        #expect(b.rest(of: .measured(1_000)) == 600)
        #expect(b.rest(of: .unavailable("x")) == nil)
    }

    @Test func pruneShowsTheCommandAndStreamsItsOutput() async {
        let feed = PreviewDeveloperFeed()
        let vm = DeveloperViewModel(feed: feed)
        let command = PruneCommand.make(.buildCache, socketPath: "/s", docker: "/usr/local/bin/docker")
        vm.pending = .prune(kind: .buildCache, runtime: DeveloperPreviewData.runtime, command: command, reclaimable: "222 MB")
        let card = vm.pendingConfirmation
        #expect(card?.lines.first == command.displayString && card?.total == "Frees up to 222 MB" && card?.irreversible == true)
        await vm.confirm()
        for _ in 0..<20 where !vm.pruneOutput.contains("Total reclaimed space: 222.4MB") { await Task.yield() }
        #expect(vm.pruneOutput.first == "$ " + command.displayString)
        #expect(vm.pruneOutput.contains("Total reclaimed space: 222.4MB"))
    }

    @Test func kubernetesFixtureReachesTheArea() async {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        await vm.refreshKubernetes()
        #expect(vm.kubernetes?.pods.count == 2)
    }

    @Test func diskPanelCards() {
        let caches = PackagesPreviewData.update.caches
        let folders = PackagesPreviewData.update.folders
        let parts = DiskDeveloperSpace.reclaimable(caches: caches, folders: folders)
        #expect(parts != nil && (parts?.caches ?? 0) > 0)
        #expect(DiskDeveloperSpace.reclaimable(caches: [], folders: []) == nil)
        let empty = InsightsReport(evaluatedAt: Date(), findings: [], notes: [], chains: [], normal: [], batteryImpact: nil, cost: .zero)
        #expect(DiskTimeLeft.describe(empty).note == "Free space is not falling; no date is projected.")
    }
}
