import Foundation

/// What `git status --porcelain=v2 --branch -z` says about one worktree.
public struct GitStatus: Sendable, Equatable, Codable {
    /// Branch name, or nil when HEAD is detached.
    public var branch: String?
    /// The commit HEAD points at, or nil in a repository with no commits yet.
    public var headOID: String?
    /// The upstream branch, such as `origin/main`, when one is set.
    public var upstream: String?
    /// Commits on this branch that the upstream does not have. Nil without an upstream.
    public var ahead: Int?
    /// Commits on the upstream that this branch does not have. Nil without an upstream.
    public var behind: Int?
    /// Entries with a staged change (index differs from HEAD).
    public var staged: Int
    /// Entries with an unstaged change (worktree differs from the index).
    public var unstaged: Int
    /// Untracked entries (a new folder counts once, as `git status` lists it).
    public var untracked: Int
    /// Entries with a merge conflict.
    public var conflicted: Int
    /// Every entry `git status` lists, ignored files excluded. One file staged and
    /// modified again counts once, as it is one line in the porcelain output.
    public var changedEntries: Int

    /// An empty status, for building one up.
    public init(branch: String? = nil, headOID: String? = nil, upstream: String? = nil, ahead: Int? = nil,
                behind: Int? = nil, staged: Int = 0, unstaged: Int = 0, untracked: Int = 0, conflicted: Int = 0,
                changedEntries: Int = 0) {
        self.branch = branch; self.headOID = headOID; self.upstream = upstream; self.ahead = ahead
        self.behind = behind; self.staged = staged; self.unstaged = unstaged; self.untracked = untracked
        self.conflicted = conflicted; self.changedEntries = changedEntries
    }

    /// Parses NUL-separated porcelain v2 output. Unknown lines are skipped, so a
    /// newer git that adds headers does not break the count.
    public static func parse(porcelainV2 output: String) -> GitStatus {
        var status = GitStatus()
        let tokens = output.split(separator: "\0", omittingEmptySubsequences: false)
        var i = 0
        while i < tokens.count {
            let line = tokens[i]
            i += 1
            guard let kind = line.first else { continue }
            switch kind {
            case "#":
                parseHeader(line, into: &status)
            case "1", "2":
                status.changedEntries += 1
                // "1 XY …" ; X is the index state, Y the worktree state, "." means unchanged.
                let fields = line.split(separator: " ", maxSplits: 2)
                if fields.count >= 2, fields[1].count == 2 {
                    let xy = Array(fields[1])
                    if xy[0] != "." { status.staged += 1 }
                    if xy[1] != "." { status.unstaged += 1 }
                }
                // A rename or copy is followed by its original path as a separate token.
                if kind == "2" { i += 1 }
            case "u":
                status.changedEntries += 1
                status.conflicted += 1
            case "?":
                status.changedEntries += 1
                status.untracked += 1
            default:
                continue    // "!" (ignored) and anything unknown
            }
        }
        return status
    }

    private static func parseHeader(_ line: Substring, into status: inout GitStatus) {
        let parts = line.split(separator: " ", maxSplits: 2)
        guard parts.count == 3 else { return }
        let value = String(parts[2])
        switch parts[1] {
        case "branch.oid":
            status.headOID = value == "(initial)" ? nil : value
        case "branch.head":
            status.branch = value == "(detached)" ? nil : value
        case "branch.upstream":
            status.upstream = value
        case "branch.ab":
            // "+3 -1"
            let numbers = value.split(separator: " ")
            if numbers.count == 2, let a = Int(numbers[0].dropFirst()), let b = Int(numbers[1].dropFirst()) {
                status.ahead = a; status.behind = b
            }
        default:
            break
        }
    }
}

/// One entry of `git worktree list --porcelain -z`.
public struct GitWorktreeEntry: Sendable, Equatable, Codable {
    /// Absolute path of the worktree.
    public var path: String
    /// Commit checked out.
    public var head: String?
    /// Short branch name (`feat/x`), or nil when detached or bare.
    public var branch: String?
    /// True for a bare repository's own entry.
    public var isBare: Bool
    /// True when HEAD is detached.
    public var isDetached: Bool
    /// True when the worktree is locked against pruning.
    public var isLocked: Bool
    /// Git considers the worktree's folder gone and would prune it.
    public var isPrunable: Bool

    /// A worktree entry.
    public init(path: String, head: String? = nil, branch: String? = nil, isBare: Bool = false,
                isDetached: Bool = false, isLocked: Bool = false, isPrunable: Bool = false) {
        self.path = path; self.head = head; self.branch = branch; self.isBare = isBare
        self.isDetached = isDetached; self.isLocked = isLocked; self.isPrunable = isPrunable
    }

    /// Parses NUL-separated output; records end with an empty field. The first
    /// record is always the main worktree (or the bare repository).
    public static func parse(porcelain output: String) -> [GitWorktreeEntry] {
        var entries: [GitWorktreeEntry] = []
        var current: GitWorktreeEntry?
        for field in output.split(separator: "\0", omittingEmptySubsequences: false) {
            if field.isEmpty {
                if let entry = current { entries.append(entry) }
                current = nil
                continue
            }
            if field.hasPrefix("worktree ") {
                if let entry = current { entries.append(entry) }
                current = GitWorktreeEntry(path: String(field.dropFirst("worktree ".count)))
                continue
            }
            guard current != nil else { continue }
            if field.hasPrefix("HEAD ") {
                current?.head = String(field.dropFirst(5))
            } else if field.hasPrefix("branch ") {
                let ref = field.dropFirst(7)
                current?.branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : String(ref)
            } else if field == "bare" {
                current?.isBare = true
            } else if field == "detached" {
                current?.isDetached = true
            } else if field == "locked" || field.hasPrefix("locked ") {
                current?.isLocked = true
            } else if field == "prunable" || field.hasPrefix("prunable ") {
                current?.isPrunable = true
            }
        }
        if let entry = current { entries.append(entry) }
        return entries
    }
}

/// A local branch tip as `git for-each-ref` lists it.
public struct GitBranchTip: Sendable, Equatable {
    /// Branch name without `refs/heads/`.
    public var name: String
    /// Commit the branch points at.
    public var oid: String
    /// Committer time of the tip commit.
    public var committedAt: Date

    /// A branch tip.
    public init(name: String, oid: String, committedAt: Date) {
        self.name = name; self.oid = oid; self.committedAt = committedAt
    }

    /// The format string the parser expects: refname, object name and committer
    /// time, separated by NUL bytes written as `%00`.
    public static let format = "%(refname)%00%(objectname)%00%(committerdate:unix)"

    /// Parses one record per line in `format`.
    public static func parse(_ output: String) -> [GitBranchTip] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0].hasPrefix("refs/heads/"), let seconds = TimeInterval(parts[2]) else { return nil }
            return GitBranchTip(name: String(parts[0].dropFirst("refs/heads/".count)), oid: String(parts[1]),
                                committedAt: Date(timeIntervalSince1970: seconds))
        }
    }
}
