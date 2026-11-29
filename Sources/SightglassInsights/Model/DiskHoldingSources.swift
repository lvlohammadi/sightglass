import Foundation

extension DiskHolding {
    /// A worktree as the developer module sized it. Its processes count as activity, and so
    /// does its last commit.
    public static func worktree(path: String, title: String, bytes: UInt64, measuredAt: Date, lastCommit: Date?) -> DiskHolding {
        DiskHolding(entity: .worktree(path: path, title: title), bytes: Double(bytes), measuredAt: measuredAt,
                    worktreePath: path, lastActivity: lastCommit)
    }

    /// A dependency folder (`node_modules`, `.venv`, `target` …) as the packages module sized it,
    /// by its own path. Activity is the processes of the worktree it sits in, when one is known,
    /// and the folder's own last use.
    public static func dependencyFolder(path: String, title: String, bytes: UInt64, measuredAt: Date,
                                        inWorktree worktreePath: String?, lastUsed: Date?) -> DiskHolding {
        DiskHolding(entity: .worktree(path: path, title: title), bytes: Double(bytes), measuredAt: measuredAt,
                    worktreePath: worktreePath, lastActivity: lastUsed)
    }

    /// The deepest of `worktrees` that holds `path`, or nil.
    public static func enclosingWorktree(of path: String, in worktrees: [String]) -> String? {
        worktrees.filter { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }.max { $0.count < $1.count }
    }
}
