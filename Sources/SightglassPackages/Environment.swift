import Darwin
import Foundation
import SightglassEngine
import Synchronization

/// The outcome of running a tool.
public struct CommandResult: Sendable, Equatable {
    /// Exit status; -1 when the process could not start or was stopped for taking too long.
    public var status: Int32
    /// Standard output.
    public var output: String
    /// Standard error.
    public var errorOutput: String
    /// True when the timeout stopped it.
    public var timedOut: Bool

    /// Creates a result.
    public init(status: Int32, output: String, errorOutput: String = "", timedOut: Bool = false) {
        self.status = status
        self.output = output
        self.errorOutput = errorOutput
        self.timedOut = timedOut
    }
}

/// Runs tools. The system implementation runs them without a shell, with a timeout and with
/// variables set that stop update checks, telemetry and downloads.
public protocol CommandRunning: Sendable {
    /// Runs `executable` with `arguments` and waits at most `timeout` seconds.
    func run(_ executable: String, _ arguments: [String], searchPath: [String], timeout: Double) -> CommandResult
}

/// Runs real processes.
public struct SystemCommandRunner: CommandRunning {
    /// Variables passed through to tools so they find the same folders the user's shell would.
    public var passthrough: [String: String]

    /// Creates a runner that passes `passthrough` to every tool.
    public init(passthrough: [String: String] = ProcessInfo.processInfo.environment) {
        self.passthrough = passthrough
    }

    /// Variables that keep tools offline and quiet. Applied after the pass-through variables.
    public static let quietVariables: [String: String] = [
        "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1",
        "NO_UPDATE_NOTIFIER": "1", "npm_config_update_notifier": "false", "npm_config_fund": "false",
        "COREPACK_ENABLE_NETWORK": "0", "COREPACK_ENABLE_DOWNLOAD_PROMPT": "0", "COREPACK_ENABLE_AUTO_PIN": "0",
        "DOTNET_CLI_TELEMETRY_OPTOUT": "1", "DOTNET_NOLOGO": "1", "DOTNET_SKIP_FIRST_TIME_EXPERIENCE": "1",
        "GOTOOLCHAIN": "local", "GOPROXY": "off",
        "PIP_DISABLE_PIP_VERSION_CHECK": "1", "PIP_NO_INPUT": "1", "PIPX_NO_UPDATE_CHECK": "1",
        "UV_OFFLINE": "1", "POETRY_NO_INTERACTION": "1", "CONDA_OFFLINE": "true",
        "DENO_NO_UPDATE_CHECK": "1", "RUSTUP_AUTO_INSTALL": "0", "BUN_DISABLE_UPDATE_CHECK": "1", "NO_COLOR": "1",
    ]

    /// Seconds to wait for the end of the output once the tool itself has exited or been stopped.
    static let outputGrace: Double = 2

    public func run(_ executable: String, _ arguments: [String], searchPath: [String], timeout: Double) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = passthrough
        let base = ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/opt/homebrew/bin", "/usr/local/bin"]
        environment["PATH"] = (searchPath + [(executable as NSString).deletingLastPathComponent] + base).joined(separator: ":")
        environment.merge(Self.quietVariables) { _, quiet in quiet }
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        // Run from / so no project's version pins or config files (rust-toolchain, .npmrc, .tool-versions) apply.
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err

        let collected = Mutex<(Data, Data)>((Data(), Data()))
        let readers = DispatchGroup()
        for (index, pipe) in [out, err].enumerated() {
            readers.enter()
            // A thread of its own: the read blocks, and blocked reads on a shared queue can use up its
            // threads when many tools run at once, leaving output unread when the wait below gives up.
            let reader = Thread {
                // Piece by piece, so what was read is kept when the wait for the end gives up below.
                while true {
                    let data = pipe.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    collected.withLock { if index == 0 { $0.0.append(data) } else { $0.1.append(data) } }
                }
                readers.leave()
            }
            reader.qualityOfService = .utility
            reader.start()
        }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            try? out.fileHandleForWriting.close()
            try? err.fileHandleForWriting.close()
            readers.wait()
            return CommandResult(status: -1, output: "", errorOutput: "\(error)")
        }
        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                finished.wait()
            }
        }
        // The output ends when the last writer closes it. A process the tool started and left behind
        // can hold it open long after the tool itself is gone, so the wait has a limit.
        _ = readers.wait(timeout: .now() + Self.outputGrace)
        let (o, e) = collected.withLock { $0 }
        return CommandResult(status: timedOut ? -1 : process.terminationStatus,
                             output: String(decoding: o, as: UTF8.self),
                             errorOutput: String(decoding: e, as: UTF8.self), timedOut: timedOut)
    }
}

