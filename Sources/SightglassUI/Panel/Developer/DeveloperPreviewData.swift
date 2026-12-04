import Foundation
import SightglassDeveloper
import SightglassEngine

/// Made-up data for previews, renders and tests. Names and paths are invented.
enum DeveloperPreviewData {
    static let now = Date(timeIntervalSince1970: 1_795_900_000)
    /// The home folder every fixture path sits in.
    static let home = "/Users/dev"
    static let runtime = ContainerRuntimeEndpoint(kind: .dockerDesktop, socketPath: "/Users/dev/.docker/run/docker.sock",
                                                  resolvedPath: "/Users/dev/.docker/run/docker.sock")

    static func worktree(_ path: String, branch: String, main: Bool = false, changed: Int = 0, ahead: Int = 0, behind: Int = 0,
                         merged: Bool? = false, size: UInt64 = 300 << 20, processes: [WorktreeActivity.Process] = []) -> Worktree {
        var w = Worktree(path: path, repository: "shop", repositoryRoot: "/Users/dev/shop", isMain: main, branch: branch, head: "a1b2c3d",
                         isDetached: false, isLocked: false, isPrunable: false, changedFiles: .measured(changed), changes: nil,
                         upstream: "origin/\(branch)", ahead: .measured(ahead), behind: .measured(behind),
                         lastCommit: .measured(now.addingTimeInterval(-3_600)), defaultBranch: "main", isDefaultBranch: main,
                         merged: main ? .unavailable("This is the default branch") : merged.map { .measured($0) } ?? .unavailable("No default branch"),
                         mergedInto: merged == true ? ["main"] : [], size: .measured(size), sizeMeasuredAt: now,
                         activity: WorktreeActivity(processes: processes, ports: [], containers: []))
        w.derivedDataSize = .measured(0)
        return w
    }

    /// `since`: seconds ago the tool recorded that the state began; nil for a state inferred from CPU.
    static func agent(_ id: String, tool: String, worktree: String, waiting: Bool, cpu: Double, memory: UInt64,
                      since: TimeInterval? = nil) -> AgentSession {
        AgentSession(id: id, tool: tool, toolKey: tool.lowercased(), pid: 1000, startedAt: now.addingTimeInterval(-2_400),
                     elapsedSeconds: 2_400, workingDirectory: worktree, worktree: worktree, pids: [1000, 1001], cpu: .measured(cpu),
                     memoryBytes: memory, energyWatts: .measured(0.4), cpuTimeSeconds: 120,
                     activity: .estimated(waiting ? .waiting : .working), activityBasis: "preview",
                     activitySince: since.map { now.addingTimeInterval(-$0) })
    }

    static func container(_ name: String, running: Bool, memory: UInt64, limit: UInt64, cpu: Double, project: String,
                          ports: [UInt16] = [], health: String? = nil) -> ContainerInfo {
        ContainerInfo(id: name + String(repeating: "0", count: 52), name: name, image: "\(name):latest", state: running ? "running" : "exited",
                      statusText: running ? "Up 2 hours" : "Exited (0)", createdAt: now,
                      compose: ComposeInfo(project: project, service: name, workingDirectory: "/Users/dev/shop", configFiles: []),
                      ports: ports.map { PublishedPort(hostIP: "127.0.0.1", hostPort: $0, containerPort: $0, proto: "tcp") },
                      bindSources: [], health: health ?? (running ? "healthy" : nil), restartCount: .measured(0), oomKilled: false,
                      exitCode: 0, limits: ContainerLimits(memoryBytes: nil, cpus: nil, cpuset: nil, pids: nil, restartPolicy: nil),
                      figures: running ? ContainerFigures(cpuPercent: .measured(cpu), memoryUsedBytes: .measured(memory),
                                                          memoryLimitBytes: .measured(limit), memoryPercent: .measured(Double(memory) / Double(limit) * 100),
                                                          networkReceivedBytes: .measured(12_000_000), networkSentBytes: .measured(3_900_000),
                                                          blockReadBytes: .measured(60_000_000), blockWrittenBytes: .measured(2_100_000),
                                                          pids: .measured(6), readAt: nil, windowSeconds: 2) : nil,
                      figuresUnavailableReason: running ? nil : "Not running", worktree: "/Users/dev/shop")
    }

    static func unit(_ id: String, _ kind: WorkUnitKind, _ args: [String], worktree: String, start: Double, seconds: Double,
                     processes: Int, status: Int32 = 0) -> WorkUnit {
        let c = ParsedCommand(arguments: args, executablePath: nil, name: args.first ?? "")
        let root = ProcessIdentity(pid: 4000, startTimeMicroseconds: UInt64((now.timeIntervalSince1970 + start) * 1e6), parentPid: 1,
                                   name: c.tool, arguments: args, workingDirectory: worktree, seenAt: now)
        return WorkUnit(id: id, kind: kind, label: args.prefix(2).joined(separator: " "), command: args, commandShape: c.shape,
                        worktree: worktree, workingDirectory: worktree, root: root,
                        processes: Array(repeating: root, count: processes), startedAt: now.addingTimeInterval(start),
                        endedAt: now.addingTimeInterval(start + seconds), endExact: true, exitStatus: status, certain: true,
                        detection: .processEvent, parentUnitID: nil)
    }

