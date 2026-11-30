import Foundation

/// Looks up an app's display name from its bundle. A protocol so tests need no disk.
public protocol BundleNameResolving: Sendable {
    func displayName(forBundleAt path: String) -> String?
    /// The bundle identifier, used to recognise Apple's own apps.
    func identifier(forBundleAt path: String) -> String?
}

extension BundleNameResolving {
    public func identifier(forBundleAt path: String) -> String? { nil }
}

public struct SystemBundleNames: BundleNameResolving {
    public init() {}

    public func identifier(forBundleAt path: String) -> String? {
        NSDictionary(contentsOfFile: path + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String
    }

    public func displayName(forBundleAt path: String) -> String? {
        guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") else { return nil }
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = info[key] as? String, !name.isEmpty { return name }
        }
        return nil
    }
}

/// How a process that is not simply "part of an app" is recognised.
///
/// This table is the one place to extend when a new runtime, model server or
/// coding agent should get its own row. Order within a kind does not matter;
/// precedence between kinds is fixed: container runtime, model server, agent.
struct OwnerSignature: Sendable {
    let kind: OwnerKind
    let key: String
    let name: String
    /// Where the product's app bundle usually lives, for its icon. Used only if it exists.
    let bundle: String?
    let matches: @Sendable (ProcessFacts) -> Bool

    init(kind: OwnerKind, key: String, name: String, bundle: String? = nil, matches: @escaping @Sendable (ProcessFacts) -> Bool) {
        self.kind = kind; self.key = key; self.name = name; self.bundle = bundle; self.matches = matches
    }

    static let all: [OwnerSignature] = [
        // Container runtimes.
        .init(kind: .containerRuntime, key: "docker", name: "Docker", bundle: "/Applications/Docker.app") {
            $0.path.contains("/Docker.app/") || $0.exe.hasPrefix("com.docker.")
        },
        .init(kind: .containerRuntime, key: "orbstack", name: "OrbStack", bundle: "/Applications/OrbStack.app") {
            $0.path.contains("/OrbStack.app/")
        },
        .init(kind: .containerRuntime, key: "rancher-desktop", name: "Rancher Desktop", bundle: "/Applications/Rancher Desktop.app") {
            $0.path.contains("/Rancher Desktop.app/")
        },
        .init(kind: .containerRuntime, key: "colima", name: "Colima") {
            $0.exe == "colima" || $0.exe == "limactl" || $0.path.contains("/lima/")
        },
        .init(kind: .containerRuntime, key: "podman", name: "Podman") {
            ["podman", "gvproxy", "vfkit", "podman-mac-helper"].contains($0.exe)
        },
        .init(kind: .containerRuntime, key: "apple-container", name: "Apple container") {
            $0.exe.hasPrefix("container-runtime-")
                || ["container-apiserver", "container-network-vmnet", "container-core-images"].contains($0.exe)
        },

        // Local model servers.
        .init(kind: .modelServer, key: "ollama", name: "Ollama", bundle: "/Applications/Ollama.app") {
            ["ollama", "ollama_llama_server", "Ollama"].contains($0.exe)
                || $0.path.contains("/Ollama.app/") || $0.path.contains("/lib/ollama/")
        },
        .init(kind: .modelServer, key: "lm-studio", name: "LM Studio", bundle: "/Applications/LM Studio.app") {
            $0.path.contains("/LM Studio.app/") || $0.path.contains("/.lmstudio/") || $0.exe == "lms"
        },
        .init(kind: .modelServer, key: "mlx", name: "MLX server") {
            $0.exe == "mlx_lm.server" || $0.exe == "mlx-omni-server"
                || $0.argsContain("mlx_lm.server") || $0.argsContain("mlx_vlm.server")
                || ($0.argsContain("mlx_lm") && $0.args.contains("server"))
        },
        .init(kind: .modelServer, key: "llama-cpp", name: "llama.cpp") {
            ["llama-server", "llama-cpp-server"].contains($0.exe)
        },

        // Coding agents. Everything an agent starts is charged to it.
        .init(kind: .agentSession, key: "claude-code", name: "Claude Code") { p in
            let binary = p.exe == "claude" || p.name == "claude"
                || p.path.contains("/claude/versions/") || p.path.contains("/claude-code/")
            // The binary re-executes itself as embedded tools with another argv[0] ("ugrep").
            // Those run inside a session and are charged to it, but are not sessions themselves.
            let isTool = p.args.first.map { !($0 == "claude" || $0.hasSuffix("/claude")) } ?? false
            return (binary && !isTool) || p.scriptContains("@anthropic-ai/claude-code") || p.scriptNamed("claude")
        },
        .init(kind: .agentSession, key: "codex", name: "Codex") {
            $0.exe == "codex" || $0.exe.hasPrefix("codex-")
                || $0.scriptContains("@openai/codex") || $0.scriptNamed("codex")
        },
        .init(kind: .agentSession, key: "gemini-cli", name: "Gemini CLI") {
            $0.scriptContains("@google/gemini-cli") || $0.scriptNamed("gemini")
        },
        .init(kind: .agentSession, key: "cursor-agent", name: "Cursor Agent") {
            $0.exe == "cursor-agent" || $0.scriptNamed("cursor-agent")
        },
        .init(kind: .agentSession, key: "aider", name: "Aider") {
            $0.exe == "aider" || $0.scriptNamed("aider")
        },
        .init(kind: .agentSession, key: "opencode", name: "opencode") {
            $0.exe == "opencode" || $0.scriptNamed("opencode")
        },
    ]

