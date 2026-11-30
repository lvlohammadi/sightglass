import Foundation
import Synchronization
import SightglassAI
import SightglassDeveloper
import SightglassEngine
import SightglassHistory
import SightglassInsights
import SightglassNetwork
import SightglassPackages

// The `--demo` data set for every module store, the network and AI feeds and the history the
// timeline, insights and receipts read. Every name is invented or a well-known public app or
// tool; hosts are example.com-style; projects live under /Users/demo/Projects. Values depend
// only on the time they are built for (and the time zone, for the day and night rhythm), so
// the same moment always gives the same figures.
extension DemoMode {
    /// Every module store over the fixtures, with 90 days of history already filled.
    @MainActor static func stores() -> ModuleStores {
        let built = Date()
        return ModuleStores(
            developer: ModuleStore(interval: .seconds(2)) { DemoFixtures.developer(now: Date()) },
            packages: ModuleStore(interval: .seconds(600)) { DemoFixtures.packages(now: Date()) },
            network: ModuleStore(interval: .seconds(1)) { try DemoFixtures.networkSample(now: Date()) },
            ai: ModuleStore(interval: .seconds(5)) { try DemoFixtures.ai(now: Date()) },
            history: DemoHistory.days(90, ending: built))
    }

    static func networkSource() -> any NetworkFeedSource { DemoNetworkSource() }
    static func aiSource() -> any AIFeedSource { DemoAISource() }

    /// The listening ports the developer views and the search palette show in demo.
    static var listeningPorts: [ListeningPort] { DemoFixtures.ports }
}

// MARK: - JSON

/// Builds values whose types have no public initialiser (they are only ever decoded or made
/// by their module) from JSON, the way they arrive from a real source.
enum DemoJSON {
    static func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
    }

    static func decode<T: Decodable>(_ type: T.Type = T.self, _ object: Any) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]))
    }

    /// A date as `JSONEncoder` writes it by default.
    static func date(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate }
    static func measured(_ value: Any) -> [String: Any] { ["state": "measured", "value": value] }
    static func estimated(_ value: Any) -> [String: Any] { ["state": "estimated", "value": value] }
    static func unavailable(_ reason: String) -> [String: Any] { ["state": "unavailable", "reason": reason] }
}

// MARK: - Fixtures

enum DemoFixtures {
    static let home = "/Users/demo"

    /// A local cluster with pods in mixed states; the metrics API answers for the running ones.
    static var kubernetes: KubernetesState {
        let none = "The metrics API did not answer"
        return KubernetesState(context: "kind-atlas", server: "https://127.0.0.1:6443", namespaces: ["atlas", "default", "kube-system"], pods: [
            KubernetesPod(namespace: "atlas", name: "api-6d8f7c9b4-k2m9x", state: "Running", ready: "1/1", restarts: 0,
                          cpu: .measured(0.034), memoryBytes: .measured(148 << 20)),
            KubernetesPod(namespace: "atlas", name: "search-indexer-7f5d6-p4q8w", state: "Pending", ready: "0/1", restarts: 0,
                          cpu: .unavailable(none), memoryBytes: .unavailable(none)),
            KubernetesPod(namespace: "atlas", name: "worker-58c9d7f6b-z7n3v", state: "CrashLoopBackOff", ready: "0/1", restarts: 9,
                          cpu: .unavailable(none), memoryBytes: .unavailable(none)),
            KubernetesPod(namespace: "kube-system", name: "coredns-5d78c9869d-8hj2s", state: "Running", ready: "1/1", restarts: 1,
                          cpu: .measured(0.003), memoryBytes: .measured(22 << 20)),
        ])
    }

    /// A context whose cluster is not on this Mac: named, never asked. Only its own gallery entry
    /// shows it; the demo's Developer area has the local cluster alone.
    static var kubernetesRemote: KubernetesState {
        KubernetesState(context: "staging", server: "https://k8s.example.com:6443",
                        unreadReason: "The current context points at a cluster that is not on this Mac; Sightglass reads only local clusters",
                        namespaces: [], pods: [])
    }
    static let projects = "/Users/demo/Projects"
    static let gib: Double = 1_073_741_824
    static let mib: Double = 1_048_576

    /// A stable 64-character hex id from a seed (container ids, commit hashes).
    static func hex(_ seed: UInt64, length: Int = 64) -> String {
        var state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        var out = ""
        while out.count < length {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            out += String(format: "%016llx", state)
        }
        return String(out.prefix(length))
    }

    // MARK: Owners (shared by the history, ports and processes)

    static let safari = Owner(id: OwnerID(kind: .app, key: "/Applications/Safari.app"), name: "Safari", bundlePath: "/Applications/Safari.app")
    static let xcode = Owner(id: OwnerID(kind: .app, key: "/Applications/Xcode.app"), name: "Xcode", bundlePath: "/Applications/Xcode.app")
    static let music = Owner(id: OwnerID(kind: .app, key: "/System/Applications/Music.app"), name: "Music", bundlePath: "/System/Applications/Music.app")
    static let docker = Owner(id: OwnerID(kind: .containerRuntime, key: "docker"), name: "Docker", bundlePath: "/Applications/Docker.app")
    static let claude = Owner(id: OwnerID(kind: .agentSession, key: "claude-code"), name: "Claude Code")
    static let ollama = Owner(id: OwnerID(kind: .modelServer, key: "ollama"), name: "Ollama", bundlePath: "/Applications/Ollama.app")
    static let codex = Owner(id: OwnerID(kind: .agentSession, key: "codex"), name: "Codex")
    static let photos = Owner(id: OwnerID(kind: .app, key: "com.apple.Photos"), name: "Photos", bundlePath: "/System/Applications/Photos.app")
    static let node = Owner(id: OwnerID(kind: .process, key: "node"), name: "node")

    // MARK: Developer

    static let runtime = ContainerRuntimeEndpoint(kind: .dockerDesktop, socketPath: "/Users/demo/.docker/run/docker.sock",
                                                  resolvedPath: "/Users/demo/.docker/run/docker.sock")

    static var ports: [ListeningPort] {
        [ListeningPort(port: 3000, proto: "tcp", addresses: ["127.0.0.1", "::1"], pid: 3010, processName: "node", owner: node),
         ListeningPort(port: 5432, proto: "tcp", addresses: ["127.0.0.1"], pid: 901, processName: "com.docker.backend", owner: docker),
         ListeningPort(port: 6379, proto: "tcp", addresses: ["127.0.0.1"], pid: 901, processName: "com.docker.backend", owner: docker),
         ListeningPort(port: 8080, proto: "tcp", addresses: ["127.0.0.1"], pid: 901, processName: "com.docker.backend", owner: docker),
         ListeningPort(port: 11434, proto: "tcp", addresses: ["127.0.0.1"], pid: 950, processName: "ollama", owner: ollama)]
    }

    static func worktree(_ path: String, repo: String, branch: String, now: Date, main: Bool = false, changed: Int = 0,
                         staged: Int = 0, untracked: Int = 0, ahead: Int = 0, behind: Int = 0, merged: Bool = false,
                         committedAgo: TimeInterval, sizeMB: Double, seed: UInt64,
                         activity: WorktreeActivity = .none, derivedData: (path: String, gb: Double)? = nil) -> Worktree {
        let root = projects + "/" + repo
        let head = hex(seed, length: 40)
        let status = GitStatus(branch: branch, headOID: head, upstream: "origin/\(branch)", ahead: ahead, behind: behind,
                               staged: staged, unstaged: changed - staged - untracked, untracked: untracked, conflicted: 0,
                               changedEntries: changed)
        return Worktree(
            path: path, repository: repo, repositoryRoot: root, isMain: main, branch: branch, head: head, isDetached: false,
            isLocked: false, isPrunable: false, changedFiles: .measured(changed), changes: status, upstream: "origin/\(branch)",
            ahead: .measured(ahead), behind: .measured(behind), lastCommit: .measured(now.addingTimeInterval(-committedAgo)),
            defaultBranch: "main", isDefaultBranch: main,
            merged: main ? .unavailable("This is the default branch") : .measured(merged), mergedInto: merged ? ["main"] : [],
            size: .measured(UInt64(sizeMB * mib)), sizeMeasuredAt: now.addingTimeInterval(-90), activity: activity,
            derivedData: derivedData.map { [$0.path] } ?? [],
            derivedDataSize: .measured(UInt64((derivedData?.gb ?? 0) * gib)))
    }

