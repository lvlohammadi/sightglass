import Foundation
import SightglassDeveloper
import SightglassInsights
import SightglassPackages

/// The disk sizes the insights' idle-cost rule judges: worktrees from the developer store and
/// dependency folders from the Packages area's last scan. Nothing is measured here; each size
/// is the one its module last measured, with the time it was measured.
@MainActor
enum DiskHoldingsFeed {
    /// The dependency folders the Packages area found last, and when.
    private(set) static var dependencyFolders: [DependencyFolder] = []
    private(set) static var dependenciesMeasuredAt: Date?
    /// The shared caches of the same scan; nil until one has run. The Disk panel reads them.
    private(set) static var sharedCaches: [SharedCache]?

    /// Called with each Packages scan.
    static func record(_ folders: [DependencyFolder], caches: [SharedCache]? = nil, at date: Date = Date()) {
        dependencyFolders = folders
        if let caches { sharedCaches = caches }
        dependenciesMeasuredAt = date
    }

    /// Every measured holding, worktrees first.
    static func holdings(_ developer: DeveloperSnapshot?) -> [DiskHolding] {
        let worktrees = developer?.worktrees ?? []
        return Self.worktrees(worktrees)
            + Self.dependencies(dependencyFolders, measuredAt: dependenciesMeasuredAt, worktrees: worktrees.map(\.path))
    }

    /// Worktrees with a measured size; a size not measured yet is left out, never counted as zero.
    nonisolated static func worktrees(_ worktrees: [Worktree]) -> [DiskHolding] {
        worktrees.compactMap { w in
            guard !w.isPrunable, let bytes = w.size.value, let at = w.sizeMeasuredAt else { return nil }
            return .worktree(path: w.path, title: w.title, bytes: bytes, measuredAt: at, lastCommit: w.lastCommit.value)
        }
    }

    /// Dependency folders with a measured size of their own (hard links elsewhere not counted).
    nonisolated static func dependencies(_ folders: [DependencyFolder], measuredAt: Date?, worktrees: [String]) -> [DiskHolding] {
        guard let measuredAt else { return [] }
        return folders.compactMap { f in
            guard let bytes = f.size?.exclusiveBytes.value else { return nil }
            let title = "\((f.path as NSString).lastPathComponent) in \((f.projectPath as NSString).lastPathComponent)"
            return .dependencyFolder(path: f.path, title: title, bytes: bytes, measuredAt: measuredAt,
                                     inWorktree: DiskHolding.enclosingWorktree(of: f.path, in: worktrees), lastUsed: f.lastUsed.date.value)
        }
    }
}
