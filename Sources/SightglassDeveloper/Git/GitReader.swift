import Foundation

/// Finds a real `git` binary.
///
/// `/usr/bin/git` is never used: on a Mac without the command line tools it is
/// a stub that opens an install dialog. The tools' own copy is used instead
/// when it exists.
public enum GitLocator {
    /// Places checked, in order, after any `override`.
    public static let candidates = [
        "/opt/homebrew/bin/git",
        "/usr/local/bin/git",
        "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
    ]

    /// The first executable candidate, or nil when git is not installed.
    public static func locate(override: String? = nil,
                              isExecutable: (String) -> Bool = { access($0, X_OK) == 0 }) -> String? {
        let list = (override.map { [$0] } ?? []) + candidates
        return list.first(where: isExecutable)
    }
}

/// Why a git question could not be answered, written for a person.
public struct GitError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The reason in plain words.
    public var message: String
    /// An error with `message`.
    public init(_ message: String) { self.message = message }
    /// The message.
    public var description: String { message }
}

/// Read-only access to git repositories.
///
/// Every call runs with `--no-optional-locks` and `GIT_OPTIONAL_LOCKS=0`, so
/// `git status` never rewrites the index; with the file-system monitor turned
/// off, so no daemon is started; with `GIT_NO_LAZY_FETCH=1`, so a partial clone
/// never reaches the network; with no prompt and stdin closed. Only commands that
/// read are ever issued: `status`, `worktree list`, `for-each-ref`, `symbolic-ref`,
/// `show`. Each has a deadline after which it and its children are killed.
public struct GitReader: Sendable {
    /// Path of the git binary.
    public let executable: String
    /// Deadline for each git call.
    public var timeout: Duration
    private let runner: any CommandRunning

    /// Uses `executable`, or returns nil from `system()` when git is absent.
    public init(executable: String, runner: any CommandRunning = SystemCommandRunner(), timeout: Duration = .seconds(5)) {
        self.executable = executable; self.runner = runner; self.timeout = timeout
    }

    /// A reader for the git found by `GitLocator`, or nil when there is none.
    public static func system(timeout: Duration = .seconds(5)) -> GitReader? {
        GitLocator.locate().map { GitReader(executable: $0, timeout: timeout) }
    }

    /// Settings passed on every call. `-c` wins over the user's own configuration.
    static let safetyOptions = [
        "--no-optional-locks", "--no-pager",
        "-c", "core.fsmonitor=false",
        "-c", "gc.auto=0",
        "-c", "maintenance.auto=false",
        "-c", "color.ui=false",
    ]

    /// The environment every call gets: nothing from the caller except HOME and PATH.
    static func environment() -> [String: String] {
        let inherited = ProcessInfo.processInfo.environment
        return [
            "HOME": inherited["HOME"] ?? NSHomeDirectory(),
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "LC_ALL": "C",
            "GIT_OPTIONAL_LOCKS": "0",
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_NO_LAZY_FETCH": "1",
            "GIT_PAGER": "cat",
            "GIT_ASKPASS": "/usr/bin/false",
            "SSH_ASKPASS": "/usr/bin/false",
        ]
    }

    /// Runs one read-only git command in `directory`.
    func git(_ arguments: [String], in directory: String) throws -> CommandResult {
        let result = try runner.run(executable, Self.safetyOptions + arguments, environment: Self.environment(),
                                    directory: directory, timeout: timeout)
        if result.timedOut {
            throw GitError("git \(arguments.first ?? "") took longer than \(timeout) and was stopped")
        }
        return result
    }

    private func checked(_ arguments: [String], in directory: String) throws -> String {
        let result = try git(arguments, in: directory)
        guard result.status == 0 else {
            let message = String(decoding: result.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitError(message.isEmpty ? "git \(arguments.first ?? "") failed (\(result.status))" : message)
        }
        return result.output
    }

    /// Every worktree of the repository `directory` belongs to; the main one first.
    public func worktrees(at directory: String) throws -> [GitWorktreeEntry] {
        GitWorktreeEntry.parse(porcelain: try checked(["worktree", "list", "--porcelain", "-z"], in: directory))
    }

    /// Status of the worktree at `directory`, untracked files listed as `git status` would.
    public func status(at directory: String) throws -> GitStatus {
        GitStatus.parse(porcelainV2: try checked(["status", "--porcelain=v2", "--branch", "-z"], in: directory))
    }

    /// Local branch tips with their commit times.
    public func branchTips(at directory: String) throws -> [GitBranchTip] {
        GitBranchTip.parse(try checked(["for-each-ref", "--format=\(GitBranchTip.format)", "refs/heads/"], in: directory))
    }

    /// Local branches whose tip is reachable from `ref`: what `git branch --merged ref` lists.
    public func branchesMerged(into ref: String, at directory: String) throws -> Set<String> {
        let output = try checked(["for-each-ref", "--merged=\(ref)", "--format=%(refname)", "refs/heads/"], in: directory)
        return Set(output.split(whereSeparator: \.isNewline).compactMap { line in
            line.hasPrefix("refs/heads/") ? String(line.dropFirst("refs/heads/".count)) : nil
        })
    }

    /// The remote default branch from `refs/remotes/origin/HEAD`, as `origin/main`. Nil when unset.
    public func remoteDefaultBranch(at directory: String) throws -> String? {
        let result = try git(["symbolic-ref", "-q", "refs/remotes/origin/HEAD"], in: directory)
        guard result.status == 0 else { return nil }
        let ref = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return ref.hasPrefix("refs/remotes/") ? String(ref.dropFirst("refs/remotes/".count)) : nil
    }

    /// Committer time of HEAD, for a detached worktree that has no branch tip to look up.
    public func headCommitTime(at directory: String) throws -> Date? {
        let result = try git(["show", "-s", "--format=%ct", "HEAD"], in: directory)
        guard result.status == 0, let seconds = TimeInterval(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return Date(timeIntervalSince1970: seconds)
    }
}
