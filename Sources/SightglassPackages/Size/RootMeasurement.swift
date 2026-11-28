import Foundation

/// Identity of one file on one volume. All hard links to a file share it.
public struct FileKey: Hashable, Sendable, Codable {
    /// `st_dev` of the volume.
    public var device: Int32
    /// `st_ino` on that volume.
    public var inode: UInt64

    /// Creates a key from a device and inode number.
    public init(device: Int32, inode: UInt64) {
        self.device = device
        self.inode = inode
    }
}

/// A file with more than one hard link, recorded once per root however many of its links the root holds.
public struct LinkedFile: Sendable, Codable, Equatable {
    /// The file's identity.
    public var key: FileKey
    /// Allocated size in 512-byte blocks (`st_blocks`).
    public var blocks: UInt64
    /// `st_nlink`: how many names the file has on the volume.
    public var linkCount: UInt32
    /// How many of those names lie inside the measured root.
    public var linksInRoot: UInt32

    /// Creates a record.
    public init(key: FileKey, blocks: UInt64, linkCount: UInt32, linksInRoot: UInt32) {
        self.key = key
        self.blocks = blocks
        self.linkCount = linkCount
        self.linksInRoot = linksInRoot
    }

    /// True when every name of the file lies inside the root, so removing the root frees it.
    public var isWhollyInside: Bool { linksInRoot >= linkCount }
}

/// The raw result of walking one root. Sizes are kept in 512-byte blocks, the unit `du` sums,
/// so a total can be rounded exactly the way `du` rounds it.
///
/// This is what the cache stores; ``SizeReport`` and ``CombinedUsage`` are derived from it.
public struct RootMeasurement: Sendable, Codable, Equatable {
    /// The canonical path that was walked.
    public var path: String
    /// `st_dev` of the root.
    public var device: Int32
    /// Blocks of every entry counted on its own: directories, symbolic links and files with one link.
    public var singleBlocks: UInt64
    /// Of the single-link regular files, the bytes APFS reports as private (not shared with a clone),
    /// plus the blocks of directories and links. Equal to `singleBlocks * 512` on a volume without clones.
    public var singlePrivateBytes: UInt64
    /// Single-link regular files whose private size could not be read (not APFS, or the call failed).
    /// Their full allocation is counted as private.
    public var privateSizeUnreadable: Int
    /// Single-link regular files that share at least some blocks with a clone.
    public var clonedFiles: Int
    /// Files with more than one hard link, each listed once.
    public var linked: [LinkedFile]
    /// Sum of `st_size` (apparent size), each file once.
    public var logicalBytes: UInt64
    /// Regular files counted (each hard-linked file once).
    public var files: Int
    /// Directories counted, including the root.
    public var directories: Int
    /// Symbolic links counted. They are never followed.
    public var symlinks: Int
    /// Other entries (sockets, pipes, devices).
    public var otherEntries: Int
    /// Names that pointed at a file already counted in this root (extra hard links).
    public var duplicateLinks: Int
    /// Entries that could not be read or listed. Their contents are not counted, exactly as `du` does.
    public var unreadableCount: Int
    /// Up to twenty unreadable paths, for display.
    public var unreadableSamples: [String]
    /// Directories on another volume that were not entered.
    public var skippedMountPoints: [String]
    /// Newest `st_mtime` among the entries, in seconds since 1970.
    public var newestModification: Int64?
    /// Newest `st_atime` among the entries, in seconds since 1970.
    public var newestAccess: Int64?
    /// False when the walk was cancelled before it finished.
    public var complete: Bool
    /// Entries visited.
    public var entriesVisited: Int
    /// Wall time of the walk.
    public var seconds: Double
    /// Whether private (clone-aware) sizes were requested for this walk.
    public var measuredPrivateSize: Bool

    /// An empty measurement for `path`.
    public init(path: String) {
        self.path = path
        device = 0
        singleBlocks = 0
        singlePrivateBytes = 0
        privateSizeUnreadable = 0
        clonedFiles = 0
        linked = []
        logicalBytes = 0
        files = 0
        directories = 0
        symlinks = 0
        otherEntries = 0
        duplicateLinks = 0
        unreadableCount = 0
        unreadableSamples = []
        skippedMountPoints = []
        newestModification = nil
        newestAccess = nil
        complete = true
        entriesVisited = 0
        seconds = 0
        measuredPrivateSize = false
    }

    /// Total allocated blocks for this root alone, each hard-linked file once.
    public var allocatedBlocks: UInt64 {
        linked.reduce(singleBlocks) { $0 + $1.blocks }
    }
}

/// Converts 512-byte blocks to the kilobyte figure `du -k` prints: rounded up, once, at the end.
@inline(__always)
public func duKilobytes(blocks: UInt64) -> UInt64 { (blocks + 1) / 2 }
