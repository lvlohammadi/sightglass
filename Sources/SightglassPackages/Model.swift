import Foundation
import SightglassEngine

/// A language family whose tools Sightglass knows.
public enum Ecosystem: String, Sendable, Codable, CaseIterable, Comparable {
    /// JavaScript and TypeScript: npm, pnpm, Yarn, Bun, Deno, Corepack, Node version managers.
    case javascript
    /// pip, pipx, uv, Poetry, Conda, pyenv, virtual environments.
    case python
    /// Cargo and rustup.
    case rust
    /// The Go toolchain and its caches.
    case go
    /// Gradle, Maven, JDKs, Kotlin/Native.
    case jvm
    /// RubyGems, Bundler, rbenv.
    case ruby
    /// Composer.
    case php
    /// NuGet and .NET SDKs.
    case dotnet
    /// SwiftPM, CocoaPods, Xcode.
    case apple
    /// Homebrew.
    case homebrew
    /// Playwright and Puppeteer browsers.
    case testBrowsers

    /// A short name for tables.
    public var displayName: String {
        switch self {
        case .javascript: "JavaScript"
        case .python: "Python"
        case .rust: "Rust"
        case .go: "Go"
        case .jvm: "Java and Kotlin"
        case .ruby: "Ruby"
        case .php: "PHP"
        case .dotnet: ".NET"
        case .apple: "Swift and Apple"
        case .homebrew: "Homebrew"
        case .testBrowsers: "Test browsers"
        }
    }

    /// Display order.
    public static func < (a: Ecosystem, b: Ecosystem) -> Bool {
        (allCases.firstIndex(of: a) ?? 0) < (allCases.firstIndex(of: b) ?? 0)
    }
}

/// A version string with where it came from.
public struct DetectedVersion: Sendable, Codable, Equatable {
    /// The version, without a leading "v" (for example "22.11.0").
    public var version: String
    /// How it was found, for example "directory name", "package.json", "`bun --version`".
    public var source: String

    /// Creates a version record.
    public init(version: String, source: String) {
        self.version = version
        self.source = source
    }
}

/// A package manager, version manager or build tool found on this Mac.
public struct DetectedTool: Sendable, Codable, Equatable, Identifiable {
    /// Stable identifier, for example "pnpm", "rustup".
    public var id: String
    /// Name for display.
    public var name: String
    /// The family it belongs to.
    public var ecosystem: Ecosystem
    /// The executable that would run, when one was found.
    public var executablePath: String?
    /// Its version, measured from files or a `--version` call; unavailable with a reason otherwise.
    public var version: Reading<DetectedVersion>
    /// What showed the tool is installed (paths or variables).
    public var evidence: [String]

    /// Creates a tool record.
    public init(id: String, name: String, ecosystem: Ecosystem, executablePath: String?,
                version: Reading<DetectedVersion>, evidence: [String]) {
        self.id = id
        self.name = name
        self.ecosystem = ecosystem
        self.executablePath = executablePath
        self.version = version
        self.evidence = evidence
    }
}

/// A command that runs one of the tool's own executables, shown to the caller before it runs.
public struct ToolCommand: Sendable, Codable, Hashable {
    /// Absolute path of the executable.
    public var executable: String
    /// Arguments, passed without a shell.
    public var arguments: [String]
    /// Folders to put first on `PATH` (for scripts whose interpreter sits next to them, like npm and node).
    public var searchPath: [String]
    /// What the command will do, in one sentence.
    public var effect: String

    /// Creates a command.
    public init(executable: String, arguments: [String], searchPath: [String] = [], effect: String) {
        self.executable = executable
        self.arguments = arguments
        self.searchPath = searchPath
        self.effect = effect
    }

    /// The command as a person would type it, with arguments quoted where needed.
    public var displayString: String {
        ([executable] + arguments).map(Self.quoted).joined(separator: " ")
    }

