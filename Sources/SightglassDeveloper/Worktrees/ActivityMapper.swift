import Foundation
import SightglassEngine

/// Ties processes, listening ports and containers to the worktree they were started from.
///
/// - A process belongs to the deepest worktree that contains its working directory
///   (so `.worktrees/x` inside a repository goes to `x`, not to the repository).
/// - A port belongs to the worktree of the process that listens on it.
/// - A container belongs to the worktree that contains its Compose working directory
///   (`compose-working-dir`); failing that, to the worktree its bind mounts come from,
///   when they all come from one (`bind-mount`, an estimate).
public enum ActivityMapper {
    /// Fills in `activity` on each worktree and `worktree` on each container.
    public static func apply(processes: [ProcessCounters], owners: [Int32: Owner], ports: [ListeningPort],
                             worktrees: inout [Worktree], containers: inout [ContainerInfo]) {
        let roots = worktrees.map(\.path)
        var activity: [String: WorktreeActivity] = [:]
        var processWorktree: [Int32: String] = [:]

        for p in processes {
            guard let cwd = p.workingDirectory, let root = Paths.deepest(containing: cwd, in: roots) else { continue }
            processWorktree[p.pid] = root
            activity[root, default: .none].processes.append(
                .init(pid: p.pid, name: p.executableName, owner: owners[p.pid]?.name, parentPid: p.parentPid))
        }
        for port in ports {
            guard let root = processWorktree[port.pid] else { continue }
            var row = port
            if row.owner == nil { row.owner = owners[port.pid] }
            activity[root, default: .none].ports.append(row)
        }
        for i in containers.indices {
            guard let (root, basis) = worktree(for: containers[i], roots: roots) else { continue }
            containers[i].worktree = root
            activity[root, default: .none].containers.append(
                .init(id: containers[i].id, name: containers[i].name, basis: basis))
        }
        for i in worktrees.indices {
            var a = activity[worktrees[i].path] ?? .none
            a.processes.sort { $0.pid < $1.pid }
            a.ports.sort { ($0.port, $0.pid) < ($1.port, $1.pid) }
            a.containers.sort { $0.name < $1.name }
            worktrees[i].activity = a
        }
    }

    static func worktree(for container: ContainerInfo, roots: [String]) -> (String, String)? {
        if let dir = container.compose?.workingDirectory, let root = Paths.deepest(containing: Paths.real(dir), in: roots) {
            return (root, "compose-working-dir")
        }
        let fromMounts = Set(container.bindSources.compactMap { Paths.deepest(containing: Paths.real($0), in: roots) })
        if fromMounts.count == 1, let root = fromMounts.first { return (root, "bind-mount") }
        return nil
    }
}