    static func worktrees(now: Date) -> [Worktree] {
        let search = projects + "/atlas-worktrees/search"
        return [
            worktree(projects + "/atlas", repo: "atlas", branch: "main", now: now, main: true, behind: 2, committedAgo: 26 * 3_600,
                     sizeMB: 1_420, seed: 11,
                     activity: WorktreeActivity(processes: [], ports: [],
                                                containers: [.init(id: hex(101), name: "postgres-1", basis: "compose working directory")])),
            worktree(search, repo: "atlas", branch: "feature/search", now: now, changed: 7, staged: 2, untracked: 1, ahead: 3,
                     committedAgo: 38 * 60, sizeMB: 640, seed: 12,
                     activity: WorktreeActivity(processes: [.init(pid: 3001, name: "claude", owner: "Claude Code"),
                                                            .init(pid: 3010, name: "node", owner: "node")],
                                                ports: [ports[0]], containers: [])),
            worktree(projects + "/atlas-worktrees/sync-retry", repo: "atlas", branch: "fix/sync-retry", now: now, merged: true,
                     committedAgo: 3 * 86_400, sizeMB: 610, seed: 13),
            worktree(projects + "/harbor", repo: "harbor", branch: "main", now: now, main: true, changed: 2, ahead: 1,
                     committedAgo: 5 * 3_600, sizeMB: 980, seed: 14,
                     activity: WorktreeActivity(processes: [.init(pid: 1510, name: "Xcode", owner: "Xcode")], ports: [], containers: []),
                     derivedData: ("/Users/demo/Library/Developer/Xcode/DerivedData/Harbor-dmqzkvlbpfaxtg", 3.2)),
            worktree(projects + "/harbor-worktrees/offline-cache", repo: "harbor", branch: "feature/offline-cache", now: now,
                     changed: 12, staged: 0, untracked: 3, ahead: 5, behind: 1, committedAgo: 2 * 3_600, sizeMB: 455, seed: 15),
        ]
    }

    static func agents(now: Date) -> [AgentSession] {
        func agent(_ tool: String, key: String, pid: Int32, worktree: String, startedAgo: Double, cpu: Double, memoryMB: Double,
                   waiting: Bool, basis: String) -> AgentSession {
            let started = now.addingTimeInterval(-startedAgo)
            return AgentSession(id: "\(key):\(pid):\(UInt64(DemoJSON.date(started) * 1e6))", tool: tool, toolKey: key, pid: pid,
                                startedAt: started, elapsedSeconds: startedAgo, workingDirectory: worktree, worktree: worktree,
                                pids: [pid, pid + 9, pid + 14], cpu: .measured(cpu), memoryBytes: UInt64(memoryMB * mib),
                                energyWatts: .estimated(waiting ? 0.05 : 1.4), cpuTimeSeconds: startedAgo * (waiting ? 0.02 : 0.21),
                                activity: .estimated(waiting ? .waiting : .working), activityBasis: basis)
        }
        return [
            agent("Claude Code", key: "claude-code", pid: 3001, worktree: projects + "/atlas-worktrees/search", startedAgo: 52 * 60,
                  cpu: 0.27, memoryMB: 512, waiting: false, basis: "Claude Code's session file says it is busy"),
            agent("Codex", key: "codex", pid: 4120, worktree: projects + "/harbor-worktrees/offline-cache", startedAgo: 2.4 * 3_600,
                  cpu: 0.004, memoryMB: 188, waiting: true, basis: "Under 5% of a core for the last 30 s"),
            agent("Claude Code", key: "claude-code", pid: 3402, worktree: projects + "/harbor", startedAgo: 18 * 60,
                  cpu: 0.006, memoryMB: 396, waiting: true, basis: "Claude Code's session file says it is waiting for you"),
        ]
    }

    static func container(_ name: String, image: String, service: String, seed: UInt64, now: Date, running: Bool = true,
                          cpu: Double = 0, memoryMB: Double = 0, port: (host: UInt16, container: UInt16)? = nil,
                          health: String? = nil, upHours: Double = 3.4) -> ContainerInfo {
        let limit = UInt64(8 * gib)
        let memory = UInt64(memoryMB * mib)
        let figures = running ? ContainerFigures(
            cpuPercent: .measured(cpu), memoryUsedBytes: .measured(memory), memoryLimitBytes: .measured(limit),
            memoryPercent: .measured(Double(memory) / Double(limit) * 100),
            networkReceivedBytes: .measured(UInt64(memoryMB * 91_000)), networkSentBytes: .measured(UInt64(memoryMB * 37_000)),
            blockReadBytes: .measured(UInt64(memoryMB * 210_000)), blockWrittenBytes: .measured(UInt64(memoryMB * 64_000)),
            pids: .measured(UInt64(4 + seed % 9)), readAt: nil, windowSeconds: 2) : nil
        return ContainerInfo(
            id: hex(seed), name: name, image: image, state: running ? "running" : "exited",
            statusText: running ? "Up \(Int(upHours)) hours" + (health.map { " (\($0))" } ?? "") : "Exited (0) 2 days ago",
            createdAt: now.addingTimeInterval(-upHours * 3_600 - 86_400),
            compose: ComposeInfo(project: "atlas", service: service, workingDirectory: projects + "/atlas",
                                 configFiles: [projects + "/atlas/compose.yaml"]),
            ports: port.map { [PublishedPort(hostIP: "127.0.0.1", hostPort: $0.host, containerPort: $0.container, proto: "tcp")] } ?? [],
            bindSources: [projects + "/atlas"], health: health, restartCount: .measured(0), oomKilled: false,
            exitCode: running ? nil : 0, limits: ContainerLimits(restartPolicy: "unless-stopped"), figures: figures,
            figuresUnavailableReason: running ? nil : "Not running", worktree: projects + "/atlas")
    }

    static func developer(now: Date) -> DeveloperSnapshot {
        let containers = [
            container("postgres-1", image: "postgres:17", service: "postgres", seed: 101, now: now, cpu: 1.8, memoryMB: 214,
                      port: (5432, 5432), health: "healthy"),
            container("redis-1", image: "redis:7-alpine", service: "redis", seed: 102, now: now, cpu: 0.4, memoryMB: 18,
                      port: (6379, 6379), health: "healthy"),
            container("api-1", image: "atlas-api:dev", service: "api", seed: 103, now: now, cpu: 3.2, memoryMB: 342, port: (8080, 8080)),
            container("worker-1", image: "atlas-worker:dev", service: "worker", seed: 104, now: now, cpu: 6.5, memoryMB: 268),
            container("mailpit-1", image: "axllent/mailpit:latest", service: "mailpit", seed: 105, now: now, running: false),
        ]
        let docker = RuntimeState(endpoint: runtime, name: "Docker Desktop", version: "29.1.3", apiVersion: "1.52", machineCPUs: 6,
                                  machineMemoryBytes: Int64(8 * gib), error: nil, containers: containers,
                                  hostCost: RuntimeHostCost(cpu: .measured(0.14), memoryBytes: UInt64(3.7 * gib),
                                                            energyWatts: .estimated(0.6), processCount: 9, owner: "Docker"))
        return DeveloperSnapshot(takenAt: now, windowSeconds: 2, worktrees: worktrees(now: now), agents: agents(now: now),
                                 runtimes: [docker], gitUnavailableReason: nil)
    }

    /// Disk use as Docker Desktop reports it, decoded the way a real response is.
    static var runtimeDisk: RuntimeDisk {
        let json = #"{"ImageUsage":{"ActiveCount":4,"TotalCount":9,"TotalSize":6873452544,"Reclaimable":2147483648},"#
            + #""ContainerUsage":{"ActiveCount":4,"TotalCount":5,"TotalSize":48234496,"Reclaimable":1048576},"#
            + #""VolumeUsage":{"ActiveCount":2,"TotalCount":4,"TotalSize":1610612736,"Reclaimable":268435456},"#
            + #""BuildCacheUsage":{"TotalCount":31,"TotalSize":1395864371,"Reclaimable":943718400}}"#
        return (try? DockerClient.decodeDiskUsage(Data(json.utf8))) ?? DockerClient.emptyDisk
    }

    // MARK: Packages

    static func size(_ path: String, _ bytes: Double, files: Int = 12_000) -> SizeReport? {
        let b = UInt64(bytes)
        let object: [String: Any] = [
            "path": path, "allocatedBytes": b, "kilobytes": b / 1024, "exclusiveBytes": DemoJSON.measured(b),
            "hardLinkedOutsideBytes": 0, "cloneSharedBytes": DemoJSON.measured(0), "logicalBytes": b, "files": files,
            "directories": files / 9, "symlinks": 0, "unreadableCount": 0, "unreadableSamples": [String](),
            "skippedMountPoints": [String](), "complete": true, "method": "demo",
        ]
        return try? DemoJSON.decode(SizeReport.self, object)
    }