    private static func quoted(_ word: String) -> String {
        let safe = word.allSatisfy { $0.isLetter || $0.isNumber || "-_./=:@+,".contains($0) }
        return safe && !word.isEmpty ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// What a shared cache or store holds.
public enum CacheKind: String, Sendable, Codable {
    /// Downloaded packages kept for reuse.
    case downloadCache
    /// A content-addressed store that projects link or clone from (pnpm, Bun).
    case packageStore
    /// Compiler or build output kept between builds.
    case buildCache
    /// Installed runtime or toolchain versions.
    case toolchains
    /// Packages installed for the whole user (global installs).
    case globalPackages
    /// Downloaded browsers for test automation.
    case browsers
    /// Simulator runtimes and devices.
    case simulators
}

/// A shared cache, store or toolchain folder outside any project.
public struct SharedCache: Sendable, Codable, Equatable, Identifiable {
    /// Stable identifier, for example "pnpm.store", "go.build-cache".
    public var id: String
    /// The tool it belongs to.
    public var toolID: String
    /// The family.
    public var ecosystem: Ecosystem
    /// Name for display.
    public var name: String
    /// What it holds.
    public var kind: CacheKind
    /// Canonical path.
    public var path: String
    /// How the location was found ("default location", "NPM_CONFIG_CACHE", "go env GOMODCACHE"…).
    public var locationSource: String
    /// Size, once measured.
    public var size: SizeReport?
    /// The tool's own clean-up command, when it has one that works offline.
    public var cleanCommand: ToolCommand?
    /// Why there is no clean-up command, when there is none.
    public var noCommandReason: String?
    /// How many items it holds, where that is meaningful (simulator devices); nil otherwise.
    public var itemCount: Int?

    /// Creates a cache record.
    public init(id: String, toolID: String, ecosystem: Ecosystem, name: String, kind: CacheKind, path: String,
                locationSource: String, size: SizeReport? = nil, cleanCommand: ToolCommand? = nil, noCommandReason: String? = nil) {
        self.id = id
        self.toolID = toolID
        self.ecosystem = ecosystem
        self.name = name
        self.kind = kind
        self.path = path
        self.locationSource = locationSource
        self.size = size
        self.cleanCommand = cleanCommand
        self.noCommandReason = noCommandReason
    }
}

/// The evidence behind a "last used" time.
public enum UsageEvidence: Sendable, Codable, Equatable {
    /// A process runs there now.
    case runningProcess(pid: Int32, name: String)
    /// A file outside the dependency folder was modified.
    case modification(path: String)
    /// The repository's HEAD, index or reflog changed.
    case gitActivity(path: String)
    /// Only the access time of the folder or binary; macOS updates it lazily, so this is an estimate.
    case accessTime(path: String)
    /// Nothing could be read.
    case none
}

/// When something was last used, and why we think so.
public struct LastUsed: Sendable, Codable, Equatable {
    /// The time. Measured for process, modification and git evidence; estimated for access time alone.
    public var date: Reading<Date>
    /// What the time rests on.
    public var evidence: UsageEvidence

    /// Creates a record.
    public init(date: Reading<Date>, evidence: UsageEvidence) {
        self.date = date
        self.evidence = evidence
    }

    /// Nothing known.
    public static let unknown = LastUsed(date: .unavailable(String(localized: "No evidence of use could be read", bundle: .sightglass)), evidence: .none)
}

/// An installed runtime or toolchain version.
public struct Toolchain: Sendable, Codable, Equatable, Identifiable {
    /// "manager:runtime@version", for example "nvm:node@22.11.0".
    public var id: String { "\(managerID):\(runtime)@\(version.version)" }
    /// The manager that installed it ("nvm", "rustup", "pyenv", "system"…).
    public var managerID: String
    /// The runtime ("node", "rust", "python", "go"…).
    public var runtime: String
    /// The family.
    public var ecosystem: Ecosystem
    /// Version and its source.
    public var version: DetectedVersion
    /// Install folder (canonical).
    public var path: String
    /// The main executable inside it, when known.
    public var executablePath: String?
    /// True when it is the manager's default.
    public var isDefault: Bool
    /// Size of the install folder, once measured.
    public var size: SizeReport?
    /// When it was last used.
    public var lastUsed: LastUsed
    /// The manager's own uninstall command, when it has one that can run without a shell.
    public var uninstallCommand: ToolCommand?

    /// Creates a toolchain record.
    public init(managerID: String, runtime: String, ecosystem: Ecosystem, version: DetectedVersion, path: String,
                executablePath: String?, isDefault: Bool, size: SizeReport? = nil, lastUsed: LastUsed = .unknown,
                uninstallCommand: ToolCommand? = nil) {
        self.managerID = managerID
        self.runtime = runtime
        self.ecosystem = ecosystem
        self.version = version
        self.path = path
        self.executablePath = executablePath
        self.isDefault = isDefault
        self.size = size
        self.lastUsed = lastUsed
        self.uninstallCommand = uninstallCommand
    }
}

/// The kind of a dependency or build-output folder inside a project.
public enum DependencyKind: String, Sendable, Codable, CaseIterable {
    /// `node_modules`.
    case nodeModules
    /// A Python virtual environment (a folder holding `pyvenv.cfg`).
    case pythonVirtualEnv
    /// `.tox` test environments.
    case toxEnvironments
    /// Cargo's `target` next to `Cargo.toml`.
    case cargoTarget
    /// Maven's `target` next to `pom.xml`.
    case mavenTarget
    /// CocoaPods' `Pods` next to `Podfile`.
    case cocoaPods
    /// Composer's `vendor` next to `composer.json`.
    case composerVendor
    /// Bundler's `vendor/bundle` next to `Gemfile`.
    case bundlerVendor
    /// Go's `vendor` next to `go.mod`.
    case goVendor
    /// A project's `.gradle` folder.
    case gradleProjectCache
    /// Gradle's `build` output.
    case gradleBuild
    /// SwiftPM's `.build`.
    case swiftBuild
    /// Next.js `.next`.
    case nextBuild
    /// Nuxt `.nuxt`.
    case nuxtBuild
    /// SvelteKit `.svelte-kit`.
    case svelteKitBuild
    /// Turborepo `.turbo` cache.
    case turboCache
    /// Parcel `.parcel-cache`.
    case parcelCache

    /// The ecosystem it belongs to.
    public var ecosystem: Ecosystem {
        switch self {
        case .nodeModules, .nextBuild, .nuxtBuild, .svelteKitBuild, .turboCache, .parcelCache: .javascript
        case .pythonVirtualEnv, .toxEnvironments: .python
        case .cargoTarget: .rust
        case .mavenTarget, .gradleProjectCache, .gradleBuild: .jvm
        case .cocoaPods, .swiftBuild: .apple
        case .composerVendor: .php
        case .bundlerVendor: .ruby
        case .goVendor: .go
        }
    }

    /// True for build output and caches (rebuilt by building), false for installed dependencies.
    public var isBuildOutput: Bool {
        switch self {
        case .cargoTarget, .mavenTarget, .gradleBuild, .swiftBuild, .nextBuild, .nuxtBuild, .svelteKitBuild,
             .turboCache, .parcelCache, .gradleProjectCache: true
        default: false
        }
    }
}

/// The files that can rebuild a dependency folder.
public struct RebuildSource: Sendable, Codable, Equatable {
    /// The manifest (package.json, Cargo.toml, pyproject.toml…), when present.
    public var manifest: String?
    /// The lockfile (pnpm-lock.yaml, Cargo.lock…), when present. A lockfile rebuilds the same versions.
    public var lockfile: String?
    /// The tool that rebuilds it ("pnpm", "npm", "cargo", "pip"…), when known.
    public var toolID: String?
    /// The command a person would run to rebuild, for display only; Sightglass never runs it.
    public var rebuildHint: String?

    /// Creates a rebuild source.
    public init(manifest: String?, lockfile: String?, toolID: String?, rebuildHint: String?) {
        self.manifest = manifest
        self.lockfile = lockfile
        self.toolID = toolID
        self.rebuildHint = rebuildHint
    }

    /// True when a lockfile or manifest exists.
    public var canRebuild: Bool { manifest != nil || lockfile != nil }
}

/// A dependency or build-output folder inside a project.
public struct DependencyFolder: Sendable, Codable, Equatable, Identifiable {
    /// Canonical path.
    public var id: String { path }
    /// Canonical path of the folder.
    public var path: String
    /// What it is.
    public var kind: DependencyKind
    /// The project folder it belongs to (the folder holding the manifest or lockfile, else the parent).
    public var projectPath: String
    /// What can rebuild it; nil when nothing was found.
    public var rebuildSource: RebuildSource?
    /// The package manager that installed it, when the folder itself says (pnpm's `.modules.yaml`…).
    public var installedBy: String?
    /// The package store the folder links or clones from, when the folder names one (pnpm `storeDir`).
    public var linkedStore: String?
    /// Size, once measured.
    public var size: SizeReport?
    /// When the project was last used.
    public var lastUsed: LastUsed

    /// Creates a folder record.
    public init(path: String, kind: DependencyKind, projectPath: String, rebuildSource: RebuildSource?,
                installedBy: String?, linkedStore: String?, size: SizeReport? = nil, lastUsed: LastUsed = .unknown) {
        self.path = path
        self.kind = kind
        self.projectPath = projectPath
        self.rebuildSource = rebuildSource
        self.installedBy = installedBy
        self.linkedStore = linkedStore
        self.size = size
        self.lastUsed = lastUsed
    }
}

/// An install or build running now.
public struct RunningJob: Sendable, Codable, Equatable {
    /// Process id.
    public var pid: Int32
    /// The tool ("pnpm", "cargo"…).
    public var toolID: String
    /// The family.
    public var ecosystem: Ecosystem
    /// What it is doing: "install", "build", "fetch", "test"…
    public var action: String
    /// The command line as far as it could be read (at most eight arguments).
    public var commandLine: String
    /// Where it runs, when readable.
    public var workingDirectory: String?
    /// When it started.
    public var startedAt: Date?

    /// Creates a job record.
    public init(pid: Int32, toolID: String, ecosystem: Ecosystem, action: String, commandLine: String,
                workingDirectory: String?, startedAt: Date?) {
        self.pid = pid
        self.toolID = toolID
        self.ecosystem = ecosystem
        self.action = action
        self.commandLine = commandLine
        self.workingDirectory = workingDirectory
        self.startedAt = startedAt
    }
}
