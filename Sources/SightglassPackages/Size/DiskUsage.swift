import Darwin
import Foundation
import Synchronization

/// A flag a long walk checks between entries. Setting it stops the walk at the next check;
/// the partial result is returned with `complete == false`.
public final class ScanCancellation: Sendable {
    private let flag = Atomic<Bool>(false)

    /// Creates a flag that is not set.
    public init() {}

    /// Asks every walk that holds this flag to stop.
    public func cancel() { flag.store(true, ordering: .relaxed) }

    /// True once ``cancel()`` has been called.
    public var isCancelled: Bool { flag.load(ordering: .relaxed) }
}

/// How a walk counts.
public struct DiskUsageOptions: Sendable, Equatable, Codable {
    /// Enter directories on other volumes. Off by default, so a walk never wanders onto a network
    /// or external volume mounted inside the tree.
    public var crossDevices = false
    /// Ask APFS for each single-link file's private size (the part not shared with a clone).
    public var measurePrivateSize = true
    /// How many unreadable paths to keep for display.
    public var unreadableSampleLimit = 20

    /// The defaults: stay on one volume, measure private sizes.
    public init(crossDevices: Bool = false, measurePrivateSize: Bool = true) {
        self.crossDevices = crossDevices
        self.measurePrivateSize = measurePrivateSize
    }
}