    static func caches() -> [SharedCache] {
        func cache(_ id: String, tool: String, _ ecosystem: Ecosystem, _ name: String, _ kind: CacheKind, _ path: String, gb: Double,
                   clean: ToolCommand? = nil, noCommand: String? = nil) -> SharedCache {
            SharedCache(id: id, toolID: tool, ecosystem: ecosystem, name: name, kind: kind, path: path, locationSource: "default",
                        size: size(path, gb * 1e9), cleanCommand: clean, noCommandReason: noCommand)
        }
        return [
            cache("xcode.deriveddata", tool: "xcode", .apple, "Xcode DerivedData", .buildCache,
                  home + "/Library/Developer/Xcode/DerivedData", gb: 8.4, noCommand: "Xcode has no command that empties DerivedData"),
            cache("pnpm.store", tool: "pnpm", .javascript, "pnpm store", .packageStore, home + "/Library/pnpm/store", gb: 4.2,
                  clean: ToolCommand(executable: "pnpm", arguments: ["store", "prune"], effect: "Removes packages no project references")),
            cache("npm.cache", tool: "npm", .javascript, "npm cache", .downloadCache, home + "/.npm/_cacache", gb: 2.9,
                  clean: ToolCommand(executable: "npm", arguments: ["cache", "clean", "--force"], effect: "Empties npm's download cache")),
            cache("homebrew.cache", tool: "brew", .homebrew, "Homebrew download cache", .downloadCache,
                  home + "/Library/Caches/Homebrew", gb: 1.6,
                  clean: ToolCommand(executable: "brew", arguments: ["cleanup", "--prune=all"], effect: "Removes old downloads and versions")),
            cache("swiftpm.cache", tool: "swift", .apple, "SwiftPM repository cache", .downloadCache,
                  home + "/Library/Caches/org.swift.swiftpm", gb: 1.1,
                  clean: ToolCommand(executable: "swift", arguments: ["package", "purge-cache"], effect: "Empties SwiftPM's shared cache")),
            cache("pip.cache", tool: "pip", .python, "pip cache", .downloadCache, home + "/Library/Caches/pip", gb: 0.62,
                  clean: ToolCommand(executable: "pip3", arguments: ["cache", "purge"], effect: "Empties pip's wheel and download cache")),
        ]
    }

    static func used(_ now: Date, daysAgo: Double, path: String) -> LastUsed {
        LastUsed(date: .measured(now.addingTimeInterval(-daysAgo * 86_400)), evidence: .modification(path: path))
    }

    static func toolchains(now: Date) -> [Toolchain] {
        func chain(_ manager: String, _ runtime: String, _ ecosystem: Ecosystem, _ version: String, _ path: String, default isDefault: Bool,
                   mb: Double, daysAgo: Double, uninstall: [String]? = nil) -> Toolchain {
            Toolchain(managerID: manager, runtime: runtime, ecosystem: ecosystem, version: DetectedVersion(version: version, source: manager),
                      path: path, executablePath: nil, isDefault: isDefault, size: size(path, mb * 1e6, files: 4_000),
                      lastUsed: used(now, daysAgo: daysAgo, path: path),
                      uninstallCommand: uninstall.map { ToolCommand(executable: manager, arguments: $0, effect: "Removes \(runtime) \(version)") })
        }
        return [
            chain("nvm", "node", .javascript, "24.11.0", home + "/.nvm/versions/node/v24.11.0", default: true, mb: 196, daysAgo: 0),
            chain("nvm", "node", .javascript, "20.18.1", home + "/.nvm/versions/node/v20.18.1", default: false, mb: 171, daysAgo: 142,
                  uninstall: ["uninstall", "20.18.1"]),
            chain("uv", "python", .python, "3.13.1", home + "/.local/share/uv/python/cpython-3.13.1-macos-aarch64-none", default: true,
                  mb: 88, daysAgo: 1),
            chain("pyenv", "python", .python, "3.11.9", home + "/.pyenv/versions/3.11.9", default: false, mb: 212, daysAgo: 230,
                  uninstall: ["uninstall", "-f", "3.11.9"]),
            chain("xcode", "swift", .apple, "6.4", "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain",
                  default: true, mb: 4_800, daysAgo: 0),
            chain("rbenv", "ruby", .ruby, "3.4.1", home + "/.rbenv/versions/3.4.1", default: true, mb: 64, daysAgo: 21,
                  uninstall: ["uninstall", "-f", "3.4.1"]),
        ]
    }

    static func jobs(now: Date) -> [RunningJob] {
        [RunningJob(pid: 5120, toolID: "pnpm", ecosystem: .javascript, action: "install", commandLine: "pnpm install",
                    workingDirectory: projects + "/atlas-worktrees/search", startedAt: now.addingTimeInterval(-34))]
    }

    static func packages(now: Date) -> PackagesInventory {
        PackagesInventory(caches: caches(), toolchains: toolchains(now: now), runningJobs: jobs(now: now))
    }

    /// The Packages area's scan: the inventory plus package managers and dependency folders.
    static func packagesUpdate(now: Date) -> PackagesUpdate {
        func tool(_ id: String, _ name: String, _ ecosystem: Ecosystem, _ path: String, _ version: String) -> DetectedTool {
            DetectedTool(id: id, name: name, ecosystem: ecosystem, executablePath: path,
                         version: .measured(DetectedVersion(version: version, source: "\(id) --version")), evidence: [])
        }
        func folder(_ project: String, _ sub: String, _ kind: DependencyKind, manifest: String, lock: String?, tool: String,
                    hint: String, gb: Double, daysAgo: Double, linked: String? = nil) -> DependencyFolder {
            let projectPath = projects + "/" + project
            return DependencyFolder(path: projectPath + "/" + sub, kind: kind, projectPath: projectPath,
                                    rebuildSource: RebuildSource(manifest: manifest, lockfile: lock, toolID: tool, rebuildHint: hint),
                                    installedBy: tool, linkedStore: linked, size: size(projectPath + "/" + sub, gb * 1e9),
                                    lastUsed: used(now, daysAgo: daysAgo, path: lock ?? manifest))
        }
        let tools = [
            tool("npm", "npm", .javascript, "/opt/homebrew/bin/npm", "11.6.2"),
            tool("pnpm", "pnpm", .javascript, "/opt/homebrew/bin/pnpm", "10.20.0"),
            tool("uv", "uv", .python, "/opt/homebrew/bin/uv", "0.9.7"),
            tool("pip", "pip", .python, "/opt/homebrew/bin/pip3", "25.3"),
            tool("swift", "SwiftPM", .apple, "/usr/bin/swift", "6.4"),
            tool("cargo", "cargo", .rust, home + "/.cargo/bin/cargo", "1.91.0"),
            tool("brew", "Homebrew", .homebrew, "/opt/homebrew/bin/brew", "4.6.20"),
        ]
        let folders = [
            folder("atlas", "node_modules", .nodeModules, manifest: "package.json", lock: "pnpm-lock.yaml", tool: "pnpm",
                   hint: "pnpm install", gb: 0.91, daysAgo: 0.2, linked: home + "/Library/pnpm/store"),
            folder("atlas-worktrees/search", "node_modules", .nodeModules, manifest: "package.json", lock: "pnpm-lock.yaml",
                   tool: "pnpm", hint: "pnpm install", gb: 0.88, daysAgo: 0, linked: home + "/Library/pnpm/store"),
            folder("harbor", ".build", .swiftBuild, manifest: "Package.swift", lock: "Package.resolved", tool: "swift",
                   hint: "swift build", gb: 2.3, daysAgo: 0.1),
            folder("lumen", ".venv", .pythonVirtualEnv, manifest: "pyproject.toml", lock: "uv.lock", tool: "uv", hint: "uv sync",
                   gb: 1.4, daysAgo: 38),
            folder("quill", "target", .cargoTarget, manifest: "Cargo.toml", lock: "Cargo.lock", tool: "cargo", hint: "cargo build",
                   gb: 3.6, daysAgo: 96),
        ]
        let caches = caches()
        let chains = toolchains(now: now)
        return PackagesUpdate(tools: tools, caches: caches, toolchains: chains, folders: folders, jobs: jobs(now: now),
                              summaries: PackagesScanner.summarize(tools: tools, caches: caches, folders: folders, toolchains: chains),
                              roots: [projects])
    }

