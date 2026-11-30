import Foundation
import SightglassEngine
import Synchronization

/// Finds repositories in folders the user added and in the working directories of running processes.
public enum RepositoryDiscovery {
    /// Folder names never descended into while scanning a user folder.
    static let skipped: Set<String> = ["node_modules", "Library", "Pods", "DerivedData", "vendor", "target", "build", "dist"]

    /// Top folders of worktrees found under `folders`, at most `maxDepth` levels down.
    /// A folder that is itself in a worktree counts. Hidden folders and the names in
    /// `skipped` are not entered, and the walk stops after `entryLimit` folders.
    public static func worktreeRoots(inFolders folders: [String], maxDepth: Int = 3, entryLimit: Int = 20_000,
                                     files: any FileProbing = SystemFileProbe()) -> [String] {
        var found: [String] = []
        var visited = 0
        var resolver = WorktreeResolver(files: files)
        for folder in folders {
            let root = Paths.real(folder)
            if let containing = resolver.worktree(for: root) { found.append(containing.path); continue }
            var stack: [(String, Int)] = [(root, 0)]
            while let (dir, depth) = stack.popLast(), visited < entryLimit {
                visited += 1
                if files.kind(atPath: dir + "/.git") != nil { found.append(dir); continue }
                guard depth < maxDepth,
                      let children = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
                for child in children.sorted().reversed() where !child.hasPrefix(".") && !skipped.contains(child) {
                    let path = dir + "/" + child
                    if files.kind(atPath: path) == .directory { stack.append((path, depth + 1)) }
                }
            }
        }
        return found
    }

    /// Package managers that are git checkouts themselves. Services they start run
    /// from there, but they are not projects; a user folder can still add them.
    static let toolPrefixes = ["/opt/homebrew", "/usr/local/Homebrew", "/opt/local"]

    /// Top folders of the worktrees running processes are in. A repository whose
    /// top folder is the home folder (a dot-files repository) is left out: every
    /// process started from home would otherwise look like part of it. So are
    /// the package managers in `toolPrefixes`.
    public static func worktreeRoots(fromWorkingDirectories directories: [String],
                                     resolver: inout WorktreeResolver,
                                     home: String = NSHomeDirectory()) -> [String] {
        var roots = Set<String>()
        for directory in directories {
            guard let ref = resolver.worktree(for: directory), ref.path != home,
                  !toolPrefixes.contains(where: { Paths.contains($0, ref.path) }) else { continue }
            roots.insert(ref.path)
        }
        return roots.sorted()
    }
}

/// Reads the state of every worktree of the repositories it is pointed at.
public struct WorktreeScanner: Sendable {
    /// The git reader used for every call.
    public let git: GitReader
    /// Where sizes are cached.
    public let sizes: WorktreeSizeCache
    /// How many `git status` calls run at once.
    public var concurrency = 4

    /// A scanner that reads with `git` and sizes with `sizes`.
    public init(git: GitReader, sizes: WorktreeSizeCache = WorktreeSizeCache()) {
        self.git = git; self.sizes = sizes
    }

    /// The repositories `candidates` belong to, as their worktree lists. A candidate already
    /// listed by an earlier repository costs nothing more.
    public func repositories(for candidates: [String]) -> [[GitWorktreeEntry]] {
        var repositories: [[GitWorktreeEntry]] = []
        var known = Set<String>()
        for candidate in candidates.map(Paths.real) where !known.contains(candidate) {
            guard let entries = try? git.worktrees(at: candidate), !entries.isEmpty else { continue }
            let normalized = entries.map { e -> GitWorktreeEntry in var e = e; e.path = Paths.real(e.path); return e }
            if normalized.contains(where: { known.contains($0.path) }) { continue }
            for e in normalized { known.insert(e.path) }
            known.insert(candidate)
            repositories.append(normalized)
        }
        return repositories
    }