/// Walks a tree and counts allocated size the way `du` does.
///
/// Method, chosen to match `/usr/bin/du` on macOS exactly:
/// - `fts` in physical mode: symbolic links are counted as links and never followed, including the root.
/// - Every entry adds its `st_blocks` (512-byte units): directories, files and links.
/// - A non-directory with `st_nlink > 1` is counted the first time its device and inode are seen.
/// - A directory that cannot be listed, or an entry that cannot be read, adds nothing and is reported.
/// - The kilobyte figure is the block total rounded up once, at the end (``duKilobytes(blocks:)``).
///
/// The one deliberate difference from plain `du`: by default the walk does not enter other volumes
/// (like `du -x`), and lists the mount points it skipped.
public enum DiskUsage {
    /// Walks `path` and returns its measurement. Never throws: a missing root is reported as unreadable.
    /// - Parameters:
    ///   - path: The root. Use a canonical path (see ``ScanRoots/canonical(_:)``) so results compare.
    ///   - options: What to count.
    ///   - cancellation: Checked every 512 entries.
    public static func measure(
        _ path: String, options: DiskUsageOptions = DiskUsageOptions(), cancellation: ScanCancellation? = nil
    ) -> RootMeasurement {
        let clock = ContinuousClock()
        let start = clock.now
        var m = RootMeasurement(path: path)
        m.measuredPrivateSize = options.measurePrivateSize

        var flags = FTS_PHYSICAL | FTS_NOCHDIR
        if !options.crossDevices { flags |= FTS_XDEV }

        guard let duplicate = strdup(path) else {
            m.unreadableCount = 1
            m.unreadableSamples = [path]
            return m
        }
        defer { free(duplicate) }
        var argv: [UnsafeMutablePointer<CChar>?] = [duplicate, nil]
        guard let fts = fts_open(&argv, flags, nil) else {
            m.unreadableCount = 1
            m.unreadableSamples = [path]
            return m
        }
        defer { fts_close(fts) }

        var linkedIndex: [FileKey: Int] = [:]
        var rootDevice: Int32 = 0
        var privateBuffer = PrivateSizeReader()
        var bulk = BulkPrivateSizes()
        // Private sizes per open directory, keyed by the directory's fts entry, loaded on first use.
        var directorySizes: [Int: [UInt64: UInt64]] = [:]
        var bulkUnavailable = false

        func noteUnreadable(_ entry: UnsafeMutablePointer<FTSENT>) {
            m.unreadableCount += 1
            if m.unreadableSamples.count < options.unreadableSampleLimit {
                m.unreadableSamples.append(String(cString: entry.pointee.fts_path))
            }
        }

        func noteTimes(_ st: stat) {
            let mtime = Int64(st.st_mtimespec.tv_sec)
            if m.newestModification.map({ mtime > $0 }) ?? true { m.newestModification = mtime }
            let atime = Int64(st.st_atimespec.tv_sec)
            if m.newestAccess.map({ atime > $0 }) ?? true { m.newestAccess = atime }
        }

        while let entry = fts_read(fts) {
            m.entriesVisited += 1
            if m.entriesVisited & 511 == 0, cancellation?.isCancelled == true {
                m.complete = false
                break
            }
            let info = Int32(entry.pointee.fts_info)
            switch info {
            case FTS_D:
                guard let st = entry.pointee.fts_statp?.pointee else { continue }
                if entry.pointee.fts_level == 0 {
                    rootDevice = st.st_dev
                    m.device = st.st_dev
                } else if st.st_dev != rootDevice, !options.crossDevices {
                    m.skippedMountPoints.append(String(cString: entry.pointee.fts_path))
                }
            case FTS_DP:
                directorySizes[Int(bitPattern: entry)] = nil
                guard let st = entry.pointee.fts_statp?.pointee else { continue }
                let blocks = UInt64(max(st.st_blocks, 0))
                m.singleBlocks += blocks
                m.singlePrivateBytes += blocks * 512
                m.directories += 1
                m.logicalBytes += UInt64(max(st.st_size, 0))
                noteTimes(st)
            case FTS_DNR:
                // du warns and adds nothing for a directory it cannot list, not even the directory's own blocks.
                m.directories += 1
                noteUnreadable(entry)
            case FTS_ERR, FTS_NS:
                noteUnreadable(entry)
            case FTS_DC:
                continue
            default:
                guard let st = entry.pointee.fts_statp?.pointee else {
                    noteUnreadable(entry)
                    continue
                }
                if entry.pointee.fts_level == 0 { m.device = st.st_dev }
                let blocks = UInt64(max(st.st_blocks, 0))
                let type = st.st_mode & S_IFMT
                if st.st_nlink > 1 {
                    let key = FileKey(device: st.st_dev, inode: st.st_ino)
                    if let index = linkedIndex[key] {
                        m.linked[index].linksInRoot += 1
                        m.duplicateLinks += 1
                        continue
                    }
                    linkedIndex[key] = m.linked.count
                    m.linked.append(LinkedFile(key: key, blocks: blocks, linkCount: UInt32(st.st_nlink), linksInRoot: 1))
                } else {
                    m.singleBlocks += blocks
                    var privateBytes = blocks * 512
                    if type == S_IFREG, blocks > 0, options.measurePrivateSize {
                        var measured: UInt64?
                        if !bulkUnavailable, let parent = entry.pointee.fts_parent, entry.pointee.fts_level > 0 {
                            let key = Int(bitPattern: parent)
                            if directorySizes[key] == nil {
                                // The parent's path is the first fts_pathlen bytes of the shared path buffer.
                                let length = Int(parent.pointee.fts_pathlen)
                                let parentPath = entry.pointee.fts_path.withMemoryRebound(to: UInt8.self, capacity: length) {
                                    String(decoding: UnsafeBufferPointer(start: $0, count: length), as: UTF8.self)
                                }
                                if let sizes = bulk.read(directory: parentPath) {
                                    directorySizes[key] = sizes
                                } else {
                                    bulkUnavailable = true
                                }
                            }
                            measured = directorySizes[key]?[UInt64(st.st_ino)]
                        }
                        if measured == nil { measured = privateBuffer.privateSize(entry.pointee.fts_accpath) }
                        if let measured {
                            let capped = min(measured, privateBytes)
                            if capped < privateBytes { m.clonedFiles += 1 }
                            privateBytes = capped
                        } else {
                            m.privateSizeUnreadable += 1
                        }
                    }
                    m.singlePrivateBytes += privateBytes
                }
                m.logicalBytes += UInt64(max(st.st_size, 0))
                switch type {
                case S_IFREG: m.files += 1
                case S_IFLNK: m.symlinks += 1
                default: m.otherEntries += 1
                }
                noteTimes(st)
            }
        }
        m.seconds = (clock.now - start) / .seconds(1)
        return m
    }
}