    // MARK: Network

    static let safariApp = AppRef(safari)
    static let musicApp = AppRef(music)
    static let mailApp = AppRef(key: "app:/System/Applications/Mail.app", name: "Mail", kind: .app)
    static let xcodeApp = AppRef(xcode)
    static let dockerApp = AppRef(docker)
    static let claudeApp = AppRef(claude)

    static func site(_ host: String) -> Site {
        Site(key: "name:\(host)", label: host, hostName: host, address: nil, nameSource: .observedOnThisMac, role: nil, isEstimated: false)
    }

    /// Traffic per app and site over one hour of a working day; reports scale it.
    static let hourSlices: [(app: AppRef, host: String, rx: Double, tx: Double)] = [
        (safariApp, "www.example.com", 118e6, 6.1e6),
        (safariApp, "cdn.example.net", 96e6, 1.2e6),
        (safariApp, "video.example.org", 74e6, 0.9e6),
        (musicApp, "audio.example.net", 52e6, 0.4e6),
        (dockerApp, "registry.example.com", 41e6, 2.2e6),
        (xcodeApp, "updates.example.org", 23e6, 0.3e6),
        (claudeApp, "api.example.com", 6.4e6, 3.8e6),
        (mailApp, "mail.example.com", 3.1e6, 0.8e6),
        (safariApp, "fonts.example.net", 2.2e6, 0.1e6),
    ]

    static func slices(scale: Double) -> [TrafficSlice] {
        hourSlices.map { s in
            TrafficSlice(app: s.app, site: site(s.host), interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false,
                         amount: TrafficAmount(rxBytes: UInt64(s.rx * scale), txBytes: UInt64(s.tx * scale),
                                               rxPackets: UInt64(s.rx * scale / 1_400), txPackets: UInt64(s.tx * scale / 900)))
        }
    }

    /// A report over `range` up to `now`, as if a working day's traffic had been recorded.
    static func report(range: DateInterval, now: Date, windowSeconds: Double? = nil, scope: InterfaceScope = .external,
                       grouping: SiteGrouping = .fullName) -> TrafficReport {
        let end = min(range.end, now)
        // Only the week the store keeps counts, so a month is never more than seven days of traffic
        // and every period adds up with the shorter ones.
        let kept = max(range.start, now.addingTimeInterval(-7 * 86_400))
        let hours = windowSeconds.map { $0 / 3_600 } ?? max(0, end.timeIntervalSince(kept)) / 3_600 * 0.42
        let slices = slices(scale: hours)
        let rx = slices.reduce(UInt64(0)) { $0 + $1.amount.rxBytes }
        let tx = slices.reduce(UInt64(0)) { $0 + $1.amount.txBytes }
        let interfaces = [InterfaceAmount(interface: "en0", displayName: "Wi-Fi", kind: .physical,
                                          rxBytes: rx + rx / 40, txBytes: tx + tx / 25)]
        let covered = windowSeconds == nil ? DateInterval(start: max(range.start, now.addingTimeInterval(-7 * 86_400)), end: end) : nil
        return TrafficReport.build(range: range, covered: covered, windowSeconds: windowSeconds, slices: slices, interfaces: interfaces,
                                   scope: scope, grouping: grouping, attributionAvailable: true)
    }

    static func networkSample(now: Date) throws -> NetworkSample {
        let window = 1.0
        // A little movement from second to second, the same for the same second.
        let wobble = 0.75 + 0.5 * DemoHistory.noise(floor(now.timeIntervalSince1970))
        let live = report(range: DateInterval(start: now.addingTimeInterval(-window), end: now), now: now,
                          windowSeconds: window * wobble, scope: .external)
        let rx = live.interfaces.first?.measuredRx ?? 0
        let tx = live.interfaces.first?.measuredTx ?? 0
        let rate: [String: Any] = ["rxBytesPerSecond": Double(rx) / window, "txBytesPerSecond": Double(tx) / window]
        let interface: [String: Any] = [
            "interface": "en0", "displayName": "Wi-Fi", "kind": "physical", "isPrimary": true,
            "window": try DemoJSON.object(TrafficAmount(rxBytes: rx, txBytes: tx)), "rate": rate,
        ]
        let object: [String: Any] = [
            "takenAt": DemoJSON.date(now), "windowSeconds": window, "interfaces": [interface],
            "apps": DemoJSON.measured(try DemoJSON.object(live.apps)), "sites": DemoJSON.measured(try DemoJSON.object(live.sites)),
            "connections": DemoJSON.measured([Any]()), "reconciliation": try DemoJSON.object(live.interfaces),
            "unboundAttributed": try DemoJSON.object(TrafficAmount.zero), "sampleCPUSeconds": 0.0011, "flowCount": 46,
        ]
        return try DemoJSON.decode(NetworkSample.self, object)
    }

    static let router = "192.0.2.1"

    static func link() throws -> LinkDetails {
        let wifi: [String: Any] = [
            "interface": "en0", "rssi": DemoJSON.measured(-52), "noise": DemoJSON.measured(-94), "channel": DemoJSON.measured(149),
            "band": DemoJSON.measured("5 GHz"), "widthMHz": DemoJSON.measured(80), "transmitRateMbps": DemoJSON.measured(1_201.0),
            "security": DemoJSON.measured("WPA3 Personal"), "networkName": DemoJSON.measured("Home"), "powerOn": true,
        ]
        let object: [String: Any] = [
            "primaryInterface": "en0", "primaryDisplayName": "Wi-Fi", "wifi": wifi, "ethernetSpeeds": [String: UInt64](),
            "primaryLinkRate": DemoJSON.measured(UInt64(1_201_000_000)),
            "addresses": [["interface": "en0", "address": "192.0.2.24", "prefixLength": 24]],
            "routerIPv4": router, "dnsServers": ["192.0.2.53"], "searchDomains": [String](),
        ]
        return try DemoJSON.decode(LinkDetails.self, object)
    }

    static func noTunnel() throws -> TunnelState {
        try DemoJSON.decode(TunnelState.self, [
            "active": false, "publicDestinationsThroughTunnel": 0, "publicDestinationsTested": 16, "fullTunnel": false,
            "splitNetworks": [String](), "evidence": ["No tunnel interface carries a default route"],
        ] as [String: Any])
    }

    /// Router round trips for probe `n`: 3 to 6 ms, never lost.
    static func roundTrip(_ n: Int) -> Double { 0.0032 + 0.0026 * DemoHistory.noise(Double(n) * 1.37) }

    static func probe(_ n: Int, now: Date) -> ProbeResult? {
        IPAddress(router).map { ProbeResult(target: $0, sentAt: now, sequence: UInt16(truncatingIfNeeded: n), roundTrip: roundTrip(n), ttl: 64, error: nil) }
    }

    static func qualityRound(_ n: Int, now: Date, dnsHost: String?) throws -> QualityRound {
        var object: [String: Any] = ["at": DemoJSON.date(now)]
        if let probe = probe(n, now: now) { object["router"] = try DemoJSON.object(probe) }
        if let dnsHost { object["dns"] = ["host": dnsHost, "seconds": 0.011 + 0.006 * DemoHistory.noise(Double(n)), "addresses": [String]()] }
        return try DemoJSON.decode(QualityRound.self, object)
    }

    static func qualityReport(rounds: Int, now: Date) throws -> QualityReport {
        let probes = (0..<max(rounds, 24)).compactMap { probe($0, now: now.addingTimeInterval(Double($0 - 24) * 5)) }
        return try DemoJSON.decode(QualityReport.self, [
            "router": router, "routerStats": try DemoJSON.object(QualityStats(probes)), "publicPathIsTunnel": false,
            "dnsSeconds": [0.012, 0.009, 0.014, 0.011, 0.016], "drops": [Any](), "rounds": max(rounds, 24),
        ] as [String: Any])
    }

    static func speedTest(now: Date) throws -> SightglassNetwork.SpeedTestResult {
        try DemoJSON.decode(SightglassNetwork.SpeedTestResult.self, [
            "startedAt": DemoJSON.date(now.addingTimeInterval(-14)), "endedAt": DemoJSON.date(now),
            "downloadBitsPerSecond": 412e6, "uploadBitsPerSecond": 38e6, "responsivenessRPM": 1_840.0,
            "baseRTTMilliseconds": 14.0, "downloadBytes": UInt64(721_000_000), "uploadBytes": UInt64(66_500_000),
            "interface": "en0", "proxied": false,
        ] as [String: Any])
    }

    // MARK: AI