    static func precedence(_ kind: OwnerKind) -> Int {
        switch kind {
        case .containerRuntime: 0
        case .modelServer: 1
        case .agentSession: 2
        default: 3
        }
    }
}

/// The parts of a process a signature may look at.
struct ProcessFacts: Sendable {
    let name: String
    let exe: String
    let path: String
    let args: [String]

    init(_ p: ProcessCounters) {
        name = p.name
        exe = p.executableName
        path = p.executablePath ?? ""
        args = p.arguments ?? []
    }

    private static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby", "sh", "bash", "zsh"]

    private var isInterpreter: Bool {
        Self.interpreters.contains(exe) || exe.hasPrefix("python3.")
    }

    /// The script an interpreter is running: its first non-flag argument.
    private var script: String? {
        guard isInterpreter else { return nil }
        return args.dropFirst().first { !$0.hasPrefix("-") }
    }

    func scriptContains(_ text: String) -> Bool { script?.contains(text) ?? false }

    func scriptNamed(_ name: String) -> Bool {
        guard let last = script?.split(separator: "/").last else { return false }
        return last == name || last == name + ".js" || last == name + ".mjs"
    }

    func argsContain(_ text: String) -> Bool { args.prefix(6).contains { $0.contains(text) } }
}

public struct Classification: Sendable {
    /// Exactly one owner for every process that was passed in.
    public var owners: [Int32: Owner]
    /// For agent owners: the root process of each separate session.
    public var sessionRoots: [OwnerID: [Int32]]
}

/// Gives every process exactly one owner.
///
/// Precedence: container runtime, model server, agent session, then the app
/// macOS holds responsible for the process (which folds helpers, renderers and
/// XPC services into their app). A runtime, model server or agent also owns
/// everything it starts.
public struct OwnerClassifier: Sendable {
    private let bundleNames: any BundleNameResolving
    /// Keyed by process and executable: `exec` keeps the pid and start time but changes the program.
    private var directCache: [ImageKey: Int?] = [:]       // index into OwnerSignature.all
    private var bundleOwnerCache: [String: Owner] = [:]
    /// The app owner of a process depends only on its own and its responsible process's
    /// executables; the key includes the executable path, so `exec` is seen.
    private var appOwnerCache: [AppOwnerKey: Owner] = [:]

