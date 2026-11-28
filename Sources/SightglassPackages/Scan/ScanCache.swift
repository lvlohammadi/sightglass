import Darwin
import Foundation

/// A cheap fingerprint of a root, taken before it is walked. If it differs later, the root changed.
///
/// It covers the root's own modification time and inode, and the name, type, size and modification
/// time of every direct child. Adding, removing or replacing a package changes it. A file changed in
/// place deep inside the tree does not; the file-system event log covers that case.
public struct RootFingerprint: Sendable, Codable, Equatable {
    /// Root `st_mtime` in nanoseconds.
    public var modification: Int64
    /// Root `st_ino`.
    public var inode: UInt64
    /// FNV-1a hash over the direct children.
    public var childrenHash: UInt64
    /// Number of direct children.
    public var childCount: Int

    /// Fingerprints `path`, or returns nil when it cannot be read.
    public static func take(_ path: String) -> RootFingerprint? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let modification = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        guard st.st_mode & S_IFMT == S_IFDIR else {
            return RootFingerprint(modification: modification, inode: st.st_ino, childrenHash: UInt64(bitPattern: Int64(st.st_size)), childCount: 0)
        }
        guard let dir = opendir(path) else { return nil }
        defer { closedir(dir) }
        var rows: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if name == "." || name == ".." { continue }
            var child = stat()
            let childPath = path.hasSuffix("/") ? path + name : path + "/" + name
            if lstat(childPath, &child) == 0 {
                let ns = Int64(child.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(child.st_mtimespec.tv_nsec)
                rows.append("\(name)\u{0}\(child.st_mode)\u{0}\(child.st_size)\u{0}\(ns)\u{0}\(child.st_ino)")
            } else {
                rows.append("\(name)\u{0}?")
            }
        }
        rows.sort()
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for row in rows {
            for byte in row.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
            hash ^= 0x0a
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return RootFingerprint(modification: modification, inode: st.st_ino, childrenHash: hash, childCount: rows.count)
    }
}

/// Measurements kept between scans, keyed by canonical root path.
///
/// A cached root is reused only when its fingerprint is unchanged and, where the event log can be
/// read, no event touched it since the walk began. The cache lives in memory unless the caller
/// saves it to a file it chooses.
public struct ScanCache: Sendable, Codable, Equatable {
    /// One cached root.
    public struct Entry: Sendable, Codable, Equatable {
        /// The walk's result.
        public var measurement: RootMeasurement
        /// Fingerprint taken just before the walk.
        public var fingerprint: RootFingerprint
        /// Event-log id taken just before the walk.
        public var eventID: UInt64
        /// The options the walk used; a walk with other options is not reused.
        public var options: DiskUsageOptions
        /// When the walk finished.
        public var measuredAt: Date
    }

    /// Format version; a file with another version is ignored.
    public var version = 1
    /// Entries by canonical root path.
    public var entries: [String: Entry] = [:]

    /// An empty cache.
    public init() {}

    /// Loads a cache saved with ``save(to:)``. Returns an empty cache when the file is missing or from another version.
    public static func load(from url: URL) -> ScanCache {
        guard let data = try? Data(contentsOf: url),
              let cache = try? PropertyListDecoder().decode(ScanCache.self, from: data),
              cache.version == ScanCache().version
        else { return ScanCache() }
        return cache
    }

    /// Writes the cache atomically to `url`.
    public func save(to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// Removes the entry for `root` and every entry inside it.
    public mutating func invalidate(_ root: String) {
        entries = entries.filter { !ScanRoots.isInside($0.key, root) }
    }
}


