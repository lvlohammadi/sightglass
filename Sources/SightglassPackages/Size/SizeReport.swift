import Foundation
import SightglassEngine

/// The size of one folder, with how each figure was measured.
public struct SizeReport: Sendable, Codable, Equatable {
    /// The folder.
    public var path: String
    /// Allocated bytes, each file once: `st_blocks × 512` summed. Equals `du -sk` × 1024 up to the final rounding.
    public var allocatedBytes: UInt64
    /// The figure `du -sk` prints for this folder alone.
    public var kilobytes: UInt64
    /// Bytes that removing this folder alone would free: files with one link minus blocks shared with
    /// APFS clones, plus hard-linked files whose every link is inside. Local snapshots can still hold freed blocks.
    public var exclusiveBytes: Reading<UInt64>
    /// Bytes of files that also have a hard link outside the folder (for example in a package store).
    public var hardLinkedOutsideBytes: UInt64
    /// Bytes of single-link files that APFS shares with a clone elsewhere (pnpm and Bun clone from their store).
    public var cloneSharedBytes: Reading<UInt64>
    /// Apparent size: `st_size` summed, each file once.
    public var logicalBytes: UInt64
    /// Regular files, each hard-linked file once.
    public var files: Int
    /// Directories, including the folder itself.
    public var directories: Int
    /// Symbolic links (never followed).
    public var symlinks: Int
    /// Entries that could not be read; their contents are not in any figure.
    public var unreadableCount: Int
    /// Some of the unreadable paths.
    public var unreadableSamples: [String]
    /// Mount points inside the folder that were not entered.
    public var skippedMountPoints: [String]
    /// False when the walk was cancelled; every figure is then a lower bound.
    public var complete: Bool
    /// Newest modification time of any entry.
    public var newestModification: Date?
    /// How the figures were measured, in one sentence.
    public var method: String

    /// Derives a report from a walk.
    public init(_ m: RootMeasurement) {
        path = m.path
        let allocated = m.allocatedBlocks
        allocatedBytes = allocated * 512
        kilobytes = duKilobytes(blocks: allocated)
        var whollyInside: UInt64 = 0
        var outside: UInt64 = 0
        for file in m.linked {
            if file.isWhollyInside { whollyInside += file.blocks * 512 } else { outside += file.blocks * 512 }
        }
        hardLinkedOutsideBytes = outside
        let singleBytes = m.singleBlocks * 512
        let cloneShared = singleBytes - min(m.singlePrivateBytes, singleBytes)
        let exclusive = m.singlePrivateBytes + whollyInside
        if !m.measuredPrivateSize {
            exclusiveBytes = .estimated(singleBytes + whollyInside)
            cloneSharedBytes = .unavailable(String(localized: "Clone sharing was not measured for this walk", bundle: .sightglass))
        } else if m.privateSizeUnreadable == 0 {
            exclusiveBytes = m.complete ? .measured(exclusive) : .estimated(exclusive)
            cloneSharedBytes = m.complete ? .measured(cloneShared) : .estimated(cloneShared)
        } else {
            // Files whose private size could not be read are counted as wholly private: an upper bound.
            exclusiveBytes = .estimated(exclusive)
            cloneSharedBytes = .estimated(cloneShared)
        }
        logicalBytes = m.logicalBytes
        files = m.files
        directories = m.directories
        symlinks = m.symlinks
        unreadableCount = m.unreadableCount
        unreadableSamples = m.unreadableSamples
        skippedMountPoints = m.skippedMountPoints
        complete = m.complete
        newestModification = m.newestModification.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        var method = "Allocated blocks (st_blocks) of every entry, hard links once, symbolic links not followed, other volumes not entered"
        if m.measuredPrivateSize { method += "; exclusive size from APFS private size per file" }
        if m.unreadableCount > 0 { method += "; \(m.unreadableCount) unreadable entries not counted" }
        if !m.complete { method += "; cancelled before the end, figures are lower bounds" }
        self.method = method
    }
}

/// Several folders counted together, each file once across all of them, as `du -skc a b c` does.
public struct CombinedUsage: Sendable, Codable, Equatable {
    /// One folder's part of the combined total.
    public struct Part: Sendable, Codable, Equatable {
        /// The folder.
        public var path: String
        /// Bytes first counted in this folder, given the order of the roots. Zero for a skipped nested root.
        public var newBytes: UInt64
        /// Bytes of hard-linked files this folder shares with each other root, keyed by that root's path.
        public var sharedWithRoots: [String: UInt64]
        /// True when this root lies inside another root and was left out to avoid counting it twice.
        public var skippedAsNested: Bool
    }

    /// The parts, in the order given; a root given more than once has one part.
    public var parts: [Part]
    /// Allocated bytes of the union.
    public var allocatedBytes: UInt64
    /// The total line `du -skc` prints for the same roots in one invocation.
    public var kilobytes: UInt64

    /// Combines measurements in the order given. Earlier roots claim shared files first,
    /// so pass stores before the projects that link to them.
    ///
    /// A root nested inside another is left out: plain `du` would count its single-link files twice.
    /// A root given twice is counted once: two equal paths would each read as nested in the other,
    /// and the folder would add nothing to the total.
    public init(_ measurements: [RootMeasurement]) {
        var seenPaths = Set<String>()
        let measurements = measurements.filter { seenPaths.insert($0.path).inserted }
        var firstOwner: [FileKey: Int] = [:]
        var holders: [FileKey: [Int]] = [:]
        var totalBlocks: UInt64 = 0
        var parts: [Part] = []
        let paths = measurements.map(\.path)
        for (index, m) in measurements.enumerated() {
            let nested = paths.enumerated().contains { other in
                other.offset != index && ScanRoots.isInside(m.path, other.element)
            }
            if nested {
                parts.append(Part(path: m.path, newBytes: 0, sharedWithRoots: [:], skippedAsNested: true))
                continue
            }
            var newBlocks = m.singleBlocks
            for file in m.linked {
                holders[file.key, default: []].append(index)
                if firstOwner[file.key] == nil {
                    firstOwner[file.key] = index
                    newBlocks += file.blocks
                }
            }
            totalBlocks += newBlocks
            parts.append(Part(path: m.path, newBytes: newBlocks * 512, sharedWithRoots: [:], skippedAsNested: false))
        }
        for (index, m) in measurements.enumerated() where !parts[index].skippedAsNested {
            var shared: [String: UInt64] = [:]
            for file in m.linked {
                guard let owners = holders[file.key], owners.count > 1 else { continue }
                for other in owners where other != index {
                    shared[paths[other], default: 0] += file.blocks * 512
                }
            }
            parts[index].sharedWithRoots = shared
        }
        self.parts = parts
        allocatedBytes = totalBlocks * 512
        kilobytes = duKilobytes(blocks: totalBlocks)
    }
}
