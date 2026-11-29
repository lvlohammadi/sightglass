import Foundation
import SightglassEngine

/// What a unit of work is.
public enum WorkUnitKind: String, Sendable, Codable, CaseIterable {
    case build, test, install, pull, agentSession, simulator
}

/// One process as it was seen: enough to find its counters in recorded history.
public struct ProcessIdentity: Sendable, Codable, Equatable, Hashable {
    /// Process id.
    public var pid: Int32
    /// Wall-clock start in microseconds. With `pid` it identifies the process across pid reuse.
    public var startTimeMicroseconds: UInt64
    /// Parent process id when first seen.
    public var parentPid: Int32
    /// The kernel's short name.
    public var name: String
    /// Full path of the executable, when readable.
    public var executablePath: String?
    /// The first arguments, as the engine keeps them; nil when they could not be read.
    public var arguments: [String]?
    /// Working directory, when readable.
    public var workingDirectory: String?
    /// When Sightglass first saw it.
    public var firstSeenAt: Date
    /// When Sightglass last saw it alive.
    public var lastSeenAt: Date
    /// When it exited, if it has.
    public var exitedAt: Date?
    /// True when `exitedAt` came from the kernel's exit notification; false when it is only
    /// the first time the process was found missing (it ended between `lastSeenAt` and then).
    public var exitExact: Bool
    /// Exit status from the kernel, when the exit was observed.
    public var exitStatus: Int32?

    /// An identity first seen at `seenAt`.
    public init(pid: Int32, startTimeMicroseconds: UInt64, parentPid: Int32, name: String, executablePath: String? = nil,
                arguments: [String]? = nil, workingDirectory: String? = nil, seenAt: Date) {
        self.pid = pid; self.startTimeMicroseconds = startTimeMicroseconds; self.parentPid = parentPid; self.name = name
        self.executablePath = executablePath; self.arguments = arguments; self.workingDirectory = workingDirectory
        self.firstSeenAt = seenAt; self.lastSeenAt = seenAt; self.exitedAt = nil; self.exitExact = false; self.exitStatus = nil
    }

    /// Pid and start time: one process, even after its pid is reused.
    public struct Key: Sendable, Hashable, Codable {
        /// Process id.
        public var pid: Int32
        /// Wall-clock start in microseconds.
        public var startTimeMicroseconds: UInt64
    }

    /// This process's key.
    public var key: Key { Key(pid: pid, startTimeMicroseconds: startTimeMicroseconds) }

    /// Wall-clock start.
    public var startedAt: Date { Date(timeIntervalSince1970: Double(startTimeMicroseconds) / 1e6) }

    /// From a process the engine read in a sweep.
    public init(_ p: ProcessCounters, seenAt: Date) {
        self.init(pid: p.pid, startTimeMicroseconds: p.startTimeMicroseconds, parentPid: p.parentPid, name: p.name,
                  executablePath: p.executablePath, arguments: p.arguments, workingDirectory: p.workingDirectory, seenAt: seenAt)
    }
}

/// How a unit was found.
public enum WorkUnitDetection: String, Sendable, Codable {
    /// A watched process forked or exec'd it: seen within microseconds of its start.
    case processEvent
    /// Found in a periodic sweep: processes that ran and exited before then are missing.
    case sweep
}

/// A build, test run, install, pull, agent session or simulator session, with every process
/// that belonged to it. Costs are not totalled here: the history store sums its recorded
/// counters over `processes` between `startedAt` and `endedAt`.
public struct WorkUnit: Sendable, Codable, Equatable, Identifiable {
    /// Stable: kind, root pid and root start time (plus a burst number for build-service bursts).
    public var id: String
    /// What kind of work it is.
    public var kind: WorkUnitKind
    /// Human name of the tool and action: "swift build", "npm test", "Xcode build".
    public var label: String
    /// The root process's arguments.
    public var command: [String]
    /// The command with paths, numbers and file names replaced, for finding similar runs.
    public var commandShape: String
    /// The worktree it ran in, when it ran in one.
    public var worktree: String?
    /// The root process's working directory.
    public var workingDirectory: String?
    /// The root process. For a build-service burst this is the long-lived service, which is not in `processes`.
    public var root: ProcessIdentity
    /// The root and everything it started that Sightglass saw, quick children included.
    public var processes: [ProcessIdentity]
    /// The root process's start (exact: from the kernel).
    public var startedAt: Date
    /// Nil while it runs.
    public var endedAt: Date?
    /// True when the end came from the kernel's exit notification (or the burst's last exit);
    /// false when the root was only found missing in a sweep.
    public var endExact: Bool
    /// The root's exit status, when known.
    public var exitStatus: Int32?
    /// False when the match is a heuristic (a generic tool name, a build-service burst, a simulator association).
    public var certain: Bool
    /// Whether an event or a sweep found it.
    public var detection: WorkUnitDetection
    /// The agent session it ran inside, if any.
    public var parentUnitID: String?

    /// Seconds from start to end (or to `now` while running).
    public func duration(now: Date = Date()) -> TimeInterval { (endedAt ?? now).timeIntervalSince(startedAt) }

