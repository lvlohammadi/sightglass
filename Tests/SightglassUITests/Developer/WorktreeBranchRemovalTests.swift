import Foundation
import SightglassDeveloper
import SightglassEngine
import Synchronization
import Testing
@testable import SightglassUI

/// Answers git calls from a script and records them; nothing runs.
private final class ScriptedGit: CommandRunning {
    /// The git subcommand that fails ("worktree" or "branch"), with what git would print.
    let failing: String?
    let message: String
    private let recorded = Mutex<[[String]]>([])

    init(failing: String? = nil, message: String = "") { self.failing = failing; self.message = message }

    var calls: [[String]] { recorded.withLock { $0 } }

    func run(_ executable: String, _ arguments: [String], environment: [String: String], directory: String?,
             timeout: Duration) throws -> CommandResult {
        recorded.withLock { $0.append(arguments) }
        let fails = failing.map { arguments.contains($0) } ?? false
        return CommandResult(status: fails ? 1 : 0, stdout: Data(), stderr: Data((fails ? message : "").utf8))
    }
}

@MainActor @Suite struct WorktreeBranchRemovalTests {
    private let path = "/Users/dev/shop-wt/old", root = "/Users/dev/shop"

    private func worktree(branch: String = "feat/old", changed: Int = 0, main: Bool = false) -> Worktree {
        DeveloperPreviewData.worktree(path, branch: branch, main: main, changed: changed)
    }

    @Test func theBranchIsOfferedOnlyWithAPlainRemoval() {
        let clean = worktree()
        #expect(WorktreeRemoval.branchRemoved(with: clean, removal: .plain, mainBranch: "main") == "feat/old")
        // Changes, a missing folder or a blocked removal: the branch is never offered with them.
        #expect(WorktreeRemoval.branchRemoved(with: clean, removal: .discardingChanges(changedFiles: 2), mainBranch: "main") == nil)
        #expect(WorktreeRemoval.branchRemoved(with: clean, removal: .missing, mainBranch: "main") == nil)
        #expect(WorktreeRemoval.branchRemoved(with: clean, removal: .blocked("Locked"), mainBranch: "main") == nil)
        // No branch to delete when HEAD is detached.
        var detached = worktree()
        detached.branch = nil
        #expect(WorktreeRemoval.branchRemoved(with: detached, removal: .plain, mainBranch: "main") == nil)
    }

    @Test func theDefaultBranchAndTheMainWorktreesBranchAreNeverOffered() {
        // The repository's default branch, by name and by the scanner's own flag.
        #expect(WorktreeRemoval.branchRemoved(with: worktree(branch: "main"), removal: .plain, mainBranch: nil) == nil)
        var flagged = worktree(branch: "trunk")
        flagged.isDefaultBranch = true
        #expect(WorktreeRemoval.branchRemoved(with: flagged, removal: .plain, mainBranch: nil) == nil)
        // The branch the main worktree has checked out, when that is not the default.
        #expect(WorktreeRemoval.branchRemoved(with: worktree(branch: "release"), removal: .plain, mainBranch: "release") == nil)
        #expect(WorktreeRemoval.branchRemoved(with: worktree(branch: "release"), removal: .plain, mainBranch: "main") == "release")
    }

    @Test func mainBranchesComeFromEachRepositorysMainWorktree() {
        var other = DeveloperPreviewData.worktree("/Users/dev/notes", branch: "trunk", main: true)
        other.repositoryRoot = "/Users/dev/notes"
        var detachedMain = DeveloperPreviewData.worktree("/Users/dev/tools", branch: "main", main: true)
        detachedMain.repositoryRoot = "/Users/dev/tools"
        detachedMain.branch = nil
        let branches = WorktreeRemoval.mainBranches(DeveloperPreviewData.update.snapshot.worktrees + [other, detachedMain])
        #expect(branches == ["/Users/dev/shop": "main", "/Users/dev/notes": "trunk"])
    }

    @Test func panelRowsCarryTheBranchOnlyWhereItMayGo() throws {
        let rows = DeveloperRows(update: DeveloperPreviewData.update, query: "")
        // Clean and idle on its own branch: offered. Busy with changes, and the main worktree: not.
        #expect(rows.worktrees.first { $0.id.hasSuffix("checkout") }?.branchToRemove == "fix/checkout")
        #expect(rows.worktrees.first { $0.id.hasSuffix("infra") }?.branchToRemove == "chore/infra")
        #expect(rows.worktrees.first { $0.id.hasSuffix("search") }?.branchToRemove == nil)
        #expect(rows.worktrees.first { $0.id == "/Users/dev/shop" }?.branchToRemove == nil)
        // The main worktree's branch stays protected while the search hides the main worktree's row.
        var update = DeveloperPreviewData.update
        update.snapshot.worktrees[0].branch = "fix/checkout"
        update.snapshot.worktrees[0].isDefaultBranch = false
        let filtered = DeveloperRows(update: update, query: "shop-wt/checkout").worktrees
        #expect(filtered.map(\.id) == ["/Users/dev/shop-wt/checkout"] && filtered.first?.branchToRemove == nil)
        #expect(DeveloperAreaRows(update: update, finished: [], query: "shop-wt/checkout").mainBranches["/Users/dev/shop"] == "fix/checkout")
    }

