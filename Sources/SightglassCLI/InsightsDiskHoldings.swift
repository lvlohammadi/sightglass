import Foundation
import SightglassDeveloper
import SightglassInsights
import SightglassPackages

/// `sightglass insights --folder`: sizes the worktrees and dependency folders under the given
/// folders now, with the same modules the app uses, for the idle-cost rule.
enum InsightsDiskHoldings {
    static func measure(folders: [String]) async -> [DiskHolding] {
        let monitor = DeveloperMonitor(configuration: DeveloperConfiguration(folders: folders, measureSizes: false))
        let snapshot = await monitor.poll()
        let sizes = WorktreeSizeCache()
        // The monitor also finds worktrees through running processes; only those under the folders are measured.
        var worktrees = snapshot.worktrees.filter { w in !w.isPrunable && DiskHolding.enclosingWorktree(of: w.path, in: folders) != nil }
        for i in worktrees.indices {
            guard let usage = try? sizes.measureNow(worktrees[i].path) else { continue }
            worktrees[i].size = .measured(usage.allocatedBytes)
            worktrees[i].sizeMeasuredAt = Date()
        }
        let report = await PackagesScanner().dependencies(roots: folders, measure: true)
        return holdings(worktrees: worktrees, folders: report.folders, measuredAt: Date())
    }

    /// The same mapping as the app's: measured sizes only, never zero for unknown.
    static func holdings(worktrees: [Worktree], folders: [DependencyFolder], measuredAt: Date) -> [DiskHolding] {
        let paths = worktrees.map(\.path)
        let fromWorktrees: [DiskHolding] = worktrees.compactMap { w in
            guard let bytes = w.size.value, let at = w.sizeMeasuredAt else { return nil }
            return .worktree(path: w.path, title: w.title, bytes: bytes, measuredAt: at, lastCommit: w.lastCommit.value)
        }
        let fromFolders: [DiskHolding] = folders.compactMap { f in
            guard let bytes = f.size?.exclusiveBytes.value else { return nil }
            let title = "\((f.path as NSString).lastPathComponent) in \((f.projectPath as NSString).lastPathComponent)"
            return .dependencyFolder(path: f.path, title: title, bytes: bytes, measuredAt: measuredAt,
                                     inWorktree: DiskHolding.enclosingWorktree(of: f.path, in: paths), lastUsed: f.lastUsed.date.value)
        }
        return fromWorktrees + fromFolders
    }
}
