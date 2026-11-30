import Darwin
import Foundation
import SightglassEngine

/// A project folder that may be removed, with what can rebuild it.
public struct FolderTarget: Sendable, Codable, Equatable {
    /// The folder as found (canonical when found by the scanner).
    public var path: String
    /// The root the caller selected; nothing outside it is ever removed.
    public var root: String
    /// What the folder is.
    public var kind: DependencyKind
    /// The project it belongs to.
    public var projectPath: String
    /// What can rebuild it.
    public var rebuildSource: RebuildSource?

    /// Creates a target from a scanned folder and the root it was found under.
    public init(_ folder: DependencyFolder, root: String) {
        path = folder.path
        self.root = root
        kind = folder.kind
        projectPath = folder.projectPath
        rebuildSource = folder.rebuildSource
    }
}

/// What a clean-up would do.
public enum CleanupAction: Sendable, Codable, Equatable {
    /// Run a tool's own command.
    case runCommand(ToolCommand)
    /// Remove a project folder that a lockfile or manifest can rebuild.
    case removeFolder(FolderTarget)
}

/// Why a clean-up is refused.
public enum CleanupBlocker: Sendable, Codable, Equatable, CustomStringConvertible {
    /// The tool has no offline clean-up command.
    case noCommand(String)
    /// The tool's executable is gone.
    case toolMissing(String)
    /// Nothing can rebuild the folder.
    case noRebuildSource
    /// The lockfile or manifest that would rebuild it no longer exists.
    case rebuildSourceGone(String)
    /// A process uses the folder or its project.
    case inUse([FolderUse])
    /// The folder is itself a symbolic link.
    case symbolicLink(String)
    /// The folder resolves outside the selected root.
    case outsideRoot(path: String, root: String)
    /// The folder is the selected root itself, or the root is `/`.
    case isRoot(String)
    /// The path is not a directory.
    case notADirectory(String)
    /// The path does not exist.
    case missing(String)
    /// The folder's name does not match its kind (expected `node_modules`, found something else).
    case unexpectedName(expected: String, found: String)
    /// Another volume is mounted inside the folder.
    case otherVolumeInside(String)
    /// Part of the folder cannot be read, so it cannot be removed completely.
    case unreadableInside(String)

    /// A sentence for the caller.
    public var description: String {
        switch self {
        case .noCommand(let why): why
        case .toolMissing(let exe): "\(exe) no longer exists"
        case .noRebuildSource: "No lockfile or manifest can rebuild this folder"
        case .rebuildSourceGone(let path): "\(path) is gone, so the folder could not be rebuilt"
        case .inUse(let uses): "In use by " + uses.map { "\($0.name) (pid \($0.pid), \($0.how))" }.joined(separator: ", ")
        case .symbolicLink(let path): "\(path) is a symbolic link; links are never followed for removal"
        case .outsideRoot(let path, let root): "\(path) is not inside the selected folder \(root)"
        case .isRoot(let path): "\(path) is the selected folder itself"
        case .notADirectory(let path): "\(path) is not a folder"
        case .missing(let path): "\(path) does not exist"
        case .unexpectedName(let expected, let found): "Expected a folder named \(expected), found \(found)"
        case .otherVolumeInside(let path): "Another volume is mounted at \(path)"
        case .unreadableInside(let path): "\(path) cannot be read, so the folder cannot be removed completely"
        }
    }
}

/// A proposed clean-up. Nothing happens until the caller passes it to ``CleanupExecutor`` with the
/// preview it showed.
public struct CleanupProposal: Sendable, Codable, Equatable, Identifiable {
    /// The cache, toolchain or folder it concerns.
    public var id: String
    /// What to show as the title.
    public var title: String
    /// What would happen; nil when nothing can be offered.
    public var action: CleanupAction?
    /// The exact command or folder action, to show before anything runs.
    public var preview: String
    /// Bytes expected to be freed: the folder's exclusive size, or the cache's size for a tool command (an upper bound).
    public var expectedFreedBytes: Reading<UInt64>
    /// Why it cannot run; empty when it can.
    public var blockers: [CleanupBlocker]

