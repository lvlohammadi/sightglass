import Darwin
import Foundation

/// Why a folder was refused as a scan root.
public enum RootRefusal: Error, Sendable, Equatable, CustomStringConvertible {
    /// The folder does not exist or cannot be resolved.
    case missing(String)
    /// The path is not a directory.
    case notADirectory(String)
    /// The path resolves to `/`, which is never scanned.
    case fileSystemRoot
    /// The folder is on a network volume (or any volume macOS does not mark as local).
    case notLocal(String, fileSystem: String)

    /// A sentence for the caller.
    public var description: String {
        switch self {
        case .missing(let p): "\(p) does not exist"
        case .notADirectory(let p): "\(p) is not a folder"
        case .fileSystemRoot: "The whole disk (/) is never scanned; choose folders instead"
        case .notLocal(let p, let fs): "\(p) is on a \(fs) volume that is not local; network volumes are never scanned"
        }
    }
}

/// Helpers for the folders a caller asks to scan.
public enum ScanRoots {
    /// The path with symbolic links resolved (`realpath`), or nil when it does not exist.
    public static func canonical(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// True when `path` is `ancestor` or lies below it. Both should be canonical.
    public static func isInside(_ path: String, _ ancestor: String) -> Bool {
        if path == ancestor { return true }
        let prefix = ancestor.hasSuffix("/") ? ancestor : ancestor + "/"
        return path.hasPrefix(prefix)
    }

    /// True when `path` lies strictly below `ancestor`.
    public static func isStrictlyInside(_ path: String, _ ancestor: String) -> Bool {
        path != ancestor && isInside(path, ancestor)
    }

    /// Checks a root and returns its canonical path. Refuses `/`, files, missing paths and non-local volumes.
    public static func validate(_ path: String) throws(RootRefusal) -> String {
        guard let canonical = canonical(path) else { throw .missing(path) }
        if canonical == "/" { throw .fileSystemRoot }
        var st = stat()
        guard stat(canonical, &st) == 0 else { throw .missing(path) }
        guard st.st_mode & S_IFMT == S_IFDIR else { throw .notADirectory(path) }
        var fs = statfs()
        guard statfs(canonical, &fs) == 0 else { throw .missing(path) }
        if fs.f_flags & UInt32(MNT_LOCAL) == 0 {
            let name = withUnsafeBytes(of: fs.f_fstypename) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            throw .notLocal(path, fileSystem: name)
        }
        return canonical
    }

    /// Drops roots that lie inside another root in the list, keeping the order of the rest.
    public static func removingNested(_ roots: [String]) -> [String] {
        var kept: [String] = []
        for root in roots where !roots.contains(where: { $0 != root && isInside(root, $0) }) && !kept.contains(root) {
            kept.append(root)
        }
        return kept
    }
}
