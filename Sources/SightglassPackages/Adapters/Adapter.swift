import Foundation
import SightglassEngine

/// What one adapter found.
public struct AdapterFindings: Sendable, Equatable {
    /// Package managers, version managers and build tools.
    public var tools: [DetectedTool] = []
    /// Shared caches and stores that exist.
    public var caches: [SharedCache] = []
    /// Installed runtime and toolchain versions.
    public var toolchains: [Toolchain] = []

    /// Nothing found.
    public init() {}

    /// True when the ecosystem left no trace on this Mac.
    public var isEmpty: Bool { tools.isEmpty && caches.isEmpty && toolchains.isEmpty }

    mutating func merge(_ other: AdapterFindings) {
        tools += other.tools
        caches += other.caches
        toolchains += other.toolchains
    }
}

/// Finds one ecosystem's tools, caches and toolchains.
///
/// Detection rests on files and environment variables first. A tool is run only for `--version`
/// when its version cannot be read from a file, with a short timeout and with update checks and
/// downloads switched off. An ecosystem that is not installed costs a handful of `stat` calls.
public protocol EcosystemAdapter: Sendable {
    /// The family this adapter covers.
    var ecosystem: Ecosystem { get }
    /// Looks at the machine.
    func inspect(_ environment: MachineEnvironment) -> AdapterFindings
}

/// Every adapter Sightglass ships.
public enum Adapters {
    /// One adapter per ecosystem, in display order.
    public static let all: [any EcosystemAdapter] = [
        JavaScriptAdapter(), PythonAdapter(), RustAdapter(), GoAdapter(), JVMAdapter(), RubyAdapter(),
        PHPAdapter(), DotNetAdapter(), AppleAdapter(), HomebrewAdapter(), TestBrowsersAdapter(),
    ]
}

/// How a cache can be cleaned.
enum CleanSpec: Sendable {
    /// Run the tool `executable` with `arguments`.
    case tool(String, [String], effect: String)
    /// Run an executable already resolved to a path.
    case resolved(String, [String], effect: String)
    /// No offline command exists; the reason is shown.
    case none(String)
}

/// Helpers shared by the adapters.
extension MachineEnvironment {
    /// A cache record when `path` exists, with its clean-up command resolved.
    func cache(id: String, tool: String, ecosystem: Ecosystem, name: String, kind: CacheKind,
               at location: (path: String, source: String), clean: CleanSpec) -> SharedCache? {
        guard exists(location.path), let canonical = canonical(location.path) else { return nil }
        var command: ToolCommand?
        var reason: String?
        switch clean {
        case .tool(let executableName, let arguments, let effect):
            if let executable = which(executableName) {
                command = ToolCommand(executable: executable, arguments: arguments, effect: effect)
            } else {
                reason = "\(executableName) is not installed, so its own clean-up command cannot run"
            }
        case .resolved(let executable, let arguments, let effect):
            command = ToolCommand(executable: executable, arguments: arguments, effect: effect)
        case .none(let why):
            reason = why
        }
        return SharedCache(id: id, toolID: tool, ecosystem: ecosystem, name: name, kind: kind, path: canonical,
                           locationSource: location.source, cleanCommand: command, noCommandReason: reason)
    }

    /// A tool record when `executable` exists.
    func tool(id: String, name: String, ecosystem: Ecosystem, executable: String?,
              version: () -> DetectedVersion?, evidence: [String] = []) -> DetectedTool? {
        guard let executable else { return nil }
        let reading: Reading<DetectedVersion> = version().map { .measured($0) }
            ?? .unavailable(String(localized: "The version could not be read from files or `--version`", bundle: .sightglass))
        return DetectedTool(id: id, name: name, ecosystem: ecosystem, executablePath: executable, version: reading,
                            evidence: evidence.isEmpty ? [executable] : evidence)
    }

    /// Version folders inside `folder` (for example `~/.nvm/versions/node/v22.11.0`), real directories only.
    /// - Parameter transform: Turns a folder name into a version, or nil to skip it.
    func versionFolders(in folder: String, _ transform: (String) -> String? = { VersionText.first(in: $0) })
        -> [(name: String, version: String, path: String)] {
        children(folder).compactMap { name in
            let path = join(folder, name)
            var st = stat()
            guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, let version = transform(name) else { return nil }
            return (name, version, canonical(path) ?? path)
        }
    }

    /// The executable inside a toolchain folder, when it exists.
    func executable(in folder: String, _ relative: String) -> String? {
        let path = join(folder, relative)
        return isExecutable(path) ? path : nil
    }

    /// The version of the toolchain that holds `executable`, when one of `toolchains` contains it.
    func toolchainVersion(of executable: String?, in toolchains: [Toolchain]) -> DetectedVersion? {
        guard let executable, let real = canonical(executable) else { return nil }
        return toolchains.first { ScanRoots.isInside(real, $0.path) }.map {
            DetectedVersion(version: $0.version.version, source: "\($0.managerID) folder \($0.path)")
        }
    }
}