/// One process, as far as job and use detection needs it.
public struct ProcessEntry: Sendable, Equatable {
    /// Process id.
    public var pid: Int32
    /// Kernel name.
    public var name: String
    /// Executable path, when readable.
    public var executablePath: String?
    /// Arguments, including argv[0] (truncated by the process source).
    public var arguments: [String]
    /// Current directory, when readable.
    public var workingDirectory: String?
    /// Start time.
    public var startedAt: Date?

    /// Creates an entry.
    public init(pid: Int32, name: String, executablePath: String?, arguments: [String], workingDirectory: String?, startedAt: Date?) {
        self.pid = pid
        self.name = name
        self.executablePath = executablePath
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.startedAt = startedAt
    }
}

/// Lists processes.
public protocol ProcessListing: Sendable {
    /// The readable processes right now.
    func processes() -> [ProcessEntry]
}

/// Reads the process table through the engine's libproc source.
public struct SystemProcessListing: ProcessListing {
    private let source = SystemProcessSource()

    /// Creates a listing.
    public init() {}

    public func processes() -> [ProcessEntry] {
        source.sweep().processes.map { p in
            ProcessEntry(pid: p.pid, name: p.name, executablePath: p.executablePath, arguments: p.arguments ?? [],
                         workingDirectory: p.workingDirectory,
                         startedAt: Date(timeIntervalSince1970: Double(p.startTimeMicroseconds) / 1_000_000))
        }
    }
}

/// Where adapters look. Everything is injectable, so tests can point an adapter at a fixture folder
/// instead of the real home folder.
public struct MachineEnvironment: Sendable {
    /// The home folder.
    public var home: String
    /// Environment variables (only location variables matter: `NVM_DIR`, `GOPATH`, `CARGO_HOME`…).
    public var variables: [String: String]
    /// Prefix for absolute system paths such as `/opt/homebrew`; empty on a real Mac.
    public var systemRoot: String
    /// Runs `--version` and path queries.
    public var commands: any CommandRunning
    /// Lists processes for running-job and last-used evidence.
    public var processList: any ProcessListing
    /// The per-user cache folder under /var/folders (`DARWIN_USER_CACHE_DIR`), where command-line
    /// builds keep the Clang module cache. Nil when unknown.
    public var userCacheDirectory: String?

    /// Creates an environment.
    public init(home: String, variables: [String: String], systemRoot: String = "",
                commands: any CommandRunning, processList: any ProcessListing, userCacheDirectory: String? = nil) {
        self.userCacheDirectory = userCacheDirectory
        self.home = home
        self.variables = variables
        self.systemRoot = systemRoot
        self.commands = commands
        self.processList = processList
    }

    /// This Mac, as the current user sees it.
    public static func current() -> MachineEnvironment {
        let variables = ProcessInfo.processInfo.environment
        let home = variables["HOME"] ?? NSHomeDirectory()
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
        let cacheDirectory = length > 0
            ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
        return MachineEnvironment(home: home, variables: variables, commands: SystemCommandRunner(passthrough: variables),
                                  processList: SystemProcessListing(), userCacheDirectory: cacheDirectory)
    }

    // MARK: Paths

    /// `relative` inside the home folder.
    public func home(_ relative: String) -> String { join(home, relative) }

    /// An absolute system path, moved under ``systemRoot``.
    public func system(_ absolute: String) -> String { systemRoot.isEmpty ? absolute : join(systemRoot, absolute) }

    /// A variable, ignoring empty values.
    public func variable(_ name: String) -> String? {
        guard let value = variables[name], !value.isEmpty else { return nil }
        return value
    }

    /// The first variable set, else the default; with a note on which one won.
    public func location(variables names: [String], default fallback: String) -> (path: String, source: String) {
        for name in names {
            if let value = variable(name) { return (expandTilde(value), name) }
        }
        return (fallback, "default location")
    }

    func expandTilde(_ path: String) -> String {
        path == "~" ? home : path.hasPrefix("~/") ? home(String(path.dropFirst(2))) : path
    }

    // MARK: File checks

    /// True when something exists at `path` (links are not followed).
    public func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    /// True when `path` is a directory, following a final link.
    public func isDirectory(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFDIR
    }

    /// True when `path` is an executable regular file, following links.
    public func isExecutable(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFREG && access(path, X_OK) == 0
    }

    /// Names in a directory, sorted; empty when it cannot be listed.
    public func children(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
    }