    static func estimate(_ window: UsageWindowKind, start: Date, end: Date, byModel: [String: TokenTotals],
                         codeRequests: Int? = nil) throws -> UsageEstimate {
        let total = byModel.values.reduce(TokenTotals.zero) { a, b in
            TokenTotals(messages: a.messages + b.messages, inputTokens: a.inputTokens + b.inputTokens,
                        outputTokens: a.outputTokens + b.outputTokens, cacheReadTokens: a.cacheReadTokens + b.cacheReadTokens,
                        cacheWriteTokens: a.cacheWriteTokens + b.cacheWriteTokens)
        }
        var object: [String: Any] = [
            "window": window.rawValue, "start": DemoJSON.date(start), "end": DemoJSON.date(end),
            "totals": DemoJSON.estimated(try DemoJSON.object(total)), "byModel": try DemoJSON.object(byModel),
            "newestEntry": DemoJSON.date(end.addingTimeInterval(-25)),
        ]
        if let codeRequests {
            object["codeRequests"] = DemoJSON.measured(codeRequests)
            object["codeRequestsByModel"] = ["auto": codeRequests]
        }
        return try DemoJSON.decode(UsageEstimate.self, object)
    }

    static func limit(_ id: String, _ label: String, length: Double, used: Double, resetsIn: Double, now: Date, active: Bool) -> LimitWindow {
        let resets = now.addingTimeInterval(resetsIn)
        return LimitWindow(id: id, label: label, lengthSeconds: length,
                           used: .judge(.measured(used), asOf: now.addingTimeInterval(-40), now: now, maxAge: 900, validUntil: resets),
                           resetsAt: resets, countdownSeconds: LimitArithmetic.countdown(to: resets, now: now), isActive: active)
    }

    static func tokens(_ messages: Int, input: Int, output: Int, cacheRead: Int, cacheWrite: Int) -> TokenTotals {
        TokenTotals(messages: messages, inputTokens: input, outputTokens: output, cacheReadTokens: cacheRead, cacheWriteTokens: cacheWrite)
    }

    static func usage(now: Date, agents: [AgentSession], calendar: Calendar) throws -> [ToolUsage] {
        let dayStart = calendar.startOfDay(for: now)
        let weekStart = now.addingTimeInterval(-7 * 86_400)
        let blockStart = now.addingTimeInterval(-2 * 3_600 - 50 * 60)

        var claude = ToolUsage.notInstalled(.claudeCode, looked: [], at: now)
        claude.installed = true
        claude.source = .statusLine
        claude.plan = "max"
        claude.limits = [limit("five-hour", "5-hour", length: 5 * 3_600, used: 0.38, resetsIn: 2 * 3_600 + 10 * 60, now: now, active: true),
                         limit("weekly", "Weekly", length: 7 * 86_400, used: 0.61, resetsIn: 2 * 86_400 + 7 * 3_600, now: now, active: false)]
        claude.limitsUnavailableReason = nil
        claude.estimates = [
            try estimate(.currentBlock, start: blockStart, end: now, byModel: [
                "claude-sonnet-4-5": tokens(212, input: 48_200, output: 161_000, cacheRead: 9_840_000, cacheWrite: 612_000)]),
            try estimate(.today, start: dayStart, end: now, byModel: [
                "claude-sonnet-4-5": tokens(486, input: 112_000, output: 388_000, cacheRead: 23_100_000, cacheWrite: 1_420_000),
                "claude-haiku-4-5": tokens(131, input: 51_000, output: 22_000, cacheRead: 2_300_000, cacheWrite: 180_000)]),
            try estimate(.last7Days, start: weekStart, end: now, byModel: [
                "claude-sonnet-4-5": tokens(2_940, input: 690_000, output: 2_310_000, cacheRead: 141_000_000, cacheWrite: 8_800_000),
                "claude-haiku-4-5": tokens(802, input: 304_000, output: 131_000, cacheRead: 13_600_000, cacheWrite: 1_050_000)]),
        ]
        claude.estimatesUnavailableReason = nil
        claude.agentSessionIDs = agents.filter { $0.toolKey == "claude-code" }.map(\.id)
        claude.files = [home + "/.claude/projects"]
        claude.notes = []

        var codex = ToolUsage.notInstalled(.codex, looked: [], at: now)
        codex.installed = true
        codex.source = .toolCLI
        codex.plan = "plus"
        codex.limits = [limit("five-hour", "5-hour", length: 5 * 3_600, used: 0.12, resetsIn: 4 * 3_600 + 5 * 60, now: now, active: false),
                        limit("weekly", "Weekly", length: 7 * 86_400, used: 0.27, resetsIn: 4 * 86_400, now: now, active: false)]
        codex.limitsUnavailableReason = nil
        codex.estimates = [
            try estimate(.today, start: dayStart, end: now, byModel: [
                "gpt-5-codex": tokens(74, input: 1_820_000, output: 96_000, cacheRead: 1_310_000, cacheWrite: 0)]),
            try estimate(.last7Days, start: weekStart, end: now, byModel: [
                "gpt-5-codex": tokens(412, input: 9_400_000, output: 512_000, cacheRead: 7_020_000, cacheWrite: 0)]),
        ]
        codex.estimatesUnavailableReason = nil
        codex.agentSessionIDs = agents.filter { $0.toolKey == "codex" }.map(\.id)
        codex.files = [home + "/.codex/sessions"]
        codex.notes = []

        var cursor = ToolUsage.notInstalled(.cursor, looked: [], at: now)
        cursor.installed = true
        cursor.source = .usageLogs
        cursor.plan = "pro"
        cursor.limits = []
        cursor.limitsUnavailableReason = "Cursor keeps its limits on its servers and writes none on this Mac"
        cursor.estimates = [
            try estimate(.today, start: dayStart, end: now, byModel: [:], codeRequests: 46),
            try estimate(.last7Days, start: weekStart, end: now, byModel: [:], codeRequests: 288),
        ]
        cursor.estimatesUnavailableReason = nil
        cursor.files = [home + "/Library/Application Support/Cursor/User/globalStorage"]
        cursor.notes = []
        return [claude, codex, cursor]
    }

    static func models(now: Date) throws -> ModelServersReport {
        let endpoint = try ModelServerEndpoint(kind: .ollama, port: 11434)
        let coder: [String: Any] = [
            "name": "qwen2.5-coder:7b", "loaded": DemoJSON.measured(true), "sizeBytes": DemoJSON.measured(UInt64(4.68e9)),
            "memoryHeldBytes": DemoJSON.measured(UInt64(5.6 * gib)), "unloadsAt": DemoJSON.date(now.addingTimeInterval(220)),
            "untilUnloadSeconds": DemoJSON.measured(220.0), "keptLoaded": false, "contextLength": 32_768,
            "quantization": "Q4_K_M", "parameterSize": "7.6B", "gpuBytes": DemoJSON.measured(UInt64(5.6 * gib)),
        ]
        let llama: [String: Any] = [
            "name": "llama3.2:3b", "loaded": DemoJSON.measured(false), "sizeBytes": DemoJSON.measured(UInt64(2.02e9)),
            "memoryHeldBytes": DemoJSON.measured(UInt64(0)), "untilUnloadSeconds": DemoJSON.unavailable("Not loaded"),
            "keptLoaded": false, "contextLength": 131_072, "quantization": "Q4_K_M", "parameterSize": "3.2B",
            "gpuBytes": DemoJSON.measured(UInt64(0)),
        ]
        let process: [String: Any] = [
            "pids": [950, 962], "footprintBytes": DemoJSON.measured(UInt64(5.9 * gib)), "cpu": DemoJSON.measured(0.012),
            "energyWatts": DemoJSON.estimated(0.3), "basis": "ollama and its model runner",
        ]
        let server: [String: Any] = [
            "endpoint": try DemoJSON.object(endpoint), "name": "Ollama", "version": "0.12.10", "reachable": true,
            "models": [coder, llama], "process": process, "checkedAt": DemoJSON.date(now),
        ]
        return try DemoJSON.decode(ModelServersReport.self, [
            "servers": [server], "systemGPU": DemoJSON.measured(0.07),
            "systemGPUNote": "The whole GPU; macOS does not split GPU time by process", "takenAt": DemoJSON.date(now),
        ] as [String: Any])
    }