    /// True when the action may run.
    public var isAllowed: Bool { action != nil && blockers.isEmpty }
}

/// Builds proposals and checks their guards. It never changes anything.
public struct CleanupPlanner: Sendable {
    /// Finds processes that use a folder.
    public var usage: any FolderUseProbing

    /// Creates a planner.
    public init(usage: any FolderUseProbing = SystemFolderUseProbe()) {
        self.usage = usage
    }

    /// A shared cache is cleaned only through its tool's own command.
    public func propose(cache: SharedCache) -> CleanupProposal {
        let expected: Reading<UInt64> = cache.size.map { .estimated($0.allocatedBytes) } ?? .unavailable(String(localized: "Not measured", bundle: .sightglass))
        guard let command = cache.cleanCommand else {
            return CleanupProposal(id: cache.id, title: cache.name, action: nil, preview: "",
                                   expectedFreedBytes: .unavailable(String(localized: "No command", bundle: .sightglass)),
                                   blockers: [.noCommand(cache.noCommandReason ?? "No clean-up command")])
        }
        return CleanupProposal(id: cache.id, title: cache.name, action: .runCommand(command),
                               preview: "\(command.displayString)\n\(command.effect)", expectedFreedBytes: expected,
                               blockers: commandBlockers(command))
    }

    /// A toolchain is removed only through its manager's own uninstall command, never while it runs.
    public func propose(toolchain: Toolchain) -> CleanupProposal {
        let expected: Reading<UInt64> = toolchain.size.map { $0.exclusiveBytes } ?? .unavailable(String(localized: "Not measured", bundle: .sightglass))
        guard let command = toolchain.uninstallCommand else {
            return CleanupProposal(id: toolchain.id, title: "\(toolchain.runtime) \(toolchain.version.version)", action: nil, preview: "",
                                   expectedFreedBytes: .unavailable(String(localized: "No command", bundle: .sightglass)),
                                   blockers: [.noCommand("\(toolchain.managerID) has no uninstall command Sightglass can run")])
        }
        var blockers = commandBlockers(command)
        if case .runningProcess(let pid, let name) = toolchain.lastUsed.evidence {
            blockers.append(.inUse([FolderUse(pid: pid, name: name, how: "executable", path: toolchain.path)]))
        }
        return CleanupProposal(id: toolchain.id, title: "\(toolchain.runtime) \(toolchain.version.version)", action: .runCommand(command),
                               preview: "\(command.displayString)\n\(command.effect)", expectedFreedBytes: expected, blockers: blockers)
    }

    /// A project folder is removed only when a lockfile or manifest can rebuild it, no process uses it,
    /// and it resolves to a real folder strictly inside `root`.
    public func propose(folder: DependencyFolder, root: String, mode: RemovalMode = .moveToTrash) -> CleanupProposal {
        let target = FolderTarget(folder, root: root)
        let verb = mode == .moveToTrash ? "Move to the Trash" : "Delete permanently"
        let rebuild = folder.rebuildSource.flatMap { s in s.rebuildHint.map { " (rebuild with `\($0)` from \(((s.lockfile ?? s.manifest) ?? "") as NSString).lastPathComponent))" } } ?? ""
        return CleanupProposal(id: folder.path, title: "\(folder.kind.rawValue) in \((folder.projectPath as NSString).lastPathComponent)",
                               action: .removeFolder(target), preview: "\(verb): \(folder.path)\(rebuild)",
                               expectedFreedBytes: folder.size?.exclusiveBytes ?? .unavailable(String(localized: "Not measured", bundle: .sightglass)),
                               blockers: folderBlockers(target))
    }

    /// The guards for a command: the executable must still exist.
    public func commandBlockers(_ command: ToolCommand) -> [CleanupBlocker] {
        access(command.executable, X_OK) == 0 ? [] : [.toolMissing(command.executable)]
    }

