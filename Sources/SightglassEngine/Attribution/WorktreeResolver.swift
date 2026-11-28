import Foundation

public enum FileKind: Sendable, Equatable { case file, directory }

/// The few file-system questions the worktree resolver asks, so tests can answer them.
public protocol FileProbing: Sendable {
    func kind(atPath path: String) -> FileKind?
    func text(atPath path: String) -> String?
}

public struct SystemFileProbe: FileProbing {
    public init() {}

    public func kind(atPath path: String) -> FileKind? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        switch st.st_mode & S_IFMT {
        case S_IFDIR: return .directory
        case S_IFREG: return .file
        default: return nil
        }
    }

    public func text(atPath path: String) -> String? {
        // HEAD, commondir and .git pointer files are a line or two.
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4_096) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Finds the git worktree a directory is inside, by walking up to the nearest `.git`.
/// Answers are cached; call `invalidate()` now and then so branch changes are seen.
public struct WorktreeResolver: Sendable {
    private let files: any FileProbing
    private var cache: [String: WorktreeRef?] = [:]
    private static let maxCacheEntries = 4_000

    public init(files: any FileProbing = SystemFileProbe()) {
        self.files = files
    }

    public mutating func invalidate() { cache.removeAll(keepingCapacity: true) }

    /// Entries in the cache, for the bounded-memory tests.
    var cacheCount: Int { cache.count }

    public mutating func worktree(for directory: String) -> WorktreeRef? {
        guard directory.hasPrefix("/"), directory != "/" else { return nil }
        if let hit = cache[directory] { return hit }
        if cache.count > Self.maxCacheEntries { cache.removeAll(keepingCapacity: true) }

        var visited: [String] = []
        var current = Self.normalize(directory)
        var result: WorktreeRef?
        var depth = 0
        while current != "/", !current.isEmpty, depth < 64 {
            if let hit = cache[current] { result = hit; break }
            visited.append(current)
            if let found = probe(current) { result = found; break }
            current = Self.parent(of: current)
            depth += 1
        }
        for path in visited { cache[path] = result }
        cache[directory] = result
        return result
    }

    private func probe(_ directory: String) -> WorktreeRef? {
        let dotGit = directory + "/.git"
        switch files.kind(atPath: dotGit) {
        case .directory:
            return WorktreeRef(path: directory, repository: Self.lastComponent(directory),
                               branch: Self.branch(fromHEAD: files.text(atPath: dotGit + "/HEAD")), isLinked: false)
        case .file:
            guard let pointer = files.text(atPath: dotGit),
                  let line = pointer.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("gitdir:") })
            else { return nil }
            var gitDir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            if !gitDir.hasPrefix("/") { gitDir = directory + "/" + gitDir }
            gitDir = Self.normalize(gitDir)
            let branch = Self.branch(fromHEAD: files.text(atPath: gitDir + "/HEAD"))
            guard let common = files.text(atPath: gitDir + "/commondir")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !common.isEmpty
            else {
                // A submodule: its own repository, stored inside the parent's .git.
                return WorktreeRef(path: directory, repository: Self.lastComponent(directory), branch: branch, isLinked: false)
            }
            let commonDir = Self.normalize(common.hasPrefix("/") ? common : gitDir + "/" + common)
            let name: String
            if Self.lastComponent(commonDir) == ".git" {
                name = Self.lastComponent(Self.parent(of: commonDir))
            } else {
                let bare = Self.lastComponent(commonDir)
                name = bare.hasSuffix(".git") ? String(bare.dropLast(4)) : bare
            }
            return WorktreeRef(path: directory, repository: name, branch: branch, isLinked: true)
        case nil:
            return nil
        }
    }

    static func branch(fromHEAD text: String?) -> String? {
        guard let head = text?.trimmingCharacters(in: .whitespacesAndNewlines), !head.isEmpty else { return nil }
        let prefix = "ref: refs/heads/"
        if head.hasPrefix(prefix) { return String(head.dropFirst(prefix.count)) }
        if head.hasPrefix("ref: ") { return String(head.dropFirst(5)) }
        if head.count >= 7, head.allSatisfy(\.isHexDigit) { return String(head.prefix(7)) }
        return nil
    }

    /// Resolves "." and ".." and drops duplicate and trailing slashes, without touching the disk.
    static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." { _ = parts.popLast(); continue }
            parts.append(part)
        }
        return "/" + parts.joined(separator: "/")
    }

    static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "/" }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? "/"
    }
}