    /// Every worktree of the repositories found from `candidates`, with git state and cached size.
    /// Worktrees inside `excluded` are never read (no `git status` runs there), even when
    /// their repository was found from somewhere else.
    public func scan(candidates: [String], measureSizes: Bool = true, policy: StatusPolicy? = nil,
                     excluded: [String] = []) async -> [Worktree] {
        let outside: (String) -> Bool = { path in !excluded.contains { Paths.contains($0, path) } }
        let repos = repositories(for: candidates.filter(outside))
        var result: [Worktree] = []
        for entries in repos {
            result += await read(repository: entries, measureSizes: measureSizes, policy: policy, excluded: excluded)
        }
        return result.sorted { ($0.repository, $0.isMain ? 0 : 1, $0.path) < ($1.repository, $1.isMain ? 0 : 1, $1.path) }
    }

    /// Reads one repository: one branch listing and merge check for the repository, one status per worktree.
    ///
    /// With a `policy`, only the worktrees it picks get a fresh `git status`; the others
    /// keep their cached status (shown as an estimate) until their turn comes.
    public func read(repository entries: [GitWorktreeEntry], measureSizes: Bool = true,
                     policy: StatusPolicy? = nil, excluded: [String] = []) async -> [Worktree] {
        let outside: (String) -> Bool = { path in !excluded.contains { Paths.contains($0, path) } }
        guard let first = entries.first else { return [] }
        let root = first.path
        let name: String = {
            let last = (root as NSString).lastPathComponent
            return first.isBare && last.hasSuffix(".git") ? String(last.dropLast(4)) : last
        }()
        let live = entries.filter { !$0.isBare && !$0.isPrunable && outside($0.path) }
        guard let anchor = live.first?.path else { return [] }

        let tips = (try? git.branchTips(at: anchor)) ?? []
        let tipByName = Dictionary(tips.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let remoteDefault = (try? git.remoteDefaultBranch(at: anchor)) ?? nil
        let remoteName = remoteDefault.flatMap { ref in ref.split(separator: "/", maxSplits: 1).last.map(String.init) }
        let localDefault = ([remoteName].compactMap { $0 } + ["main", "master", "trunk"]).first { tipByName[$0] != nil }
        var mergedSets: [(ref: String, branches: Set<String>)] = []
        for ref in [localDefault, remoteDefault].compactMap({ $0 }) {
            if let set = try? git.branchesMerged(into: ref, at: anchor) { mergedSets.append((ref, set)) }
        }

        let due = policy.map { p in live.filter { p.isDue($0.path) } } ?? live
        var statuses = await withTaskGroup(of: (String, Result<GitStatus, GitError>).self) { group in
            var results: [String: Result<GitStatus, GitError>] = [:]
            var pending = due.makeIterator()
            func addNext() {
                guard let entry = pending.next() else { return }
                group.addTask(priority: .utility) { [git] in
                    do { return (entry.path, .success(try git.status(at: entry.path))) }
                    catch let error as GitError { return (entry.path, .failure(error)) }
                    catch { return (entry.path, .failure(GitError("\(error)"))) }
                }
            }
            for _ in 0..<max(1, concurrency) { addNext() }
            for await (path, result) in group {
                results[path] = result
                addNext()
            }
            return results
        }
        var stale = Set<String>()
        if let policy {
            for (path, result) in statuses { policy.store(result, for: path) }
            for entry in live where statuses[entry.path] == nil {
                if let cached = policy.cached(entry.path) { statuses[entry.path] = cached; stale.insert(entry.path) }
            }
        }

        var worktrees: [Worktree] = []
        for (index, entry) in entries.enumerated() where !entry.isBare && outside(entry.path) {
            var w = Worktree(path: entry.path, repository: name, repositoryRoot: root, isMain: index == 0,
                             branch: entry.branch, head: entry.head, isDetached: entry.isDetached,
                             isLocked: entry.isLocked, isPrunable: entry.isPrunable,
                             changedFiles: .unavailable(String(localized: "Not read", bundle: .sightglass)), changes: nil, upstream: nil,
                             ahead: .unavailable(String(localized: "Not read", bundle: .sightglass)), behind: .unavailable(String(localized: "Not read", bundle: .sightglass)),
                             lastCommit: .unavailable(String(localized: "Not read", bundle: .sightglass)), defaultBranch: localDefault ?? remoteDefault,
                             isDefaultBranch: false, merged: .unavailable(String(localized: "Not read", bundle: .sightglass)), mergedInto: [],
                             size: .unavailable(String(localized: "Not measured", bundle: .sightglass)), sizeMeasuredAt: nil, activity: .none)
            if entry.isPrunable {
                let gone = "The worktree's folder is missing; git would prune it"
                w.changedFiles = .unavailable(gone); w.ahead = .unavailable(gone); w.behind = .unavailable(gone)
                w.lastCommit = .unavailable(gone); w.merged = .unavailable(gone); w.size = .unavailable(gone)
                worktrees.append(w)
                continue
            }

            switch statuses[entry.path] {
            case .success(let status):
                w.changes = status
                w.changedFiles = stale.contains(entry.path) ? .estimated(status.changedEntries) : .measured(status.changedEntries)
                w.branch = status.branch ?? entry.branch
                w.head = status.headOID ?? entry.head
                w.upstream = status.upstream
                if w.branch == nil {
                    w.ahead = .unavailable(String(localized: "Detached HEAD has no upstream", bundle: .sightglass)); w.behind = w.ahead
                } else if let ahead = status.ahead, let behind = status.behind {
                    w.ahead = stale.contains(entry.path) ? .estimated(ahead) : .measured(ahead)
                    w.behind = stale.contains(entry.path) ? .estimated(behind) : .measured(behind)
                } else if status.upstream != nil {
                    w.ahead = .unavailable(String(localized: "The upstream branch is gone", bundle: .sightglass)); w.behind = w.ahead
                } else {
                    w.ahead = .unavailable(String(localized: "No upstream branch", bundle: .sightglass)); w.behind = w.ahead
                }
            case .failure(let error):
                w.changedFiles = .unavailable(error.message); w.ahead = .unavailable(error.message); w.behind = w.ahead
            case nil:
                let waiting = "Waiting for its turn to be read"
                w.changedFiles = .unavailable(waiting); w.ahead = .unavailable(waiting); w.behind = .unavailable(waiting)
            }

            if let branch = w.branch, let tip = tipByName[branch] {
                w.lastCommit = .measured(tip.committedAt)
            } else if w.head == nil {
                w.lastCommit = .unavailable(String(localized: "No commits yet", bundle: .sightglass))
            } else if let time = try? git.headCommitTime(at: entry.path) {
                w.lastCommit = .measured(time)
            } else {
                w.lastCommit = .unavailable(String(localized: "Could not read the last commit", bundle: .sightglass))
            }

            if let branch = w.branch {
                if branch == localDefault || (localDefault == nil && branch == remoteName) {
                    w.isDefaultBranch = true
                    w.merged = .unavailable(String(localized: "This is the default branch", bundle: .sightglass))
                } else if mergedSets.isEmpty {
                    w.merged = .unavailable(String(localized: "No default branch found (no origin/HEAD, main, master or trunk)", bundle: .sightglass))
                } else {
                    w.mergedInto = mergedSets.filter { $0.branches.contains(branch) }.map(\.ref)
                    w.merged = .measured(!w.mergedInto.isEmpty)
                }
            } else {
                w.merged = .unavailable(String(localized: "Detached HEAD is not a branch", bundle: .sightglass))
            }

            if measureSizes {
                let (size, at) = sizes.size(of: entry.path)
                w.size = size; w.sizeMeasuredAt = at
            }
            worktrees.append(w)
        }
        return worktrees
    }
}

/// Decides which worktrees get a fresh `git status` on a poll, and keeps the last
/// status of the others, so a machine with a hundred worktrees does not run a
/// hundred `git status` calls every poll.
///
/// A worktree is due when it is active (a process runs in it) and has never been
/// read or `activeInterval` has passed; when its index or HEAD file
/// changed since the last read (a commit, checkout, stage or reset); or when it has
/// never been read or `idleInterval` has passed. Idle worktrees are read at most
/// `idleBudget` per poll, never-read and oldest first; active and changed ones are
/// never held back.
public final class StatusPolicy: Sendable {
    struct Entry: Sendable { var result: Result<GitStatus, GitError>; var at: Date; var stamp: String }
    struct State: Sendable {
        var entries: [String: Entry] = [:]
        var active: Set<String> = []
        var idleGranted: Set<String> = []
        var now = Date()
    }