    private struct AppOwnerKey: Hashable {
        var process: ImageKey
        var responsible: Int32?
    }

    struct ImageKey: Hashable {
        var process: ProcessKey
        var path: String?
    }

    static let systemOwner = Owner(id: OwnerID(kind: .system, key: "system"), name: "macOS")
    private static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"]

    /// Entries held in the classifier's caches, for the bounded-memory tests.
    public var cacheSizes: (direct: Int, apps: Int, bundles: Int) { (directCache.count, appOwnerCache.count, bundleOwnerCache.count) }

    public init(bundleNames: any BundleNameResolving = SystemBundleNames()) {
        self.bundleNames = bundleNames
    }

    public mutating func classify(_ processes: [ProcessCounters]) -> Classification {
        var byPid: [Int32: ProcessCounters] = [:]
        byPid.reserveCapacity(processes.count)
        for p in processes { byPid[p.pid] = p }

        // 1. What each process is on its own.
        var direct: [Int32: Int] = [:]
        var liveKeys = Set<ImageKey>()
        liveKeys.reserveCapacity(processes.count)
        for p in processes {
            let imageKey = ImageKey(process: p.key, path: p.executablePath)
            liveKeys.insert(imageKey)
            let match: Int?
            if let cached = directCache[imageKey] {
                match = cached
            } else {
                let facts = ProcessFacts(p)
                match = OwnerSignature.all.firstIndex { $0.matches(facts) }
                directCache[imageKey] = match
            }
            if let match { direct[p.pid] = match }
        }
        if directCache.count > liveKeys.count * 2 + 64 {
            directCache = directCache.filter { liveKeys.contains($0.key) }
        }


        // 2. What each process inherits from the chain of parents that started it.
        var inherited: [Int32: Int?] = [:]
        func better(_ a: Int?, _ b: Int?) -> Int? {
            guard let a else { return b }
            guard let b else { return a }
            let pa = OwnerSignature.precedence(OwnerSignature.all[a].kind)
            let pb = OwnerSignature.precedence(OwnerSignature.all[b].kind)
            return pb < pa ? b : a      // ties go to `a`, the nearer one
        }
        func resolveInherited(_ pid: Int32) -> Int? {
            if let done = inherited[pid] { return done }
            // Walk up iteratively; a corrupt chain with a cycle just stops.
            var chain: [Int32] = []
            var seen = Set<Int32>()
            var cursor = pid
            var base: Int? = nil
            while cursor > 1, let p = byPid[cursor], seen.insert(cursor).inserted, chain.count < 64 {
                if let done = inherited[cursor] { base = done; break }
                chain.append(cursor)
                cursor = p.parentPid
            }
            for link in chain.reversed() {
                base = better(direct[link], base)
                inherited[link] = base
            }
            return inherited[pid] ?? nil
        }

        var owners: [Int32: Owner] = [:]
        owners.reserveCapacity(processes.count)
        var sessionRoots: [OwnerID: [Int32]] = [:]

        for p in processes {
            var match = resolveInherited(p.pid)
            if let r = p.responsiblePid, r != p.pid, byPid[r] != nil {
                match = better(match, resolveInherited(r))
            }
            if let match {
                let s = OwnerSignature.all[match]
                owners[p.pid] = Owner(id: OwnerID(kind: s.kind, key: s.key), name: s.name, bundlePath: s.bundle)
            } else {
                let key = AppOwnerKey(process: ImageKey(process: p.key, path: p.executablePath), responsible: p.responsiblePid)
                if let cached = appOwnerCache[key] {
                    owners[p.pid] = cached
                } else {
                    let owner = appOwner(for: p, byPid: byPid)
                    appOwnerCache[key] = owner
                    owners[p.pid] = owner
                }
            }
        }

        // Pruned after this sweep's entries are added, so the cache never exceeds twice the
        // live processes plus a margin, however many processes come and go.
        if appOwnerCache.count > liveKeys.count * 2 + 64 {
            appOwnerCache = appOwnerCache.filter { liveKeys.contains($0.key.process) }
        }

        // 3. Extensions and agents of apps that are not open. A bundle's helper, extension or
        // XPC service is charged to its app only while the app itself runs; otherwise
        // showing the app would claim it is open. Apple's apps go to macOS, others get a
        // separate "(extension)" row of their own kind.
        var running = Set<String>()
        for p in processes {
            if let owner = owners[p.pid], owner.id.kind == .app, let bundle = owner.bundlePath,
               Self.isMainExecutable(p.executablePath, of: bundle) { running.insert(bundle) }
        }
        for p in processes {
            guard let owner = owners[p.pid], owner.id.kind == .app, let bundle = owner.bundlePath,
                  !running.contains(bundle) else { continue }
            owners[p.pid] = backgroundOwner(for: owner, bundle: bundle)
        }

        // 4. Session roots: an agent process whose parent is not part of the same agent.
        for p in processes {
            guard let d = direct[p.pid], OwnerSignature.all[d].kind == .agentSession,
                  let owner = owners[p.pid], owner.id.kind == .agentSession, owner.id.key == OwnerSignature.all[d].key
            else { continue }
            let parentOwner = owners[p.parentPid]
            if parentOwner?.id != owner.id {
                sessionRoots[owner.id, default: []].append(p.pid)
            }
        }
        return Classification(owners: owners, sessionRoots: sessionRoots)
    }