/// Reads `ATTR_CMNEXT_PRIVATESIZE` for every entry of a directory in one `getattrlistbulk` pass,
/// keyed by inode. One call per directory instead of one per file.
struct BulkPrivateSizes {
    /// Reused for every directory of a walk.
    private var buffer = [UInt8](repeating: 0, count: 32 * 1024)

    /// Private sizes of the directory's entries by inode, or nil when the volume does not report them.
    mutating func read(directory path: String) -> [UInt64: UInt64]? {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var attributes = attrlist()
        attributes.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID)
        attributes.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        let options = UInt64(FSOPT_ATTR_CMN_EXTENDED)
        var sizes: [UInt64: UInt64] = [:]
        var sawAny = false
        while true {
            let count = buffer.withUnsafeMutableBytes { raw in
                getattrlistbulk(fd, &attributes, raw.baseAddress, raw.count, options)
            }
            if count < 0 { return sawAny ? sizes : nil }
            if count == 0 { break }
            buffer.withUnsafeBytes { raw in
                var offset = 0
                for _ in 0..<Int(count) {
                    guard offset + 4 <= raw.count else { break }
                    let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                    guard length > 0, offset + length <= raw.count else { break }
                    // Layout: length, returned attribute set (5 × u32), name reference (8), object type (4),
                    // file id (8), then the private size (8) only when it was returned.
                    var field = offset + 4
                    let returnedCommon = raw.loadUnaligned(fromByteOffset: field, as: UInt32.self)
                    let returnedFork = raw.loadUnaligned(fromByteOffset: field + 16, as: UInt32.self)
                    field += 20
                    if returnedCommon & UInt32(ATTR_CMN_NAME) != 0 { field += 8 }
                    if returnedCommon & UInt32(ATTR_CMN_OBJTYPE) != 0 { field += 4 }
                    var inode: UInt64?
                    if returnedCommon & UInt32(ATTR_CMN_FILEID) != 0 {
                        inode = raw.loadUnaligned(fromByteOffset: field, as: UInt64.self)
                        field += 8
                    }
                    if returnedFork & UInt32(ATTR_CMNEXT_PRIVATESIZE) != 0, let inode, field + 8 <= offset + length {
                        let value = raw.loadUnaligned(fromByteOffset: field, as: Int64.self)
                        if value >= 0 { sizes[inode] = UInt64(value) }
                        sawAny = true
                    }
                    offset += length
                }
            }
        }
        return sizes
    }
}

/// Reads `ATTR_CMNEXT_PRIVATESIZE`: the bytes of a file that APFS does not share with any clone.
struct PrivateSizeReader {
    private var attributes: attrlist = {
        var a = attrlist()
        a.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        a.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        return a
    }()

    /// The private size, or nil when the volume does not report one.
    mutating func privateSize(_ path: UnsafePointer<CChar>) -> UInt64? {
        // Layout: a 32-bit length, then the requested off_t.
        var buffer: (UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0)
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED)
        let result = withUnsafeMutableBytes(of: &buffer) { raw in
            getattrlist(path, &attributes, raw.baseAddress, raw.count, options)
        }
        guard result == 0 else { return nil }
        return withUnsafeBytes(of: &buffer) { raw in
            let length = raw.load(fromByteOffset: 0, as: UInt32.self)
            guard length >= 12 else { return nil }
            let value = raw.loadUnaligned(fromByteOffset: 4, as: Int64.self)
            return value >= 0 ? UInt64(value) : nil
        }
    }
}
