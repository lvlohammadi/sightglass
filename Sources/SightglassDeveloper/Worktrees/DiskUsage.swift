import Darwin
import Foundation
import SightglassEngine
import Synchronization

/// The space a folder takes on disk, counted the way `du` counts it.
public struct DiskUsage: Sendable, Equatable, Codable {
    /// Allocated bytes: the sum of `st_blocks × 512` over every entry, each file once.
    public var allocatedBytes: UInt64
    /// Files, links and folders visited.
    public var entryCount: Int
    /// Extra names of a hard-linked file that were seen and not counted again.
    public var hardLinkDuplicates: Int
    /// Entries that could not be read (permission or a race with deletion). Their space is missing.
    public var unreadableCount: Int
    /// What `du -sk` prints for the same tree: 1024-byte blocks, rounded up.
    public var kilobyteBlocks: UInt64 { (allocatedBytes / 512 + 1) / 2 }

    /// A usage figure.
    public init(allocatedBytes: UInt64, entryCount: Int, hardLinkDuplicates: Int, unreadableCount: Int) {
        self.allocatedBytes = allocatedBytes; self.entryCount = entryCount
        self.hardLinkDuplicates = hardLinkDuplicates; self.unreadableCount = unreadableCount
    }
}

/// Walks a folder with `fts` like `du` does: symbolic links are not followed,
/// mount points are crossed, each folder's own blocks count once, and a file with
/// several hard links counts once however many of its names are inside the tree.
public enum DiskUsageCalculator {
    /// The space under `path`. `shouldContinue` is polled so a caller can stop a long walk.
    public static func measure(_ path: String, shouldContinue: () -> Bool = { true }) throws -> DiskUsage {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            throw CommandError("Cannot read \(path): \(String(cString: strerror(errno)))")
        }
        let roots = CStringArray([path])
        // fts wants a mutable pointer to the array; the array outlives the walk.
        let stream: UnsafeMutablePointer<FTS>? = roots.pointers.withUnsafeBufferPointer { buffer in
            buffer.baseAddress.flatMap { base in
                fts_open(UnsafeMutablePointer(mutating: base), FTS_PHYSICAL | FTS_NOCHDIR, nil)
            }
        }
        guard let stream else { throw CommandError("Cannot walk \(path): \(String(cString: strerror(errno)))") }
        defer { fts_close(stream) }

        struct Inode: Hashable { var device: Int32; var inode: UInt64 }
        var seen = Set<Inode>()
        var blocks: UInt64 = 0
        var entries = 0, duplicates = 0, unreadable = 0

        while let entry = fts_read(stream) {
            if entries & 0x3ff == 0, !shouldContinue() { throw CancellationError() }
            let info = Int32(entry.pointee.fts_info)
            switch info {
            case FTS_DP:
                continue    // a folder's own blocks were counted on the way in
            case FTS_DNR, FTS_ERR, FTS_NS:
                unreadable += 1
                continue
            default:
                break
            }
            guard let statp = entry.pointee.fts_statp else { unreadable += 1; continue }
            let s = statp.pointee
            entries += 1
            if info != FTS_D, s.st_nlink > 1 {
                let key = Inode(device: s.st_dev, inode: s.st_ino)
                if !seen.insert(key).inserted { duplicates += 1; continue }
            }
            blocks += UInt64(max(0, s.st_blocks))
        }
        return DiskUsage(allocatedBytes: blocks * 512, entryCount: entries, hardLinkDuplicates: duplicates,
                         unreadableCount: unreadable)
    }
}

/// Worktree sizes, measured one at a time on a background thread with disk I/O
/// throttled, and kept until they are older than `maxAge`.
///
/// `size(of:)` never blocks: it returns the cached figure (an estimate once it
/// is stale) or "not measured yet", and queues a measurement.
public final class WorktreeSizeCache: Sendable {
    struct Entry: Sendable { var usage: DiskUsage; var measuredAt: Date }
    struct State: Sendable {
        var entries: [String: Entry] = [:]
        var queue: [String] = []
        var running = false
        var current: String?
        var failures: [String: String] = [:]
    }

    /// Seconds after which a cached size is shown as an estimate and measured again.
    public let maxAge: TimeInterval
    private let state = Mutex(State())
    private let measure: @Sendable (String) throws -> DiskUsage

    /// A cache. `measure` is replaceable for tests.
    public init(maxAge: TimeInterval = 600,
                measure: @escaping @Sendable (String) throws -> DiskUsage = { try DiskUsageCalculator.measure($0) }) {
        self.maxAge = maxAge; self.measure = measure
    }

    /// The cached size and when it was taken; queues a measurement when missing or stale.
    public func size(of path: String, now: Date = Date()) -> (Reading<UInt64>, Date?) {
        let (cached, failure) = state.withLock { s -> (Entry?, String?) in
            let entry = s.entries[path]
            if entry == nil || now.timeIntervalSince(entry?.measuredAt ?? .distantPast) > maxAge {
                if !s.queue.contains(path), s.current != path { s.queue.append(path) }
            }
            return (entry, s.failures[path])
        }
        startIfIdle()
        guard let cached else {
            return (.unavailable(failure ?? "Measuring at low priority"), nil)
        }
        let fresh = now.timeIntervalSince(cached.measuredAt) <= maxAge
        let bytes = cached.usage.allocatedBytes
        return (fresh && cached.usage.unreadableCount == 0 ? .measured(bytes) : .estimated(bytes), cached.measuredAt)
    }

    /// Measures `path` now on the calling thread and caches the result.
    @discardableResult
    public func measureNow(_ path: String) throws -> DiskUsage {
        let usage = try measure(path)
        state.withLock { $0.entries[path] = Entry(usage: usage, measuredAt: Date()) }
        return usage
    }

    /// Drops every cached figure.
    public func invalidate() { state.withLock { $0.entries.removeAll(); $0.failures.removeAll() } }

    /// True while measurements are queued or running.
    public var isBusy: Bool { state.withLock { $0.running || !$0.queue.isEmpty } }

    private func startIfIdle() {
        let start = state.withLock { s -> Bool in
            guard !s.running, !s.queue.isEmpty else { return false }
            s.running = true
            return true
        }
        guard start else { return }
        let thread = Thread { [self] in
            // Disk reads from this thread yield to everything else on the machine.
            setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE)
            while let path = state.withLock({ s -> String? in
                guard !s.queue.isEmpty else { s.running = false; s.current = nil; return nil }
                s.current = s.queue.removeFirst()
                return s.current
            }) {
                do {
                    let usage = try measure(path)
                    state.withLock { $0.entries[path] = Entry(usage: usage, measuredAt: Date()); $0.failures[path] = nil }
                } catch {
                    state.withLock { $0.failures[path] = "\(error)" }
                }
            }
        }
        thread.qualityOfService = .background
        thread.name = "Sightglass worktree size"
        thread.start()
    }
}
