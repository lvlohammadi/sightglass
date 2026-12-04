import Foundation
import SightglassDeveloper
import SightglassEngine
import Testing
@testable import SightglassUI

@MainActor @Suite struct WorktreeRemovalTests {
    private func worktree(changed: Int = 0, main: Bool = false, processes: [WorktreeActivity.Process] = []) -> Worktree {
        DeveloperPreviewData.worktree("/Users/dev/shop-wt/old", branch: "feat/old", main: main, changed: changed, processes: processes)
    }

    @Test func removalFollowsTheWorktreesState() {
        #expect(WorktreeRemoval.of(worktree(), busy: false) == .plain)
        #expect(WorktreeRemoval.of(worktree(changed: 3), busy: false) == .discardingChanges(changedFiles: 3))
        #expect(WorktreeRemoval.of(worktree(main: true), busy: false) == .blocked("The main worktree holds the repository"))
        #expect(WorktreeRemoval.of(worktree(), busy: true) == .blocked("Something is running in it"))
        var locked = worktree()
        locked.isLocked = true
        #expect(WorktreeRemoval.of(locked, busy: false) == .blocked("Locked"))
        // An unread or cached change count is not enough to delete on.
        var unread = worktree()
        unread.changedFiles = .unavailable("Waiting for its turn to be read")
        #expect(WorktreeRemoval.of(unread, busy: false) == .blocked("Changes not read yet"))
        var cached = worktree()
        cached.changedFiles = .estimated(0)
        #expect(WorktreeRemoval.of(cached, busy: false) == .blocked("Changes not read yet"))
        // A worktree whose folder is gone has nothing to lose, whatever its last status said.
        var missing = worktree(changed: 2)
        missing.isPrunable = true
        #expect(WorktreeRemoval.of(missing, busy: false) == .missing)
    }

    /// The Developer window's detail uses the same decision: a busy worktree with changes is
    /// blocked because something runs in it (removing with changes is offered once it is idle),
    /// and a worktree whose folder is gone is offered plain removal of git's record.
    @Test func detailFollowsTheSameDecision() {
        func detail(_ w: Worktree) -> WorktreeDetail { WorktreeDetail(worktree: w, agents: [], onRemove: {}) }
        let busy = detail(worktree(changed: 3, processes: [WorktreeActivity.Process(pid: 1001, name: "node", owner: "Claude Code")]))
        #expect(busy.removalBlocked == "Something is running in it")
        #expect(!busy.overridable)
        let changed = detail(worktree(changed: 3))
        #expect(changed.removalBlocked == "Has uncommitted changes")
        #expect(changed.overridable)
        var gone = worktree(changed: 2)
        gone.isPrunable = true
        #expect(detail(gone).removalBlocked == nil)
        #expect(detail(gone).removal == .missing)
        #expect(detail(worktree()).removalBlocked == nil && !detail(worktree()).overridable)
    }

    @Test func eachRemovalAsksForItsOwnAction() {
        let path = "/Users/dev/shop-wt/old", root = "/Users/dev/shop"
        #expect(WorktreeRemoval.plain.action(path: path, branch: "feat/old", repositoryRoot: root) == .removeWorktree(path: path, branch: "feat/old"))
        #expect(WorktreeRemoval.discardingChanges(changedFiles: 3).action(path: path, branch: nil, repositoryRoot: root)
                == .removeWorktreeDiscardingChanges(path: path, branch: nil, changedFiles: 3))
        #expect(WorktreeRemoval.missing.action(path: path, branch: nil, repositoryRoot: root) == .removeMissingWorktree(path: path, repositoryRoot: root))
        #expect(WorktreeRemoval.blocked("Locked").action(path: path, branch: nil, repositoryRoot: root) == nil)
        #expect(WorktreeRemoval.blocked("Locked").blockedReason == "Locked" && WorktreeRemoval.plain.blockedReason == nil)
    }

    @Test func aMissingWorktreeIsRemovedFromItsRepository() {
        let card = Confirmation.of(.removeMissingWorktree(path: "/Users/dev/shop-wt/old", repositoryRoot: "/Users/dev/shop"))
        #expect(card.lines.first == "git -C /Users/dev/shop worktree remove /Users/dev/shop-wt/old")
        #expect(card.irreversible)
        #expect(!DeveloperAction.removeMissingWorktree(path: "/x", repositoryRoot: "/r").needsSecondConfirmation)
    }

    /// The override accepted for one worktree must not skip the first card of another.
    @Test func anotherWorktreeStartsAtTheFirstCard() async {
        let feed = PreviewDeveloperFeed()
        let vm = DeveloperViewModel(feed: feed)
        vm.pending = .removeWorktreeDiscardingChanges(path: "/Users/dev/shop-wt/a", branch: "feat/a", changedFiles: 3)
        await vm.confirm()
        #expect(vm.pendingConfirmation?.title == "Delete 3 changed files for good?")
        vm.pending = .removeWorktreeDiscardingChanges(path: "/Users/dev/shop-wt/b", branch: "feat/b", changedFiles: 1)
        #expect(vm.pendingConfirmation?.lines.first == "git -C /Users/dev/shop-wt/b worktree remove --force /Users/dev/shop-wt/b")
        await vm.confirm()
        #expect(feed.actions.isEmpty && vm.pendingConfirmation?.title == "Delete 1 changed file for good?")
        await vm.confirm()
        #expect(feed.actions == [.removeWorktreeDiscardingChanges(path: "/Users/dev/shop-wt/b", branch: "feat/b", changedFiles: 1)])
    }

    @Test func panelRowsOfferRemovalAndNeverCallAnUnreadWorktreeClean() throws {
        var update = DeveloperPreviewData.update
        let rows = DeveloperRows(update: update, query: "")
        let checkout = try #require(rows.worktrees.first { $0.id.hasSuffix("checkout") })
        #expect(checkout.removal == .plain && checkout.branch != nil && checkout.repositoryRoot == "/Users/dev/shop")
        // The main worktree is never offered.
        #expect(rows.worktrees.first { $0.id == "/Users/dev/shop" }?.removal.blockedReason == "The main worktree holds the repository")

        update.snapshot.worktrees = update.snapshot.worktrees.map { w in
            var w = w
            w.changedFiles = .unavailable("Waiting for its turn to be read")
            w.ahead = .measured(0); w.behind = .measured(0)
            w.activity = .none
            return w
        }
        update.snapshot.agents = []
        let unread = DeveloperRows(update: update, query: "").worktrees
        #expect(unread.allSatisfy { $0.state == .unknown && $0.status == "—" })
    }

    @Test func diskSizesUseDecimalUnits() {
        // 1.5 GB as Finder counts it; in binary units it would read 1.4.
        let shown = Shown.diskBytes(.measured(1_500_000_000))
        #expect(shown.text == "1.5" && shown.unit == "GB" && shown.state == .measured)
        #expect(Shown.diskBytes(.unavailable("Not measured")).state == .unavailable("Not measured"))
    }
}