    /// Seconds between reads of a worktree with a process in it.
    public let activeInterval: TimeInterval
    /// Seconds between reads of an idle worktree.
    public let idleInterval: TimeInterval
    /// Idle worktrees read per poll at most.
    public let idleBudget: Int
    private let state = Mutex(State())
    private let stamp: @Sendable (String) -> String

    /// A policy; `stamp` returns a value that changes when a worktree's index or HEAD changes.
    public init(activeInterval: TimeInterval = 15, idleInterval: TimeInterval = 300, idleBudget: Int = 8,
                stamp: @escaping @Sendable (String) -> String = StatusPolicy.gitStamp) {
        self.activeInterval = activeInterval; self.idleInterval = idleInterval; self.idleBudget = idleBudget
        self.stamp = stamp
    }

    /// Starts a poll: `active` are worktrees with processes in them, `candidates` every live worktree.
    public func begin(now: Date = Date(), active: Set<String>, candidates: [String]) {
        state.withLock { s in
            s.now = now
            s.active = active
            // Pick this poll's idle reads up front, oldest first, within the budget.
            let idle = candidates.filter { path in
                guard !active.contains(path) else { return false }
                guard let e = s.entries[path] else { return true }
                return now.timeIntervalSince(e.at) >= idleInterval
            }.sorted { (s.entries[$0]?.at ?? .distantPast) < (s.entries[$1]?.at ?? .distantPast) }
            s.idleGranted = Set(idle.prefix(idleBudget))
        }
    }

