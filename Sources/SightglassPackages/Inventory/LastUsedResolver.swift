import Darwin
import Foundation

/// Decides when a project or toolchain was last used, from evidence, in this order:
/// a process running there now; the newest modification outside the dependency folder; git activity;
/// then the access time of the folder, which alone gives only an estimate (macOS updates access
/// times lazily).
public struct LastUsedResolver: Sendable {
    /// Processes read once for the whole inventory.
    public var processes: [ProcessEntry]
    /// At most this many entries are read when looking for the newest modification in a project.
    public var modificationEntryLimit = 20_000
    /// The clock, injectable for tests.
    public var now: @Sendable () -> Date = { Date() }

    /// Creates a resolver over a process snapshot.
    public init(processes: [ProcessEntry]) {
        self.processes = processes
    }

    /// Last use of the project that owns `folder`.
    /// - Parameter newestAccessInFolder: The newest access time seen while measuring the folder, if it was measured.
    public func lastUsed(of folder: DependencyFolder, newestAccessInFolder: Date? = nil) -> LastUsed {
        if let p = processes.first(where: { process in
            process.workingDirectory.map { ScanRoots.isInside($0, folder.projectPath) } == true
                || process.executablePath.map { ScanRoots.isInside($0, folder.path) } == true
        }) {
            return LastUsed(date: .measured(now()), evidence: .runningProcess(pid: p.pid, name: p.name))
        }
        if let newest = newestModification(in: folder.projectPath, excluding: folder.path) {
            return LastUsed(date: .measured(newest.date), evidence: .modification(path: newest.path))
        }
        if let git = gitActivity(above: folder.projectPath) {
            return LastUsed(date: .measured(git.date), evidence: .gitActivity(path: git.path))
        }
        if let access = newestAccessInFolder ?? Self.accessTime(folder.path) {
            return LastUsed(date: .estimated(access), evidence: .accessTime(path: folder.path))
        }
        return .unknown
    }

    /// Last use of a toolchain: a process running its binaries now, else the access time of its main executable.
    public func lastUsed(of toolchain: Toolchain) -> LastUsed {
        if let p = processes.first(where: { $0.executablePath.map { ScanRoots.isInside($0, toolchain.path) } == true }) {
            return LastUsed(date: .measured(now()), evidence: .runningProcess(pid: p.pid, name: p.name))
        }
        let probe = toolchain.executablePath ?? toolchain.path
        if let access = Self.accessTime(probe) {
            return LastUsed(date: .estimated(access), evidence: .accessTime(path: probe))
        }
        return .unknown
    }

    /// The newest modification time under `project`, not entering `excluded`, other dependency
    /// folders, or `.git`. Reads at most ``modificationEntryLimit`` entries.
    public func newestModification(in project: String, excluding excluded: String) -> (date: Date, path: String)? {
        guard let duplicate = strdup(project) else { return nil }
        defer { free(duplicate) }
        var argv: [UnsafeMutablePointer<CChar>?] = [duplicate, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return nil }
        defer { fts_close(fts) }
        var best: (Int64, String)?
        var seen = 0
        // fts still returns a post-order visit for a skipped directory; remember which were skipped.
        var skipped = Set<String>()
        while let entry = fts_read(fts), seen < modificationEntryLimit {
            let info = Int32(entry.pointee.fts_info)
            let path = String(cString: entry.pointee.fts_path)
            if info == FTS_D, entry.pointee.fts_level > 0 {
                let name = (path as NSString).lastPathComponent
                if path == excluded || name == ".git" || DependencyRules.names.contains(name)
                    && DependencyFinder.classify(path: path, name: name, root: project) != nil {
                    fts_set(fts, entry, FTS_SKIP)
                    skipped.insert(path)
                    continue
                }
            }
            if info == FTS_DP, skipped.contains(path) { continue }
            guard info == FTS_F || info == FTS_SL || (info == FTS_DP && entry.pointee.fts_level > 0),
                  let st = entry.pointee.fts_statp?.pointee else { continue }
            seen += 1
            let mtime = Int64(st.st_mtimespec.tv_sec)
            if best.map({ mtime > $0.0 }) ?? true { best = (mtime, path) }
        }
        return best.map { (Date(timeIntervalSince1970: TimeInterval($0.0)), $0.1) }
    }

    /// The newest change to the repository's HEAD, index or reflog, for the repository holding `folder`.
    public func gitActivity(above folder: String) -> (date: Date, path: String)? {
        var current = folder
        for _ in 0..<12 {
            let dotGit = join(current, ".git")
            var st = stat()
            if lstat(dotGit, &st) == 0 {
                var gitDir = dotGit
                if st.st_mode & S_IFMT == S_IFREG,
                   let text = DependencyFinder.readPrefix(dotGit, limit: 4096),
                   let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) {
                    let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                    gitDir = target.hasPrefix("/") ? target : join(current, target)
                }
                var best: (Date, String)?
                for name in ["HEAD", "index", "logs/HEAD", "FETCH_HEAD", "ORIG_HEAD"] {
                    let path = join(gitDir, name)
                    var file = stat()
                    guard lstat(path, &file) == 0 else { continue }
                    let date = Date(timeIntervalSince1970: TimeInterval(file.st_mtimespec.tv_sec))
                    if best.map({ date > $0.0 }) ?? true { best = (date, path) }
                }
                return best.map { (date: $0.0, path: $0.1) }
            }
            let up = (current as NSString).deletingLastPathComponent
            if up == current { break }
            current = up
        }
        return nil
    }

    static func accessTime(_ path: String) -> Date? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(st.st_atimespec.tv_sec))
    }
}
