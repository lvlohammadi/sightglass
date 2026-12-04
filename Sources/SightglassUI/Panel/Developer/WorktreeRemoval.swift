import Foundation
import SightglassDeveloper

/// How a worktree can be removed, decided in one place for the panel rows and the area's table,
/// so both offer the same thing for the same worktree.
enum WorktreeRemoval: Equatable {
    /// Clean and idle: `git worktree remove`, one confirmation.
    case plain
    /// Uncommitted changes are the only obstacle: `git worktree remove --force`, two confirmations.
    case discardingChanges(changedFiles: Int)
    /// Git still lists it but its folder is gone: only git's record is removed.
    case missing
    /// Not offered, with the reason shown in its place.
    case blocked(String)

    /// What removing `worktree` needs. `busy` is true when a process or an agent session runs in it.
    static func of(_ worktree: Worktree, busy: Bool) -> WorktreeRemoval {
        if worktree.isMain { return .blocked(String(localized: "The main worktree holds the repository")) }
        if worktree.isLocked { return .blocked(String(localized: "Locked")) }
        if worktree.isPrunable { return .missing }
        if busy { return .blocked(String(localized: "Something is running in it")) }
        // Removal needs a measured count: an unread or cached one is not enough to delete on.
        guard let changed = worktree.changedFiles.value, !worktree.changedFiles.isEstimated else {
            return .blocked(String(localized: "Changes not read yet"))
        }
        return changed > 0 ? .discardingChanges(changedFiles: changed) : .plain
    }

    /// The action to ask confirmation for, or nil when removal is not offered.
    func action(path: String, branch: String?, repositoryRoot: String) -> DeveloperAction? {
        switch self {
        case .plain: .removeWorktree(path: path, branch: branch)
        case .discardingChanges(let changedFiles): .removeWorktreeDiscardingChanges(path: path, branch: branch, changedFiles: changedFiles)
        case .missing: .removeMissingWorktree(path: path, repositoryRoot: repositoryRoot)
        case .blocked: nil
        }
    }

    /// The branch "Remove worktree and branch…" would delete after the worktree, or nil when that
    /// is not offered. Offered only for a plain removal (clean, idle, measured) of a worktree on a
    /// branch that is neither the repository's default nor the one its main worktree has checked out.
    static func branchRemoved(with worktree: Worktree, removal: WorktreeRemoval, mainBranch: String?) -> String? {
        guard removal == .plain, let branch = worktree.branch, !worktree.isDefaultBranch,
              branch != worktree.defaultBranch, branch != mainBranch else { return nil }
        return branch
    }

    /// The branch each repository's main worktree has checked out, by repository root.
    static func mainBranches(_ worktrees: [Worktree]) -> [String: String] {
        var branches: [String: String] = [:]
        for worktree in worktrees where worktree.isMain {
            if let branch = worktree.branch { branches[worktree.repositoryRoot] = branch }
        }
        return branches
    }

    /// Why removal is not offered, or nil when it is.
    var blockedReason: String? {
        if case .blocked(let reason) = self { reason } else { nil }
    }
}