    /// True when `path` should be read on this poll.
    public func isDue(_ path: String) -> Bool {
        let current = stamp(path)
        return state.withLock { s in
            guard let e = s.entries[path] else { return s.active.contains(path) || s.idleGranted.contains(path) }
            if e.stamp != current { return true }
            if s.active.contains(path) { return s.now.timeIntervalSince(e.at) >= activeInterval }
            return s.idleGranted.contains(path)
        }
    }

    func store(_ result: Result<GitStatus, GitError>, for path: String) {
        let current = stamp(path)
        state.withLock { s in s.entries[path] = Entry(result: result, at: s.now, stamp: current) }
    }

    func cached(_ path: String) -> Result<GitStatus, GitError>? { state.withLock { $0.entries[path]?.result } }

    /// Modification times of the worktree's index and HEAD, found through its `.git` file or folder.
    public static func gitStamp(_ worktree: String) -> String {
        var gitDir = worktree + "/.git"
        var st = stat()
        if lstat(gitDir, &st) == 0, st.st_mode & S_IFMT == S_IFREG,
           let text = try? String(contentsOfFile: gitDir, encoding: .utf8),
           let line = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("gitdir:") }) {
            let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            gitDir = path.hasPrefix("/") ? path : worktree + "/" + path
        }
        func mtime(_ p: String) -> String {
            var s = stat()
            guard stat(p, &s) == 0 else { return "-" }
            return "\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)"
        }
        return mtime(gitDir + "/index") + "|" + mtime(gitDir + "/HEAD")
    }
}