    @Test func theCardListsBothCommandLinesAndNothingForced() {
        let action = DeveloperAction.removeWorktreeAndBranch(path: path, branch: "feat/old", repositoryRoot: root)
        let card = Confirmation.of(action)
        #expect(card.title == "Remove worktree and branch?" && card.irreversible && card.verb == "Remove")
        #expect(Array(card.lines.prefix(2)) == ["git -C /Users/dev/shop-wt/old worktree remove /Users/dev/shop-wt/old", "git -C /Users/dev/shop branch -d feat/old"])
        #expect(action.needsConfirmation && !action.needsSecondConfirmation && Confirmation.second(action) == nil)
        #expect(action.id != DeveloperAction.removeWorktree(path: path, branch: "feat/old").id)
        let steps = DeveloperActions.worktreeAndBranchSteps(path: path, branch: "feat/old", repositoryRoot: root)
        #expect(steps == [["-C", path, "worktree", "remove", path], ["-C", root, "branch", "-d", "feat/old"]])
        #expect(!steps.joined().contains { $0 == "-D" || $0 == "--force" || $0 == "-f" })
    }

    @Test func theWorktreeGoesFirstThenTheBranch() throws {
        let git = ScriptedGit()
        try DeveloperActions.removeWorktreeAndBranch(path: path, branch: "feat/old", repositoryRoot: root, git: "/usr/bin/git", runner: git)
        #expect(git.calls == DeveloperActions.worktreeAndBranchSteps(path: path, branch: "feat/old", repositoryRoot: root))
    }

    @Test func aRefusedWorktreeLeavesTheBranchAlone() {
        let git = ScriptedGit(failing: "worktree", message: "fatal: '/Users/dev/shop-wt/old' contains modified or untracked files, use --force to delete it")
        #expect(throws: CommandError.self) {
            try DeveloperActions.removeWorktreeAndBranch(path: path, branch: "feat/old", repositoryRoot: root, git: "/usr/bin/git", runner: git)
        }
        #expect(git.calls.count == 1 && git.calls.first?.contains("worktree") == true)
    }

    @Test func aRefusedBranchIsReportedInGitsWordsAndNotRetried() {
        let said = "error: the branch 'feat/old' is not fully merged."
        let git = ScriptedGit(failing: "branch", message: said + "\n")
        do {
            try DeveloperActions.removeWorktreeAndBranch(path: path, branch: "feat/old", repositoryRoot: root, git: "/usr/bin/git", runner: git)
            Issue.record("the refused branch was not reported")
        } catch {
            #expect("\(error)" == "The worktree was removed; git kept branch feat/old: " + said)
        }
        // Two calls and no third: nothing is tried again, with force or without.
        #expect(git.calls.count == 2 && !git.calls.joined().contains { $0 == "-D" || $0 == "--force" })
    }

    @Test func theCardsCheckboxSwitchesBetweenKeepingAndDeletingTheBranch() async {
        let feed = PreviewDeveloperFeed()
        let vm = DeveloperViewModel(feed: feed)
        vm.receive(DeveloperPreviewData.update)
        let checkout = "/Users/dev/shop-wt/checkout"
        vm.pending = .removeWorktree(path: checkout, branch: "fix/checkout")
        #expect(vm.pendingBranchOption?.label == "Also delete branch fix/checkout" && vm.pendingBranchOption?.isOn == false)
        vm.pendingBranchOption?.set(true)
        #expect(vm.pending == .removeWorktreeAndBranch(path: checkout, branch: "fix/checkout", repositoryRoot: root))
        #expect(vm.pendingBranchOption?.isOn == true && vm.pendingConfirmation?.lines.contains("git -C /Users/dev/shop branch -d fix/checkout") == true)
        vm.pendingBranchOption?.set(false)
        #expect(vm.pending == .removeWorktree(path: checkout, branch: "fix/checkout"))
        vm.setPendingRemovesBranch(true)
        #expect(feed.actions.isEmpty)
        await vm.confirm()
        #expect(feed.actions == [.removeWorktreeAndBranch(path: checkout, branch: "fix/checkout", repositoryRoot: root)] && vm.pending == nil)
    }

    @Test func noCheckboxWhereTheBranchMayNotGo() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        vm.receive(DeveloperPreviewData.update)
        // A worktree with changes, a container action, and nothing pending.
        vm.pending = .removeWorktreeDiscardingChanges(path: "/Users/dev/shop-wt/search", branch: "feat/search", changedFiles: 3)
        #expect(vm.pendingBranchOption == nil)
        vm.pending = .removeWorktree(path: "/Users/dev/shop-wt/search", branch: "feat/search")
        vm.setPendingRemovesBranch(true)
        #expect(vm.pendingBranchOption == nil && vm.pending == .removeWorktree(path: "/Users/dev/shop-wt/search", branch: "feat/search"))
        vm.pending = .stopContainer(id: "d", name: "shop-db", runtime: DeveloperPreviewData.runtime)
        #expect(vm.pendingBranchOption == nil)
        vm.cancelPending()
        #expect(vm.pendingBranchOption == nil && !vm.pendingRemovesBranch)
    }
}