    /// Finished units, oldest first: two swift builds (so the newer has a previous run), a failed test, an install.
    static var finished: [WorkUnit] {
        [unit("u1", .build, ["swift", "build"], worktree: "/Users/dev/shop-wt/search", start: -900, seconds: 74, processes: 61),
         unit("u2", .install, ["npm", "install"], worktree: "/Users/dev/shop", start: -600, seconds: 22, processes: 140),
         unit("u3", .test, ["swift", "test"], worktree: "/Users/dev/shop-wt/search", start: -300, seconds: 41, processes: 35, status: 1),
         unit("u4", .build, ["swift", "build"], worktree: "/Users/dev/shop-wt/search", start: -120, seconds: 58, processes: 59)]
    }

    /// Disk use as the runtime reports it, decoded the way a real response is.
    static var disk: RuntimeDisk {
        let json = #"{"ImageUsage":{"ActiveCount":11,"TotalCount":16,"TotalSize":13724272212,"Reclaimable":904707212},"#
            + #""ContainerUsage":{"ActiveCount":6,"TotalCount":13,"TotalSize":13066240,"Reclaimable":13017088},"#
            + #""VolumeUsage":{"ActiveCount":15,"TotalCount":20,"TotalSize":12337157594,"Reclaimable":363021534},"#
            + #""BuildCacheUsage":{"TotalCount":45,"TotalSize":298435443,"Reclaimable":222420158}}"#
        return (try? DockerClient.decodeDiskUsage(Data(json.utf8))) ?? DockerClient.emptyDisk
    }

    /// A local cluster with two namespaces; the metrics API answers for one pod only.
    static var kubernetes: KubernetesState {
        KubernetesState(context: "kind-shop", server: "https://127.0.0.1:6443", namespaces: ["default", "shop"], pods: [
            KubernetesPod(namespace: "shop", name: "api-7d9f8b6c5d-x2k4p", state: "Running", ready: "1/1", restarts: 0,
                          cpu: .measured(0.012), memoryBytes: .measured(96 << 20)),
            KubernetesPod(namespace: "shop", name: "worker-5c6b7d8e9f-q8r7s", state: "CrashLoopBackOff", ready: "0/1", restarts: 7,
                          cpu: .unavailable("The metrics API did not answer"), memoryBytes: .unavailable("The metrics API did not answer")),
        ])
    }

    static var update: DeveloperUpdate {
        let snapshot = DeveloperSnapshot(
            takenAt: now, windowSeconds: 2,
            worktrees: [
                worktree("/Users/dev/shop", branch: "main", main: true, size: 1_200 << 20),
                worktree("/Users/dev/shop-wt/search", branch: "feat/search", changed: 3, ahead: 2, size: 420 << 20,
                         processes: [.init(pid: 1001, name: "node", owner: "Claude Code")]),
                worktree("/Users/dev/shop-wt/checkout", branch: "fix/checkout", merged: true, size: 380 << 20),
                worktree("/Users/dev/shop-wt/infra", branch: "chore/infra", ahead: 1, behind: 4, size: 290 << 20),
            ],
            agents: [
                agent("a", tool: "Claude Code", worktree: "/Users/dev/shop-wt/search", waiting: false, cpu: 0.18, memory: 410 << 20, since: 240),
                agent("b", tool: "Codex", worktree: "/Users/dev/shop", waiting: true, cpu: 0.004, memory: 180 << 20, since: 720),
            ],
            runtimes: [RuntimeState(endpoint: runtime, name: "Docker Desktop", version: "29.7.2", apiVersion: "1.55", machineCPUs: 4,
                                    machineMemoryBytes: 4_107_407_360, error: nil,
                                    containers: [container("shop-db", running: true, memory: 420 << 20, limit: 4_107_407_360, cpu: 2.4, project: "shop", ports: [5432]),
                                                 container("shop-cache", running: true, memory: 14 << 20, limit: 4_107_407_360, cpu: 0.4, project: "shop",
                                                           ports: [6379, 6380, 6381, 16379]),
                                                 // Stopped, with its last health check still on record: it must not read as unhealthy.
                                                 container("shop-worker", running: false, memory: 0, limit: 1, cpu: 0, project: "shop", health: "unhealthy")],
                                    hostCost: RuntimeHostCost(cpu: .measured(0.12), memoryBytes: 4_500 << 20, energyWatts: .measured(0.3),
                                                              processCount: 11, owner: "Docker"))],
            gitUnavailableReason: nil, finishedWorkUnits: finished)
        let ports = [
            ListeningPort(port: 3000, proto: "tcp", addresses: ["127.0.0.1"], pid: 1001, processName: "node"),
            ListeningPort(port: 5432, proto: "tcp", addresses: ["*"], pid: 900, processName: "com.docker.backend"),
            ListeningPort(port: 6379, proto: "tcp", addresses: ["127.0.0.1"], pid: 900, processName: "com.docker.backend"),
        ]
        return DeveloperUpdate(snapshot: snapshot, ports: ports)
    }
}