    /// The guards for a folder, checked from scratch.
    public func folderBlockers(_ target: FolderTarget) -> [CleanupBlocker] {
        var blockers: [CleanupBlocker] = []
        guard let root = ScanRoots.canonical(target.root) else { return [.missing(target.root)] }
        if root == "/" { return [.isRoot("/")] }
        var st = stat()
        guard lstat(target.path, &st) == 0 else { return [.missing(target.path)] }
        if st.st_mode & S_IFMT == S_IFLNK { return [.symbolicLink(target.path)] }
        guard st.st_mode & S_IFMT == S_IFDIR else { return [.notADirectory(target.path)] }
        // Resolve every link in the parents too: a folder reached through a link may live anywhere.
        guard let real = ScanRoots.canonical(target.path) else { return [.missing(target.path)] }
        if real == root { return [.isRoot(real)] }
        if !ScanRoots.isStrictlyInside(real, root) { return [.outsideRoot(path: real, root: root)] }

        let expected = DependencyRules.all.first { $0.kind == target.kind }?.folderName
        let name = (real as NSString).lastPathComponent
        if let expected, name != expected, !(target.kind == .pythonVirtualEnv && DependencyRules.all.contains { $0.kind == .pythonVirtualEnv && $0.folderName == name }) {
            blockers.append(.unexpectedName(expected: expected, found: name))
        }
        if let source = target.rebuildSource, source.canRebuild {
            let files = [source.lockfile, source.manifest].compactMap { $0 }
            if !files.contains(where: { access($0, F_OK) == 0 }) {
                blockers.append(.rebuildSourceGone(files.first ?? ""))
            }
        } else {
            blockers.append(.noRebuildSource)
        }
        let project = ScanRoots.canonical(target.projectPath) ?? target.projectPath
        let uses = usage.uses(folder: real, project: project)
        if !uses.isEmpty { blockers.append(.inUse(uses)) }
        return blockers
    }
}

/// How a folder is removed.
public enum RemovalMode: String, Sendable, Codable {
    /// Moved to the Trash; recoverable. The default.
    case moveToTrash
    /// Unlinked entry by entry; not recoverable.
    case delete
}

/// What an execution did.
public enum CleanupOutcome: Sendable, Equatable {
    /// Dry run: nothing ran or changed. For a folder, the read-only walk's entry count is included.
    case dryRun(preview: String, entries: Int?)
    /// Refused; nothing ran or changed.
    case refused([CleanupBlocker])
    /// The caller's confirmation did not match the proposal's preview; nothing ran.
    case notConfirmed
    /// The tool command ran.
    case commandFinished(CommandResult)
    /// The folder was removed.
    case removed(path: String, entries: Int, mode: RemovalMode, trashLocation: String?)
    /// Removal started and failed part way.
    case failed(String)
}

/// Removes folders.
public protocol FolderRemoving: Sendable {
    /// Moves `path` to the Trash and returns where it went.
    func moveToTrash(_ path: String) throws -> String?
    /// Deletes `path` and everything in it; returns the number of entries removed.
    func delete(_ path: String) throws -> Int
}

/// An error from removal.
public struct RemovalError: Error, Sendable, Equatable, CustomStringConvertible {
    /// What went wrong.
    public var description: String
}

/// Removes folders without following symbolic links and without leaving the folder's volume.
public struct SafeFolderRemover: FolderRemoving {
    /// Creates a remover.
    public init() {}

    public func moveToTrash(_ path: String) throws -> String? {
        var result: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &result)
        return result?.path
    }

    public func delete(_ path: String) throws -> Int {
        try FolderWalk.walk(path, delete: true)
    }
}

/// Read-only and deleting walks used by clean-up.
enum FolderWalk {
    /// Walks `path` physically on its own volume. With `delete`, unlinks every entry depth first.
    /// Before deleting anything, a read-only pass refuses folders with another volume or an unreadable part inside.
    static func walk(_ path: String, delete: Bool) throws -> Int {
        let count = try pass(path, delete: false)
        return delete ? try pass(path, delete: true) : count
    }