    /// A unit with every field given.
    public init(id: String, kind: WorkUnitKind, label: String, command: [String], commandShape: String, worktree: String? = nil, workingDirectory: String? = nil, root: ProcessIdentity, processes: [ProcessIdentity], startedAt: Date, endedAt: Date? = nil, endExact: Bool, exitStatus: Int32? = nil, certain: Bool, detection: WorkUnitDetection, parentUnitID: String? = nil) {
        self.id = id
        self.kind = kind
        self.label = label
        self.command = command
        self.commandShape = commandShape
        self.worktree = worktree
        self.workingDirectory = workingDirectory
        self.root = root
        self.processes = processes
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.endExact = endExact
        self.exitStatus = exitStatus
        self.certain = certain
        self.detection = detection
        self.parentUnitID = parentUnitID
    }
}

/// A command split into what the pattern table looks at.
public struct ParsedCommand: Sendable, Equatable {
    /// The program that does the work: `swift`, `npm`, `pytest`, `vite`, `docker` …
    public var tool: String
    /// Arguments after the tool.
    public var rest: [String]
    /// The non-flag words in `rest`, in order: `["run", "build"]` for `npm run build`.
    public var words: [String]

    /// Interpreters whose first script argument (or `-m module`) is the real tool.
    static let interpreters: Set<String> = ["node", "nodejs", "bun", "deno", "python", "python3", "Python", "ruby", "perl"]
    /// Launchers whose next word is the real tool.
    static let runners: Set<String> = ["npx", "bunx", "xcrun", "env", "time", "nice", "caffeinate"]

    /// Parses `arguments` (argv); falls back to the executable's or the kernel's name when there are none.
    public init(arguments: [String]?, executablePath: String?, name: String) {
        var argv = arguments ?? []
        if argv.isEmpty { argv = [executablePath.map(Self.base) ?? name] }
        var tool = Self.toolName(argv[0])
        var rest = Array(argv.dropFirst())
        var hops = 0
        while hops < 4 {
            hops += 1
            if Self.interpreters.contains(tool) || tool.hasPrefix("python3.") {
                if let m = rest.firstIndex(of: "-m"), m + 1 < rest.count {
                    tool = rest[m + 1]; rest = Array(rest[(m + 2)...]); continue
                }
                if let script = rest.firstIndex(where: { !$0.hasPrefix("-") }) {
                    tool = Self.toolName(rest[script]); rest = Array(rest[(script + 1)...]); continue
                }
                break
            }
            if Self.runners.contains(tool) {
                // Skip flags (and `xcrun -sdk macosx`-style values) and VAR=value assignments.
                var i = 0
                while i < rest.count, rest[i].hasPrefix("-") || rest[i].contains("=") {
                    if tool == "xcrun", ["-sdk", "--sdk", "-toolchain", "--toolchain"].contains(rest[i]) { i += 1 }
                    i += 1
                }
                guard i < rest.count else { break }
                tool = Self.toolName(rest[i]); rest = Array(rest[(i + 1)...]); continue
            }
            if (tool == "pnpm" || tool == "yarn"), let first = rest.first, ["exec", "dlx"].contains(first), rest.count > 1 {
                tool = Self.toolName(rest[1]); rest = Array(rest.dropFirst(2)); continue
            }
            break
        }
        self.tool = tool
        self.rest = rest
        self.words = rest.filter { !$0.hasPrefix("-") }
    }

    static func base(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }

    /// "/x/node_modules/.bin/vite.js" → "vite"; "python3.14" stays.
    static func toolName(_ argument: String) -> String {
        var name = base(argument)
        for ext in [".js", ".mjs", ".cjs", ".py", ".rb"] where name.hasSuffix(ext) { name.removeLast(ext.count) }
        return name
    }

    /// The first word, if any (`build` in `swift build -c release`).
    public var first: String? { words.first }

    /// True when the first word is one of `options`.
    func first(_ options: Set<String>) -> Bool { first.map(options.contains) ?? false }

    /// True when the first two words are `a b`.
    func words(_ a: String, _ b: Set<String>) -> Bool { words.count >= 2 && words[0] == a && b.contains(words[1]) }

    /// The tool and its arguments with paths, numbers and file names replaced by "…".
    /// Two runs of the same command in the same worktree have the same shape.
    public var shape: String {
        var out = [tool]
        for arg in rest {
            if arg.hasPrefix("-") {
                out.append(arg.split(separator: "=", maxSplits: 1).first.map(String.init) ?? arg)
                continue
            }
            let looksVariable = arg.contains("/") || arg.hasPrefix("~") || arg.hasPrefix(".")
                || arg.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" })
                || (arg.count >= 12 && arg.allSatisfy(\.isHexDigit))
                || Self.hasFileExtension(arg)
            let token = looksVariable ? "…" : arg
            if token == "…", out.last == "…" { continue }
            out.append(token)
        }
        return out.joined(separator: " ")
    }

    static func hasFileExtension(_ arg: String) -> Bool {
        guard let dot = arg.lastIndex(of: "."), dot != arg.startIndex else { return false }
        let ext = arg[arg.index(after: dot)...]
        return (1...5).contains(ext.count) && ext.allSatisfy(\.isLetter) && !arg.contains(":")
    }
}
