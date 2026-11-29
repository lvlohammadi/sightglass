import Foundation
import SightglassDeveloper
import SightglassEngine

/// Made-up data for previews, renders and tests. Names and paths are invented.
enum DeveloperPreviewData {
    static let now = Date(timeIntervalSince1970: 1_795_900_000)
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

    static func agent(_ id: String, tool: String, worktree: String, waiting: Bool, cpu: Double, memory: UInt64) -> AgentSession {
        AgentSession(id: id, tool: tool, toolKey: tool.lowercased(), pid: 1000, startedAt: now.addingTimeInterval(-2_400),
                     elapsedSeconds: 2_400, workingDirectory: worktree, worktree: worktree, pids: [1000, 1001], cpu: .measured(cpu),
                     memoryBytes: memory, energyWatts: .measured(0.4), cpuTimeSeconds: 120,
                     activity: .estimated(waiting ? .waiting : .working), activityBasis: "preview")
    }

    static func container(_ name: String, running: Bool, memory: UInt64, limit: UInt64, cpu: Double, project: String) -> ContainerInfo {
        ContainerInfo(id: name + String(repeating: "0", count: 52), name: name, image: "\(name):latest", state: running ? "running" : "exited",
                      statusText: running ? "Up 2 hours" : "Exited (0)", createdAt: now,
                      compose: ComposeInfo(project: project, service: name, workingDirectory: "/Users/dev/shop", configFiles: []),
                      ports: [], bindSources: [], health: running ? "healthy" : nil, restartCount: .measured(0), oomKilled: false,
                      exitCode: 0, limits: ContainerLimits(memoryBytes: nil, cpus: nil, cpuset: nil, pids: nil, restartPolicy: nil),
                      figures: running ? ContainerFigures(cpuPercent: .measured(cpu), memoryUsedBytes: .measured(memory),
                                                          memoryLimitBytes: .measured(limit), memoryPercent: .measured(Double(memory) / Double(limit) * 100),
                                                          networkReceivedBytes: .measured(12_000_000), networkSentBytes: .measured(3_900_000),
                                                          blockReadBytes: .measured(60_000_000), blockWrittenBytes: .measured(2_100_000),
                                                          pids: .measured(6), readAt: nil, windowSeconds: 2) : nil,
                      figuresUnavailableReason: running ? nil : "Not running", worktree: "/Users/dev/shop")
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
                agent("a", tool: "Claude Code", worktree: "/Users/dev/shop-wt/search", waiting: false, cpu: 0.18, memory: 410 << 20),
                agent("b", tool: "Codex", worktree: "/Users/dev/shop", waiting: true, cpu: 0.004, memory: 180 << 20),
            ],
            runtimes: [RuntimeState(endpoint: runtime, name: "Docker Desktop", version: "29.7.2", apiVersion: "1.55", machineCPUs: 4,
                                    machineMemoryBytes: 4_107_407_360, error: nil,
                                    containers: [container("shop-db", running: true, memory: 420 << 20, limit: 4_107_407_360, cpu: 2.4, project: "shop"),
                                                 container("shop-cache", running: true, memory: 14 << 20, limit: 4_107_407_360, cpu: 0.4, project: "shop"),
                                                 container("shop-worker", running: false, memory: 0, limit: 1, cpu: 0, project: "shop")],
                                    hostCost: RuntimeHostCost(cpu: .measured(0.12), memoryBytes: 4_500 << 20, energyWatts: .measured(0.3),
                                                              processCount: 11, owner: "Docker"))],
            gitUnavailableReason: nil)
        let ports = [
            ListeningPort(port: 3000, proto: "tcp", addresses: ["127.0.0.1"], pid: 1001, processName: "node"),
            ListeningPort(port: 5432, proto: "tcp", addresses: ["*"], pid: 900, processName: "com.docker.backend"),
            ListeningPort(port: 6379, proto: "tcp", addresses: ["127.0.0.1"], pid: 900, processName: "com.docker.backend"),
        ]
        return DeveloperUpdate(snapshot: snapshot, ports: ports)
    }
}
