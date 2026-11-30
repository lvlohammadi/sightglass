import Foundation
import SightglassEngine

/// One git worktree and its state.
public struct Worktree: Sendable, Codable, Equatable, Identifiable {
    /// Absolute path of the worktree's top folder.
    public var path: String
    /// Repository name: the main worktree's folder name.
    public var repository: String
    /// Path of the main worktree (or bare repository). Worktrees with the same value share one repository.
    public var repositoryRoot: String
    /// True for the repository's main worktree, false for one added with `git worktree add`.
    public var isMain: Bool
    /// Checked-out branch, nil when detached.
    public var branch: String?
    /// The commit HEAD points at.
    public var head: String?
    /// True when HEAD is detached.
    public var isDetached: Bool
    /// True when the worktree is locked against pruning.
    public var isLocked: Bool
    /// Git considers the folder gone.
    public var isPrunable: Bool

    /// Entries `git status` lists (staged, unstaged, untracked and conflicted; ignored files excluded).
    public var changedFiles: Reading<Int>
    /// The breakdown of `changedFiles`, when it was read.
    public var changes: GitStatus?
    /// Upstream branch, such as `origin/feat/x`.
    public var upstream: String?
    /// Commits the upstream does not have.
    public var ahead: Reading<Int>
    /// Commits on the upstream this branch does not have. As of the last fetch: Sightglass never fetches.
    public var behind: Reading<Int>
    /// Committer time of HEAD.
    public var lastCommit: Reading<Date>
    /// The default branch the merge check used, such as `main`.
    public var defaultBranch: String?
    /// True when the branch is the default branch itself.
    public var isDefaultBranch: Bool
    /// True when the branch tip is reachable from the default branch (what `git branch --merged` reports).
    public var merged: Reading<Bool>
    /// The refs the branch is merged into, such as `main` and `origin/main`.
    public var mergedInto: [String]
    /// Allocated size on disk, hard links counted once. Measured lazily; estimated once stale.
    public var size: Reading<UInt64>
    /// When `size` was measured.
    public var sizeMeasuredAt: Date?
    /// Processes, ports and containers started from this worktree.
    public var activity: WorktreeActivity
    /// Xcode DerivedData folders whose workspace is in this worktree.
    public var derivedData: [String] = []
    /// Their total size, kept apart from `size` (which is the worktree folder alone, as `du` sees it).
    public var derivedDataSize: Reading<UInt64> = .unavailable(String(localized: "Not looked for", bundle: .sightglass))

    /// The path.
    public var id: String { path }

    /// "sightglass / feat/developer".
    public var title: String {
        guard let branch else { return "\(repository) / \(head.map { String($0.prefix(7)) } ?? "detached")" }
        return "\(repository) / \(branch)"
    }

    /// A value with every field given.
    public init(path: String, repository: String, repositoryRoot: String, isMain: Bool, branch: String? = nil, head: String? = nil, isDetached: Bool, isLocked: Bool, isPrunable: Bool, changedFiles: Reading<Int>, changes: GitStatus? = nil, upstream: String? = nil, ahead: Reading<Int>, behind: Reading<Int>, lastCommit: Reading<Date>, defaultBranch: String? = nil, isDefaultBranch: Bool, merged: Reading<Bool>, mergedInto: [String], size: Reading<UInt64>, sizeMeasuredAt: Date? = nil, activity: WorktreeActivity, derivedData: [String] = [], derivedDataSize: Reading<UInt64> = .unavailable(String(localized: "Not looked for", bundle: .sightglass))) {
        self.path = path
        self.repository = repository
        self.repositoryRoot = repositoryRoot
        self.isMain = isMain
        self.branch = branch
        self.head = head
        self.isDetached = isDetached
        self.isLocked = isLocked
        self.isPrunable = isPrunable
        self.changedFiles = changedFiles
        self.changes = changes
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.lastCommit = lastCommit
        self.defaultBranch = defaultBranch
        self.isDefaultBranch = isDefaultBranch
        self.merged = merged
        self.mergedInto = mergedInto
        self.size = size
        self.sizeMeasuredAt = sizeMeasuredAt
        self.activity = activity
        self.derivedData = derivedData
        self.derivedDataSize = derivedDataSize
    }
}

/// What is running from a worktree.
public struct WorktreeActivity: Sendable, Codable, Equatable {
    /// A process whose working directory is inside the worktree.
    public struct Process: Sendable, Codable, Equatable {
        /// Process id.
        public var pid: Int32
        /// Executable name.
        public var name: String
        /// The engine's owner for the process (app, agent session, runtime …).
        public var owner: String?
        /// The parent process, so the processes can be drawn as a tree; nil when not read.
        public var parentPid: Int32? = nil
        /// A process entry.
        public init(pid: Int32, name: String, owner: String?, parentPid: Int32? = nil) {
            self.pid = pid; self.name = name; self.owner = owner; self.parentPid = parentPid
        }
    }

    /// A container tied to the worktree, and how the tie was made.
    public struct Container: Sendable, Codable, Equatable {
        /// Container id.
        public var id: String
        /// Container name.
        public var name: String
        /// `compose-working-dir` (measured) or `bind-mount` (an estimate: the container only mounts a folder from here).
        public var basis: String
        /// A container entry.
        public init(id: String, name: String, basis: String) { self.id = id; self.name = name; self.basis = basis }
    }

    /// Processes whose working directory is inside the worktree.
    public var processes: [Process]
    /// Ports those processes listen on.
    public var ports: [ListeningPort]
    /// Containers started from the worktree.
    public var containers: [Container]

    /// Nothing running.
    public static let none = WorktreeActivity(processes: [], ports: [], containers: [])

    /// Activity made of these parts.
    public init(processes: [Process], ports: [ListeningPort], containers: [Container]) {
        self.processes = processes; self.ports = ports; self.containers = containers
    }
}

/// Path helpers shared by discovery and mapping.
enum Paths {
    /// The canonical path with symbolic links resolved (`/tmp` → `/private/tmp`), or the input when it does not exist.
    static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// True when `path` is `root` or inside it, on a path-component boundary.
    static func contains(_ root: String, _ path: String) -> Bool {
        guard path.hasPrefix(root) else { return false }
        if path.count == root.count || root == "/" { return true }
        return path[path.index(path.startIndex, offsetBy: root.count)] == "/"
    }

    /// The deepest root that contains `path`, so a worktree nested inside another wins.
    static func deepest(containing path: String, in roots: [String]) -> String? {
        roots.filter { contains($0, path) }.max { $0.count < $1.count }
    }
}
