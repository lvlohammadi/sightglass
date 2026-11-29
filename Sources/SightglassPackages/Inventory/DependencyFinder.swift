import Darwin
import Foundation

/// What a search for dependency folders found, and what it cost.
public struct DependencySearch: Sendable {
    /// Folders found, in walk order.
    public var folders: [DependencyFolder]
    /// Directories visited.
    public var directoriesVisited: Int
    /// Directories that could not be listed.
    public var unreadableDirectories: Int
    /// False when cancelled.
    public var complete: Bool
    /// Wall time.
    public var seconds: Double
}

/// Finds dependency and build-output folders under the roots a caller chooses.
///
/// The walk stays on the root's volume, never follows symbolic links, never enters a folder it has
/// matched (so `node_modules` inside `node_modules` is not counted twice), and skips `.git`,
/// app and library bundles, and any excluded path below a root (shared caches and toolchains are
/// listed by the adapters, not here). A root the caller names is always searched, even if it is excluded.
public struct DependencyFinder: Sendable {
    /// Canonical paths not entered.
    public var excludedPaths: Set<String>
    /// Folder names never entered.
    public var skippedNames: Set<String> = [".git", ".hg", ".svn", ".Trash"]
    /// Folder name suffixes never entered (bundles).
    public var skippedSuffixes: [String] = [".app", ".photoslibrary", ".musiclibrary", ".tvlibrary", ".imovielibrary",
                                            ".xcarchive", ".framework", ".bundle", ".kext", ".pkg"]

    /// Creates a finder that does not enter `excludedPaths`.
    public init(excludedPaths: Set<String> = []) {
        self.excludedPaths = excludedPaths
    }

    /// Walks each root (validated: never `/`, never a network volume) and returns the folders found.
    public func find(in roots: [String], cancellation: ScanCancellation? = nil) -> DependencySearch {
        let clock = ContinuousClock()
        let start = clock.now
        var result = DependencySearch(folders: [], directoriesVisited: 0, unreadableDirectories: 0, complete: true, seconds: 0)
        for root in ScanRoots.removingNested(roots.compactMap { try? ScanRoots.validate($0) }) {
            walk(root, into: &result, cancellation: cancellation)
            if !result.complete { break }
        }
        result.seconds = (clock.now - start) / .seconds(1)
        return result
    }

    private func walk(_ root: String, into result: inout DependencySearch, cancellation: ScanCancellation?) {
        guard let duplicate = strdup(root) else { return }
        defer { free(duplicate) }
        var argv: [UnsafeMutablePointer<CChar>?] = [duplicate, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV | FTS_NOSTAT, nil) else { return }
        defer { fts_close(fts) }
        while let entry = fts_read(fts) {
            let info = Int32(entry.pointee.fts_info)
            if info == FTS_DNR { result.unreadableDirectories += 1; continue }
            guard info == FTS_D else { continue }
            result.directoriesVisited += 1
            if result.directoriesVisited & 255 == 0, cancellation?.isCancelled == true {
                result.complete = false
                return
            }
            let path = String(cString: entry.pointee.fts_path)
            if entry.pointee.fts_level > 0 {
                let name = (path as NSString).lastPathComponent
                if skippedNames.contains(name) || skippedSuffixes.contains(where: { name.hasSuffix($0) }) || excludedPaths.contains(path) {
                    fts_set(fts, entry, FTS_SKIP)
                    continue
                }
                if DependencyRules.names.contains(name), let folder = Self.classify(path: path, name: name, root: root) {
                    result.folders.append(folder)
                    fts_set(fts, entry, FTS_SKIP)
                }
            }
        }
    }

    /// Applies the rules to one folder. Returns nil when no rule's conditions hold.
    /// - Parameter root: The scan root; parent folders above it are not searched for lockfiles.
    public static func classify(path: String, name: String, root: String) -> DependencyFolder? {
        let parent = (path as NSString).deletingLastPathComponent
        for rule in DependencyRules.all where rule.folderName == name {
            if let parentName = rule.parentName, (parent as NSString).lastPathComponent != parentName { continue }
            var project = path
            for _ in 0..<rule.projectDepth { project = (project as NSString).deletingLastPathComponent }
            if !rule.requiredSiblings.isEmpty, !rule.requiredSiblings.contains(where: { exists(join(project, $0)) }) { continue }
            if !rule.requiredInside.isEmpty, !rule.requiredInside.contains(where: { exists(join(path, $0)) }) { continue }

            var lockfile: (path: String, source: DependencyRule.Source)?
            var searchFolder = project
            while true {
                if let hit = rule.lockfiles.first(where: { exists(join(searchFolder, $0.name)) }) {
                    lockfile = (join(searchFolder, hit.name), hit)
                    break
                }
                let up = (searchFolder as NSString).deletingLastPathComponent
                guard rule.searchParents, up != searchFolder, ScanRoots.isStrictlyInside(up, root) || up == root else { break }
                searchFolder = up
            }
            let manifest = rule.manifests.first { exists(join(project, $0.name)) }
            let markers = nodeMarkers(path, kind: rule.kind)
            let toolID = lockfile?.source.toolID ?? markers.installedBy ?? manifest?.toolID
            let hint: String? = if let lockfile { lockfile.source.hint }
                else if rule.kind == .nodeModules, let tool = markers.installedBy { "\(tool) install" }
                else { manifest?.hint }
            let rebuild = (lockfile != nil || manifest != nil)
                ? RebuildSource(manifest: manifest.map { join(project, $0.name) }, lockfile: lockfile?.path, toolID: toolID, rebuildHint: hint)
                : nil
            return DependencyFolder(path: path, kind: rule.kind, projectPath: project,
                                    rebuildSource: rebuild, installedBy: markers.installedBy, linkedStore: markers.store)
        }
        return nil
    }

    /// What a node_modules folder says about who installed it.
    static func nodeMarkers(_ path: String, kind: DependencyKind) -> (installedBy: String?, store: String?) {
        guard kind == .nodeModules else { return (nil, nil) }
        if let text = readPrefix(join(path, ".modules.yaml"), limit: 1 << 20) {
            let store = text.firstMatch(of: /"?storeDir"?\s*:\s*"?([^"\n,]+)"?/).map { String($0.output.1) }
            return ("pnpm", store.flatMap { ScanRoots.canonical($0) } ?? store)
        }
        if exists(join(path, ".package-lock.json")) { return ("npm", nil) }
        if exists(join(path, ".yarn-state.yml")) { return ("yarn", nil) }
        if exists(join(path, ".yarn-integrity")) { return ("yarn", nil) }
        return (nil, nil)
    }

    static func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    static func readPrefix(_ path: String, limit: Int) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: limit)).map { String(decoding: $0, as: UTF8.self) }
    }
}