    static func providers(now: Date) throws -> [ProviderStatus] {
        try StatusProvider.known.map { provider in
            let indicator = Aged<StatusIndicator>.judge(.measured(StatusIndicator.none), asOf: now.addingTimeInterval(-95), now: now, maxAge: 900)
            return try DemoJSON.decode(ProviderStatus.self, [
                "provider": try DemoJSON.object(provider), "indicator": try DemoJSON.object(indicator),
                "description": "All Systems Operational", "incidents": [Any](), "degradedComponents": [String: String](),
                "checkedAt": DemoJSON.date(now.addingTimeInterval(-95)),
            ] as [String: Any])
        }
    }

    static func ai(now: Date, calendar: Calendar = .current) throws -> AISnapshot {
        let sessions = agents(now: now)
        return try DemoJSON.decode(AISnapshot.self, [
            "takenAt": DemoJSON.date(now), "models": try DemoJSON.object(models(now: now)),
            "usage": try DemoJSON.object(usage(now: now, agents: sessions, calendar: calendar)),
            "providers": try DemoJSON.object(providers(now: now)),
            "agents": try DemoJSON.object(sessions.map(AgentLink.init)),
        ] as [String: Any])
    }
}

// MARK: - Feeds

/// The network views' data in demo: Wi-Fi "Home", a quiet router, today's traffic to example hosts.
final class DemoNetworkSource: NetworkFeedSource {
    private struct State { var rounds = 0; var dnsHost: String? = "www.example.com" }
    private let state = Mutex(State())
    /// Built once at start; the per-call values fall back to these.
    private let first: (sample: NetworkSample, link: LinkDetails, tunnel: TunnelState)

    init(now: Date = Date()) {
        do {
            first = (try DemoFixtures.networkSample(now: now), try DemoFixtures.link(), try DemoFixtures.noTunnel())
        } catch {
            preconditionFailure("A demo network fixture does not decode: \(error)")
        }
    }

    func sample() async -> NetworkSample { (try? DemoFixtures.networkSample(now: Date())) ?? first.sample }
    func link() async -> LinkDetails { first.link }
    func tunnel() async -> Reading<TunnelState> { .estimated(first.tunnel) }

    func report(_ query: TrafficQuery) async -> TrafficReport {
        DemoFixtures.report(range: query.range, now: Date(), scope: query.scope, grouping: query.grouping)
    }

    func qualityRound() async -> QualityRound? {
        let (n, host) = state.withLock { s in s.rounds += 1; return (s.rounds, s.dnsHost) }
        return try? DemoFixtures.qualityRound(n, now: Date(), dnsHost: host)
    }

    func qualityReport() async -> QualityReport {
        let n = state.withLock { $0.rounds }
        if let report = try? DemoFixtures.qualityReport(rounds: n, now: Date()) { return report }
        preconditionFailure("The demo quality report does not decode")
    }

    func setDNSHost(_ host: String?) async { state.withLock { $0.dnsHost = host } }
    func setPublicTarget(_ target: String?) async {}
    func archive() async -> TrafficArchive { TrafficArchive(buckets: []) }
    func restore(_ archive: TrafficArchive) async {}

    func speedTest() async -> Reading<SightglassNetwork.SpeedTestResult> {
        try? await Task.sleep(for: .seconds(2))
        do { return .measured(try DemoFixtures.speedTest(now: Date())) } catch { return .unavailable("\(error)") }
    }

    func setPrivacy(_ settings: PrivacySettings) async {}
    func clearSites() async {}
}

/// The AI views' data in demo: three coding tools, Ollama with two models, every provider operational.
final class DemoAISource: AIFeedSource {
    private let first: AISnapshot

    init(now: Date = Date()) {
        do { first = try DemoFixtures.ai(now: now) } catch { preconditionFailure("The demo AI fixture does not decode: \(error)") }
    }

    func poll() async -> AISnapshot { (try? DemoFixtures.ai(now: Date())) ?? first }
    func setProviders(_ providers: [StatusProvider]) async {}
    func providerStatuses() async -> [ProviderStatus] { (try? DemoFixtures.providers(now: Date())) ?? first.providers }

    func speedTest(_ endpoint: ModelServerEndpoint, model: String) async -> Result<SightglassAI.SpeedTestResult, SourceError> {
        try? await Task.sleep(for: .seconds(2))
        let now = Date()
        let object: [String: Any] = [
            "endpoint": (try? DemoJSON.object(endpoint)) ?? [:], "model": model, "generatedTokens": DemoJSON.measured(128),
            "tokensPerSecond": DemoJSON.measured(38.4), "timeToFirstTokenSeconds": DemoJSON.measured(0.31), "wallSeconds": 3.64,
            "meanSystemWatts": DemoJSON.measured(24.8), "idleSystemWatts": DemoJSON.measured(6.2),
            "tokensPerWattHour": DemoJSON.estimated(5_104.0), "tokensPerWattHourAboveIdle": DemoJSON.estimated(6_806.0),
            "ranAt": DemoJSON.date(now),
        ]
        do { return .success(try DemoJSON.decode(SightglassAI.SpeedTestResult.self, object)) } catch { return .failure(SourceError("\(error)")) }
    }

    func unload(_ endpoint: ModelServerEndpoint, model: String) async -> String? { nil }

    func models(_ endpoints: [ModelServerEndpoint]) async -> ModelServersReport {
        guard var report = first.models else { preconditionFailure("The demo AI fixture has no model report") }
        report.servers = []
        report.noneFoundReason = endpoints.isEmpty ? nil : "Nothing answered on the added ports"
        return report
    }
}

/// Listening ports for the developer views and the search palette in demo.
struct DemoPortSource: PortSource {
    func listeningPorts(includeUDP: Bool) -> [ListeningPort] { DemoFixtures.ports }
}

/// The developer store's feed in demo: actions are recorded, never carried out (a demo pid or
/// container id must never reach this Mac), logs and disk use are fixtures.
final class DemoDeveloperFeed: DeveloperFeed {
    let base: any DeveloperFeed
    init(_ base: any DeveloperFeed) { self.base = base }

    func snapshots() -> AsyncStream<DeveloperEvent> { base.snapshots() }
    func perform(_ action: DeveloperAction) async throws {}

    func logTail(containerID: String, runtime: ContainerRuntimeEndpoint) async throws -> [String] {
        let day = ISO8601DateFormatter().string(from: Date()).prefix(10)
        return ["\(day)T09:12:01Z listening on 0.0.0.0:8080", "\(day)T09:12:02Z connected to postgres-1:5432",
                "\(day)T09:40:17Z GET /search?q=harbor 200 41ms", "\(day)T09:40:19Z GET /health 200 2ms"]
    }

    func runtimeDisk(_ runtimes: [ContainerRuntimeEndpoint]) async -> [RuntimeDiskRow] {
        runtimes.map { RuntimeDiskRow(runtime: $0, disk: .measured(DemoFixtures.runtimeDisk)) }
    }

    func containerProcesses(containerID: String, runtime: ContainerRuntimeEndpoint) async throws -> [ContainerProcess] {
        PreviewDeveloperFeed.sampleProcesses
    }

    func kubernetes() async -> KubernetesState? { DemoFixtures.kubernetes }

    /// Demo never runs a command: fixed output only.
    func prune(_ command: PruneCommand, line: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        ["Total reclaimed space: 0B (demo: nothing was run)"].forEach(line)
        return 0
    }
}

// MARK: - History

/// Recorded history ending when it was built (a week, or up to 90 days for the long timeline
/// ranges), in an in-memory store written through the same write path the recorder uses.
/// Every query waits for the fill.
struct DemoHistory: HistoryQuerying {
    let ready: Task<InMemoryHistory, Never>
    /// The newest recorded moment; nothing is recorded after it.
    let end: Date

    static func week(ending end: Date, calendar: Calendar = .current) -> DemoHistory { days(7, ending: end, calendar: calendar) }

    static func days(_ days: Int, ending end: Date, calendar: Calendar = .current) -> DemoHistory {
        // Detached and at utility priority: the fill takes a few seconds and must never hold the main actor.
        DemoHistory(ready: Task.detached(priority: .utility) { await fill(end: end, days: days, calendar: calendar) }, end: end)
    }

    /// A deterministic value in 0..<1 for `x`.
    static func noise(_ x: Double) -> Double {
        let s = sin(x * 12.9898 + 78.233) * 43_758.5453
        return s - floor(s)
    }

    /// Last night's sleep: 01:30 to 07:00 local, ending at least three hours before `end`.
    static func sleep(before end: Date, calendar: Calendar) -> DateInterval {
        var day = calendar.startOfDay(for: end)
        while day.addingTimeInterval(7 * 3_600) > end.addingTimeInterval(-3 * 3_600) { day = day.addingTimeInterval(-86_400) }
        return DateInterval(start: day.addingTimeInterval(1.5 * 3_600), end: day.addingTimeInterval(7 * 3_600))
    }