    private static func pass(_ path: String, delete: Bool) throws -> Int {
        guard let duplicate = strdup(path) else { throw RemovalError(description: "Out of memory") }
        defer { free(duplicate) }
        var argv: [UnsafeMutablePointer<CChar>?] = [duplicate, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            throw RemovalError(description: "Cannot open \(path)")
        }
        defer { fts_close(fts) }
        var device: Int32 = 0
        var entries = 0
        let prefix = path.hasSuffix("/") ? path : path + "/"
        while let entry = fts_read(fts) {
            let current = String(cString: entry.pointee.fts_path)
            guard current == path || current.hasPrefix(prefix) else {
                throw RemovalError(description: "Walk left the folder at \(current)")
            }
            let info = Int32(entry.pointee.fts_info)
            switch info {
            case FTS_D:
                guard let st = entry.pointee.fts_statp?.pointee else { continue }
                if entry.pointee.fts_level == 0 { device = st.st_dev } else if st.st_dev != device {
                    throw RemovalError(description: CleanupBlocker.otherVolumeInside(current).description)
                }
            case FTS_DP:
                entries += 1
                if delete, rmdir(current) != 0 {
                    throw RemovalError(description: "Could not remove \(current): \(String(cString: strerror(errno)))")
                }
            case FTS_DNR, FTS_ERR, FTS_NS:
                throw RemovalError(description: CleanupBlocker.unreadableInside(current).description)
            case FTS_DC:
                continue
            default:
                entries += 1
                // unlink removes a symbolic link itself, never its target.
                if delete, unlink(current) != 0 {
                    throw RemovalError(description: "Could not remove \(current): \(String(cString: strerror(errno)))")
                }
            }
        }
        return entries
    }
}

/// Runs proposals the caller has shown and confirmed. Every guard is checked again right before acting.
public struct CleanupExecutor: Sendable {
    /// Re-checks guards.
    public var planner: CleanupPlanner
    /// Runs tool commands.
    public var runner: any CommandRunning
    /// Removes folders.
    public var remover: any FolderRemoving
    /// Seconds a tool command may run.
    public var commandTimeout: Double = 1800

    /// Creates an executor.
    public init(planner: CleanupPlanner = CleanupPlanner(), runner: any CommandRunning = SystemCommandRunner(),
                remover: any FolderRemoving = SafeFolderRemover()) {
        self.planner = planner
        self.runner = runner
        self.remover = remover
    }

    /// Runs `proposal` if `confirmedPreview` is exactly the preview the caller showed and every guard still holds.
    /// - Parameters:
    ///   - dryRun: Check everything and report what would happen; run nothing and change nothing.
    ///   - mode: For folders: Trash (default) or permanent deletion.
    public func execute(_ proposal: CleanupProposal, confirmedPreview: String, dryRun: Bool,
                        mode: RemovalMode = .moveToTrash) -> CleanupOutcome {
        guard confirmedPreview == proposal.preview, !proposal.preview.isEmpty else { return .notConfirmed }
        guard let action = proposal.action else { return .refused(proposal.blockers) }
        switch action {
        case .runCommand(let command):
            let blockers = planner.commandBlockers(command) + proposal.blockers.filter {
                if case .inUse = $0 { true } else { false }
            }
            if !blockers.isEmpty { return .refused(blockers) }
            if dryRun { return .dryRun(preview: proposal.preview, entries: nil) }
            return .commandFinished(runner.run(command.executable, command.arguments, searchPath: command.searchPath,
                                               timeout: commandTimeout))
        case .removeFolder(let target):
            let blockers = planner.folderBlockers(target)
            if !blockers.isEmpty { return .refused(blockers) }
            guard let real = ScanRoots.canonical(target.path) else { return .refused([.missing(target.path)]) }
            let entries: Int
            do {
                entries = try FolderWalk.walk(real, delete: false)
            } catch {
                return .refused([.unreadableInside("\(error)")])
            }
            if dryRun { return .dryRun(preview: proposal.preview, entries: entries) }
            do {
                switch mode {
                case .moveToTrash:
                    let location = try remover.moveToTrash(real)
                    return .removed(path: real, entries: entries, mode: mode, trashLocation: location)
                case .delete:
                    let removed = try remover.delete(real)
                    return .removed(path: real, entries: removed, mode: mode, trashLocation: nil)
                }
            } catch {
                return .failed("\(error)")
            }
        }
    }
}