    private mutating func appOwner(for p: ProcessCounters, byPid: [Int32: ProcessCounters]) -> Owner {
        let responsible = p.responsiblePid.flatMap { $0 != p.pid ? byPid[$0] : nil }
        for candidate in [responsible, p].compactMap({ $0 }) {
            if let path = candidate.executablePath, let bundle = Self.outermostAppBundle(in: path) {
                if let cached = bundleOwnerCache[bundle] { return cached }
                let fallback = String(WorktreeResolver.lastComponent(bundle).dropLast(4))
                let owner = Owner(id: OwnerID(kind: .app, key: bundle),
                                  name: bundleNames.displayName(forBundleAt: bundle) ?? fallback, bundlePath: bundle)
                bundleOwnerCache[bundle] = owner
                return owner
            }
        }
        let target = responsible ?? p
        if let path = target.executablePath {
            if Self.systemPrefixes.contains(where: path.hasPrefix) { return Self.systemOwner }
            return Owner(id: OwnerID(kind: .process, key: path), name: target.executableName)
        }
        if target.uid == 0 { return Self.systemOwner }
        return Owner(id: OwnerID(kind: .process, key: "name:" + target.name), name: target.name)
    }

    /// True when `path` is the app's own program, `<bundle>/Contents/MacOS/<name>`, not a
    /// helper, extension or service nested inside it.
    static func isMainExecutable(_ path: String?, of bundle: String) -> Bool {
        guard let path else { return false }
        let prefix = bundle + "/Contents/MacOS/"
        return path.hasPrefix(prefix) && !path.dropFirst(prefix.count).contains("/")
    }

    private mutating func backgroundOwner(for app: Owner, bundle: String) -> Owner {
        let key = bundle + "#background"
        if let cached = bundleOwnerCache[key] { return cached }
        let apple = bundle.hasPrefix("/System/")
            || (bundleNames.identifier(forBundleAt: bundle)?.hasPrefix("com.apple.") ?? false)
        let owner = apple ? Self.systemOwner
            : Owner(id: OwnerID(kind: .appExtension, key: key), name: "\(app.name) (extension)", bundlePath: bundle)
        bundleOwnerCache[key] = owner
        return owner
    }

    /// "/Applications/Foo.app/Contents/…/Helper.app/…" -> "/Applications/Foo.app".
    static func outermostAppBundle(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }
}