    /// What the Mac is doing at one moment, in cores, bytes and watts.
    struct Moment {
        var owners: [(owner: Owner, cores: Double, memory: Double, netIn: Double, netOut: Double, read: Double, write: Double)]
        var cores: Double
        var memoryUsed: Double
        var swap: Double
        var netIn: Double
        var netOut: Double
        var read: Double
        var write: Double
        var gpu: Double
        var gpuMemory: Double
        var watts: Double
        var charge: Double
        var onBattery: Bool
        var diskAvailable: Double
        var building: Bool
        var inferring: Bool
    }

    static func moment(at t: Date, end: Date, calendar: Calendar) -> Moment {
        let gib = DemoFixtures.gib, mib = DemoFixtures.mib
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: t)
        let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
        let minuteOfDay = Int(hour * 60)
        let weekend = parts.weekday == 1 || parts.weekday == 7
        let age = end.timeIntervalSince(t)
        let n = noise(floor(t.timeIntervalSince1970 / 60))

        var activity: Double
        switch hour {
        case ..<7: activity = 0.04
        case ..<9: activity = 0.04 + (hour - 7) * 0.4
        case ..<12.5: activity = 0.85
        case ..<13.5: activity = 0.45
        case ..<18.5: activity = 0.9
        case ..<23: activity = 0.5
        default: activity = 0.15
        }
        if weekend { activity *= 0.45 }
        if age < 3 * 3_600 { activity = max(activity, 0.82) }   // the screenshots show a working afternoon
        activity = min(1, activity * (0.85 + 0.3 * n))

        let working = activity > 0.6
        let building = (working && minuteOfDay % 53 < 5) || (age > 115 * 60 && age < 121 * 60)
        let inferring = working && minuteOfDay % 97 < 3
        let agentBusy = working && minuteOfDay % 41 > 8

