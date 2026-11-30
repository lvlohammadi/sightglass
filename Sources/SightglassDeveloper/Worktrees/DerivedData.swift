import Foundation
import SightglassEngine

/// Xcode's build products for a worktree live outside it, in DerivedData. Each folder there
/// has an `info.plist` whose `WorkspacePath` names the project, workspace or package it builds.
public enum DerivedData {
    /// One DerivedData folder and the project it belongs to.
    public struct Folder: Sendable, Codable, Equatable {
        /// The DerivedData folder.
        public var path: String
        /// The `.xcodeproj`, `.xcworkspace` or package folder, links resolved.
        public var workspacePath: String
        /// When Xcode last used it.
        public var lastAccessed: Date?
    }

    /// Xcode's DerivedData folder: the custom location from Xcode's settings when one is set,
    /// otherwise `~/Library/Developer/Xcode/DerivedData`.
    public static func defaultRoot(home: String = NSHomeDirectory()) -> String {
        if let custom = UserDefaults(suiteName: "com.apple.dt.Xcode")?.string(forKey: "IDECustomDerivedDataLocation"), !custom.isEmpty {
            return custom
        }
        return home + "/Library/Developer/Xcode/DerivedData"
    }

    /// Every folder under `root` that names its workspace. Folders without an `info.plist`
    /// (an unsaved document's) are skipped.
    public static func folders(in root: String = defaultRoot()) -> [Folder] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { return [] }
        return names.sorted().compactMap { name in
            let path = root + "/" + name
            guard let data = FileManager.default.contents(atPath: path + "/info.plist"),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let workspace = plist["WorkspacePath"] as? String, !workspace.isEmpty else { return nil }
            return Folder(path: path, workspacePath: Paths.real(workspace), lastAccessed: plist["LastAccessedDate"] as? Date)
        }
    }

    /// Fills in `derivedData` and `derivedDataSize` on each worktree whose folder contains a
    /// folder's workspace. Sizes come from `sizes` (lazily, like worktree sizes) and are kept
    /// apart from `size`, which stays what `du` reports for the worktree folder itself.
    public static func attach(_ folders: [Folder], to worktrees: inout [Worktree], sizes: WorktreeSizeCache?) {
        let roots = worktrees.map(\.path)
        var byWorktree: [String: [Folder]] = [:]
        for f in folders {
            if let root = Paths.deepest(containing: f.workspacePath, in: roots) { byWorktree[root, default: []].append(f) }
        }
        for i in worktrees.indices {
            let mine = byWorktree[worktrees[i].path] ?? []
            worktrees[i].derivedData = mine.map(\.path)
            guard !mine.isEmpty else { worktrees[i].derivedDataSize = .measured(0); continue }
            guard let sizes else { worktrees[i].derivedDataSize = .unavailable(String(localized: "Not measured", bundle: .sightglass)); continue }
            var total: Reading<UInt64> = .measured(0)
            for f in mine {
                let (size, _) = sizes.size(of: f.path)
                total = total.combined(with: size, +)
            }
            worktrees[i].derivedDataSize = total
        }
    }
}