    /// File contents as text, at most 1 MB.
    public func text(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1 << 20) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The `"version"` field of a package.json.
    public func packageJSONVersion(_ path: String) -> String? {
        guard let text = text(path), let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["version"] as? String
    }

    /// Canonical path, or nil.
    public func canonical(_ path: String) -> String? { ScanRoots.canonical(path) }

    /// Access time of `path` (seconds since 1970), not following links.
    public func accessTime(_ path: String) -> Date? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(st.st_atimespec.tv_sec))
    }

    /// Modification time of `path`, not following links.
    public func modificationTime(_ path: String) -> Date? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
    }

    // MARK: Executables

    /// Folders searched for executables after `PATH`: where installers put tools, so a GUI app with a
    /// short `PATH` still finds them.
    public var wellKnownBinaryFolders: [String] {
        [system("/opt/homebrew/bin"), system("/usr/local/bin"), home(".cargo/bin"), home(".bun/bin"),
         home(".volta/bin"), home(".deno/bin"), home(".local/bin"), home("go/bin"), system("/usr/local/go/bin"),
         home(".pyenv/shims"), home(".rbenv/shims"), home(".dotnet"), system("/usr/local/share/dotnet"),
         home(".local/share/mise/shims"), home(".asdf/shims"), home("Library/pnpm"), system("/usr/bin")]
    }

    /// The first executable called `name` on `PATH`, then in the well-known folders.
    public func which(_ name: String, extraFolders: [String] = []) -> String? {
        let pathFolders = (variable("PATH") ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        for folder in extraFolders + pathFolders + wellKnownBinaryFolders where seen.insert(folder).inserted {
            let candidate = join(folder, name)
            if isExecutable(candidate) { return candidate }
        }
        return nil
    }

    /// Runs `executable --version` (or other arguments) with a short timeout and returns the first
    /// version-looking string in its output.
    /// - Parameter marker: When set, the version is the first one after this text ("Swift version").
    public func commandVersion(_ executable: String, _ arguments: [String] = ["--version"], timeout: Double = 5,
                               after marker: String? = nil) -> DetectedVersion? {
        let result = commands.run(executable, arguments, searchPath: [], timeout: timeout)
        var text = result.output + "\n" + result.errorOutput
        if let marker {
            guard let range = text.range(of: marker) else { return nil }
            text = String(text[range.upperBound...])
        }
        guard result.status == 0, let version = VersionText.first(in: text) else { return nil }
        let display = ([(executable as NSString).lastPathComponent] + arguments).joined(separator: " ")
        return DetectedVersion(version: version, source: "`\(display)`")
    }

    /// The version in the nearest package.json above a script, following the executable's links.
    /// Works for npm, pnpm, Yarn and Corepack, which are JavaScript packages.
    public func packageVersion(ofExecutable executable: String, packageName: String? = nil) -> DetectedVersion? {
        guard var folder = canonical(executable).map({ ($0 as NSString).deletingLastPathComponent }) else { return nil }
        for _ in 0..<5 {
            let manifest = join(folder, "package.json")
            if let text = text(manifest), let data = text.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let version = object["version"] as? String,
               packageName == nil || (object["name"] as? String) == packageName {
                return DetectedVersion(version: version, source: "package.json at \(manifest)")
            }
            let parent = (folder as NSString).deletingLastPathComponent
            if parent == folder { break }
            folder = parent
        }
        return nil
    }
}

/// Joins path components with a single slash.
func join(_ base: String, _ relative: String) -> String {
    if relative.isEmpty { return base }
    if base.hasSuffix("/") { return base + (relative.hasPrefix("/") ? String(relative.dropFirst()) : relative) }
    return base + (relative.hasPrefix("/") ? relative : "/" + relative)
}

/// Finds version numbers in text.
public enum VersionText {
    /// The first `1.2`, `1.2.3` or `1.2.3-beta.1` in `text`, without a leading "v" or "go".
    public static func first(in text: String) -> String? {
        let pattern = /(\d+\.\d+(?:\.\d+)?(?:[-+][0-9A-Za-z.\-]+)?)/
        return text.firstMatch(of: pattern).map { String($0.output.1) }
    }

    /// Splits "22.11.0" into numbers for ordering; non-numeric parts sort as zero.
    public static func components(_ version: String) -> [Int] {
        let core = version.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? version
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    /// True when `a` is an older version than `b`.
    public static func isOlder(_ a: String, than b: String) -> Bool {
        components(a).lexicographicallyPrecedes(components(b))
    }
}