        // Safari's memory climbs steadily over the last two and a half hours (the leak finding).
        let climb = 150.0 * 60
        let safariMemory = age < climb ? (1.32 + 0.95 * (1 - age / climb)) * gib : (1.05 + 0.35 * activity + 0.1 * n) * gib
        // The same apps, at the same sizes, as the live demo engine shows in the panels: a working
        // afternoon here reads like the panels' "now".
        let owners: [(owner: Owner, cores: Double, memory: Double, netIn: Double, netOut: Double, read: Double, write: Double)] = [
            (DemoFixtures.safari, 0.18 + 0.55 * activity * (0.7 + 0.6 * n), safariMemory, 110_000 * activity * (0.5 + n), 8_000 * activity,
             400_000 * activity, 250_000 * activity),
            (DemoFixtures.xcode, building ? 4.4 + 0.8 * n : 0.05 + 0.75 * activity, (building ? 3.9 : 2.7) * gib, 2_000 * activity, 400,
             building ? 30_000_000 : 3_000_000 * activity, building ? 42_000_000 : 1_500_000 * activity),
            (DemoFixtures.claude, agentBusy ? 0.36 + 0.18 * n : 0.01, (agentBusy ? 1.1 : 0.9) * gib, agentBusy ? 3_000 : 50,
             agentBusy ? 1_800 : 20, 120_000, agentBusy ? 2_400_000 : 0),
            (DemoFixtures.codex, working ? 0.28 + 0.12 * n : 0.005, 0.32 * gib, working ? 2_000 : 20, working ? 1_200 : 10,
             60_000, working ? 480_000 : 0),
            (DemoFixtures.ollama, inferring ? 2.6 : (working ? 0.26 + 0.1 * n : 0.004), (hour > 9 ? 2.0 * gib : 140 * mib), 0, 0,
             inferring ? 1_000_000 : 0, 0),
            (DemoFixtures.docker, 0.08 + 0.28 * activity, 1.6 * gib, 12_000 * activity, 3_000 * activity, 900_000 * activity, 560_000 * activity),
            (DemoFixtures.music, working ? 0.05 + 0.02 * n : 0.002, 268 * mib, working ? 46_000 : 0, working ? 900 : 0, 30_000, 4_000),
            (DemoFixtures.photos, 0.02 + 0.06 * activity, 0.26 * gib, 1_000 * activity, 200, 620_000 * activity, 40_000 * activity),
        ]
        let system = 0.28 + 0.2 * activity
        let cores = owners.reduce(system) { $0 + $1.cores }
        let ownerMemory = owners.reduce(0) { $0 + $1.memory }
        let gpu = min(0.95, 0.04 + 0.1 * activity + (inferring ? 0.68 : 0) + (building ? 0.05 : 0))
        var onBattery = !weekend && hour >= 13.5 && hour < 16.5
        var charge: Double
        switch hour {
        case ..<13.5: charge = 1
        case ..<16.5: charge = weekend ? 1 : 1 - 0.095 * (hour - 13.5)
        default: charge = weekend ? 1 : min(1, 0.715 + 0.4 * (hour - 16.5))
        }
        // The last three hours: unplugged and draining to the 78% the live demo battery shows.
        if age < 3 * 3_600 {
            onBattery = true
            charge = 0.78 + 0.21 * age / (3 * 3_600)
        }
        let days = (end.timeIntervalSince(t)) / 86_400
        return Moment(
            owners: owners, cores: cores, memoryUsed: 5.8 * gib + ownerMemory * 0.82, swap: (0.6 + (age < climb ? 0.5 * (1 - age / climb) : 0)) * gib,
            netIn: owners.reduce(18_000) { $0 + $1.netIn }, netOut: owners.reduce(4_000) { $0 + $1.netOut },
            read: owners.reduce(150_000) { $0 + $1.read }, write: owners.reduce(220_000) { $0 + $1.write },
            gpu: gpu, gpuMemory: (0.9 + (inferring ? 4.6 : 0) + activity * 0.4) * gib,
            watts: 3.2 + 2.1 * cores + 14 * gpu, charge: charge, onBattery: onBattery,
            diskAvailable: 182e9 + days * 0.85e9 + 0.2e9 * n, building: building, inferring: inferring)
    }

    static func vitals(_ m: Moment, time: Date, duration d: Double) -> VitalsSample {
        let ns = d * 1e9
        func c(_ x: Double) -> Int64 { Int64((x).rounded()) }
        let values: [SeriesValue] = [
            SeriesValue(.cpuTotal, c(m.cores * ns)),
            SeriesValue(.cpuUser, c(m.cores * 0.72 * ns)),
            SeriesValue(.cpuSystem, c(m.cores * 0.28 * ns)),
            SeriesValue(.memoryUsed, c(m.memoryUsed)),
            SeriesValue(.memoryApp, c(m.memoryUsed * 0.64)),
            SeriesValue(.memoryWired, c(3.1 * DemoFixtures.gib)),
            SeriesValue(.memoryCompressed, c(m.memoryUsed * 0.09)),
            SeriesValue(.memoryCached, c(7.4 * DemoFixtures.gib)),
            SeriesValue(.swapUsed, c(m.swap)),
            SeriesValue(.memoryPressure, 0),
            SeriesValue(.networkIn, c(m.netIn * d)),
            SeriesValue(.networkOut, c(m.netOut * d)),
            SeriesValue(.diskRead, c(m.read * d)),
            SeriesValue(.diskWrite, c(m.write * d)),
            SeriesValue(.gpuUtilization, c(m.gpu * 1e6)),
            SeriesValue(.gpuMemory, c(m.gpuMemory)),
            SeriesValue(.systemEnergy, c(m.watts * ns)),
            // The panels' range: about 56 °C on a working afternoon, low 70s during a build.
            SeriesValue(.cpuTemperature, c(min(42 + 4 * m.cores, 79) * 1_000)),
            SeriesValue(.gpuTemperature, c((36 + 30 * m.gpu) * 1_000)),
            SeriesValue(.thermalPressure, m.building ? 1 : 0),
            SeriesValue(.batteryCharge, c(m.charge * 1e6)),
            SeriesValue(InsightSeries.diskAvailable, c(m.diskAvailable)),
            SeriesValue(InsightSeries.diskCapacity, 494_384_795_648),
            SeriesValue(InsightSeries.fanSpeed, m.cores > 3 ? c(1_800 + 260 * m.cores) : 0),
            SeriesValue(InsightSeries.networkConnected, 1),
            SeriesValue(InsightSeries.onBattery, m.onBattery ? 1 : 0),
            SeriesValue(.selfCPU, c(0.004 * ns)),
            SeriesValue(.selfMemory, c(61 * DemoFixtures.mib)),
            SeriesValue(.selfEnergy, c(0.03 * ns)),
        ]
        return VitalsSample(time: time, durationNanoseconds: Int64(ns), values: values)
    }

    static func usage(_ m: Moment, time: Date, duration d: Double) -> UsageSample {
        let ns = d * 1e9
        func v(_ x: Double) -> OwnerValue { OwnerValue(Int64(x.rounded())) }
        let owners = m.owners.map { o in
            OwnerReading(owner: o.owner, values: [
                .cpuTime: v(o.cores * ns), .energy: v(o.cores * 2.1 * ns), .memory: v(o.memory),
                .networkIn: v(o.netIn * d), .networkOut: v(o.netOut * d), .diskRead: v(o.read * d), .diskWrite: v(o.write * d),
            ])
        }
        func cores(_ owner: Owner) -> (cores: Double, memory: Double) {
            m.owners.first { $0.owner == owner }.map { ($0.cores, $0.memory) } ?? (0, 0)
        }
        let (claude, xcode, safari, docker) = (cores(DemoFixtures.claude), cores(DemoFixtures.xcode), cores(DemoFixtures.safari),
                                               cores(DemoFixtures.docker))
        let p = DemoFixtures.projects
        let worktrees = [
            WorktreeReading(path: p + "/atlas-worktrees/search", repository: "atlas", branch: "feature/search",
                            values: [.cpuTime: v((claude.cores + 0.05) * ns), .energy: v((claude.cores + 0.05) * 2.1 * ns),
                                     .memory: v(claude.memory + 180 * DemoFixtures.mib)]),
            WorktreeReading(path: p + "/harbor", repository: "harbor", branch: "main",
                            values: [.cpuTime: v(xcode.cores * ns), .energy: v(xcode.cores * 2.1 * ns), .memory: v(xcode.memory)]),
            WorktreeReading(path: p + "/atlas", repository: "atlas", branch: "main",
                            values: [.cpuTime: v(docker.cores * 0.8 * ns), .energy: v(docker.cores * 1.7 * ns), .memory: v(docker.memory * 0.3)]),
        ]
        func process(_ pid: Int32, _ name: String, _ owner: Owner, cores: Double, memory: Double) -> ProcessReading {
            ProcessReading(pid: pid, name: name, owner: owner.id, values: [.cpuTime: v(cores * ns), .memory: v(memory)])
        }
        let processes = [
            process(1204, "com.apple.WebKit.WebContent", DemoFixtures.safari, cores: safari.cores * 0.7, memory: safari.memory * 0.62),
            process(812, "Safari", DemoFixtures.safari, cores: safari.cores * 0.3, memory: safari.memory * 0.3),
            process(22114, "swift-frontend", DemoFixtures.xcode, cores: m.building ? xcode.cores * 0.85 : 0, memory: m.building ? 1.2 * DemoFixtures.gib : 0),
            process(1510, "Xcode", DemoFixtures.xcode, cores: xcode.cores * (m.building ? 0.15 : 1), memory: 2.3 * DemoFixtures.gib),
            process(3001, "claude", DemoFixtures.claude, cores: claude.cores * 0.8, memory: claude.memory * 0.75),
            process(3010, "node", DemoFixtures.claude, cores: claude.cores * 0.2 + 0.05, memory: 180 * DemoFixtures.mib),
            process(901, "com.docker.virtualization", DemoFixtures.docker, cores: docker.cores, memory: docker.memory),
            process(950, "ollama", DemoFixtures.ollama, cores: cores(DemoFixtures.ollama).cores, memory: cores(DemoFixtures.ollama).memory),
        ]
        return UsageSample(time: time, durationNanoseconds: Int64(ns), owners: owners, worktrees: worktrees, processes: processes)
    }

    static func fill(end: Date, days: Int = 7, calendar: Calendar) async -> InMemoryHistory {
        let history = InMemoryHistory()
        let start = end.addingTimeInterval(-Double(max(1, days)) * 86_400)
        let sleep = sleep(before: end, calendar: calendar)
        var t = start
        while t < end {
            let age = end.timeIntervalSince(t)
            // Coarser steps for older data: 30 min beyond a week, 5 min beyond a day, 1 min within
            // it, 10 s in the last hour.
            let step: TimeInterval = age > 7 * 86_400 ? 1_800 : age > 86_400 ? 300 : age > 3_600 ? 60 : 10
            let next = min(t.addingTimeInterval(step), end)
            defer { t = next }
            if t >= sleep.start && t < sleep.end { continue }
            let duration = next.timeIntervalSince(t)
            let m = moment(at: next, end: end, calendar: calendar)
            let time = next.addingTimeInterval(-0.25)
            await history.record(vitals(m, time: time, duration: duration))
            await history.record(usage(m, time: time, duration: duration))
        }
        await history.recordGap(Gap(start: sleep.start, end: sleep.end, reason: .sleep))
        await history.addMarker(Marker(time: end.addingTimeInterval(-5 * 3_600 - 20 * 60), kind: .launch, owner: DemoFixtures.xcode))
        await history.addMarker(Marker(time: end.addingTimeInterval(-118 * 60), kind: .spike, series: SeriesDescriptor.cpuTotal.key,
                                       owner: DemoFixtures.xcode, value: 5.6))
        await history.addMarker(Marker(time: end.addingTimeInterval(-12 * 60), kind: .finding, owner: DemoFixtures.safari,
                                       detail: "Safari's memory grew steadily for two hours"))
        await history.flush()
        await history.maintain()
        return history
    }

    // Every query waits for the fill.
    func series(_ d: SeriesDescriptor, in r: DateInterval, step: TimeInterval) async throws -> SeriesResult {
        try await ready.value.series(d, in: r, step: step)
    }
    func stackedOwners(_ m: OwnerMeasure, in r: DateInterval, step: TimeInterval, top: Int) async throws -> StackedOwners {
        try await ready.value.stackedOwners(m, in: r, step: step, top: top)
    }
    func ranking(_ m: OwnerMeasure, at t: Date, limit: Int) async throws -> OwnerRanking? {
        try await ready.value.ranking(m, at: t, limit: limit)
    }
    func totals(_ d: SeriesDescriptor, in r: DateInterval) async throws -> SeriesTotals { try await ready.value.totals(d, in: r) }
    func ownerTotals(_ m: OwnerMeasure, in r: DateInterval, limit: Int) async throws -> OwnerTotals {
        try await ready.value.ownerTotals(m, in: r, limit: limit)
    }
    func markers(in r: DateInterval, kinds: Set<MarkerKind>) async throws -> [Marker] { await ready.value.markers(in: r, kinds: kinds) }
    func gaps(in r: DateInterval) async throws -> [Gap] { await ready.value.gaps(in: r) }
    func baseline(_ s: BaselineSubject, window: BaselineWindow, asOf: Date, timeZone: TimeZone) async throws -> Baseline {
        try await ready.value.baseline(s, window: window, asOf: asOf, timeZone: timeZone)
    }
    func sustained(_ s: BaselineSubject, above threshold: Double, minutes: Double, in r: DateInterval) async throws -> SustainedRun? {
        try await ready.value.sustained(s, above: threshold, minutes: minutes, in: r)
    }
    func receipt(_ s: ReceiptSubject, in r: DateInterval) async throws -> SightglassHistory.Receipt { try await ready.value.receipt(s, in: r) }
    func replayFrames(series: [SeriesDescriptor], measures: [OwnerMeasure], in r: DateInterval, step: TimeInterval,
                      top: Int) async throws -> [ReplayFrame] {
        try await ready.value.replayFrames(series: series, measures: measures, in: r, step: step, top: top)
    }
    func hasHistory(in r: DateInterval) async throws -> Bool { try await ready.value.hasHistory(in: r) }
    func stackedWorktrees(_ m: OwnerMeasure, in r: DateInterval, step: TimeInterval, top: Int) async throws -> StackedWorktrees {
        try await ready.value.stackedWorktrees(m, in: r, step: step, top: top)
    }
    func findOwners(matching text: String) async throws -> [Owner] { try await ready.value.findOwners(matching: text) }
    func processTotals(_ m: OwnerMeasure, in r: DateInterval, limit: Int) async throws -> ProcessTotals {
        try await ready.value.processTotals(m, in: r, limit: limit)
    }
    func stackedProcesses(_ m: OwnerMeasure, in r: DateInterval, step: TimeInterval, top: Int) async throws -> StackedProcesses {
        try await ready.value.stackedProcesses(m, in: r, step: step, top: top)
    }
}
