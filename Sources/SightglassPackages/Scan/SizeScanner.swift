import Darwin
import Foundation

/// Runs blocking file-system work off the cooperative pool, at background priority with throttled disk I/O.
enum BackgroundWork {
    /// One serial queue: walks never compete with each other for the disk.
    private static let queue = DispatchQueue(label: "sightglass.packages.scan", qos: .background)

    /// Runs `work` on the background queue and returns its result.
    static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                let previous = getiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD)
                setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE)
                let result = work()
                if previous >= 0 { setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, previous) }
                continuation.resume(returning: result)
            }
        }
    }
}

/// What a scan cost.
public struct ScanMetrics: Sendable, Codable, Equatable {
    /// Wall time from start to finish.
    public var wallSeconds: Double
    /// Entries visited by walks in this scan (reused roots add nothing).
    public var entriesVisited: Int
    /// Entries visited per second of wall time.
    public var entriesPerSecond: Double
    /// Roots walked.
    public var rootsWalked: Int
    /// Roots reused from the cache.
    public var rootsReused: Int
    /// Peak resident memory of this process so far (`ru_maxrss`), in bytes.
    public var peakResidentBytes: UInt64
    /// Peak physical footprint of this process so far (`phys_footprint` peak), in bytes, when readable.
    public var peakFootprintBytes: UInt64?

    /// Process-wide peak memory right now.
    static func peakMemory() -> (resident: UInt64, footprint: UInt64?) {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let footprint: UInt64? = kr == KERN_SUCCESS ? UInt64(info.ledger_phys_footprint_peak) : nil
        return (UInt64(max(usage.ru_maxrss, 0)), footprint)
    }
}

/// The result of measuring a set of roots.
public struct SizeScanResult: Sendable {
    /// One measurement per accepted root, in the order given.
    public var measurements: [RootMeasurement]
    /// Roots whose measurement came from the cache.
    public var reused: Set<String>
    /// Roots that were refused, with the reason.
    public var refused: [String: RootRefusal]
    /// What the scan cost.
    public var metrics: ScanMetrics
    /// How cached roots were checked: "fingerprint and event log" or "fingerprint only".
    public var validation: String

    /// Reports for every measured root.
    public var reports: [SizeReport] { measurements.map(SizeReport.init) }
    /// All roots counted together, each file once.
    public var combined: CombinedUsage { CombinedUsage(measurements) }
}

/// Measures folders one at a time at background priority, reusing cached results that are still valid.
public actor SizeScanner {
    /// The cache, updated by every scan. Save it with ``ScanCache/save(to:)`` to keep it across launches.
    public private(set) var cache: ScanCache
    private let options: DiskUsageOptions
    private let useEventLog: Bool
    private let reuseSaved: Bool

    /// Creates a scanner.
    /// - Parameters:
    ///   - cache: Results from an earlier scan.
    ///   - options: How walks count.
    ///   - useEventLog: Check cached roots against the file-system event log as well as their fingerprint.
    ///   - reuseSaved: False walks every root asked for again. The cache still takes the new results, and
    ///     keeps its entries for roots this scanner is never asked about.
    public init(cache: ScanCache = ScanCache(), options: DiskUsageOptions = DiskUsageOptions(), useEventLog: Bool = true,
                reuseSaved: Bool = true) {
        self.cache = cache
        self.options = options
        self.useEventLog = useEventLog
        self.reuseSaved = reuseSaved
    }

    /// Drops cached results for `root` and everything inside it.
    public func invalidate(_ root: String) {
        cache.invalidate(ScanRoots.canonical(root) ?? root)
    }

    /// Measures `roots` in order. Roots are validated (never `/`, never a network volume) and walked
    /// one at a time at background priority. Cancelling the calling task stops the current walk and
    /// skips the rest; partial walks are returned with `complete == false` and are not cached.
    /// - Parameter progress: Called after each root with the number done and the total.
    public func measure(_ roots: [String], progress: (@Sendable (Int, Int) -> Void)? = nil) async -> SizeScanResult {
        let clock = ContinuousClock()
        let start = clock.now
        var accepted: [String] = []
        var refused: [String: RootRefusal] = [:]
        for root in roots {
            do {
                let canonical = try ScanRoots.validate(root)
                if !accepted.contains(canonical) { accepted.append(canonical) }
            } catch {
                refused[root] = error
            }
        }

        // One replay of the event log covers every cached root.
        let cachedRoots = reuseSaved ? accepted.filter { cache.entries[$0]?.options == options } : []
        var changes: FileEventChanges?
        // The replay covers everything up to this id; a root it clears is current as of here.
        let replayedUpTo = FileEventHistory.currentEventID()
        if useEventLog, let oldest = cachedRoots.compactMap({ cache.entries[$0]?.eventID }).min() {
            let roots = cachedRoots
            changes = await BackgroundWork.run { FileEventHistory.changes(since: oldest, under: roots, timeout: 20) }
        }

        let cancellation = ScanCancellation()
        var measurements: [RootMeasurement] = []
        var reused = Set<String>()
        var visited = 0
        var walked = 0
        let options = self.options
        await withTaskCancellationHandler {
            for (index, root) in accepted.enumerated() {
                if Task.isCancelled { break }
                let fingerprint = RootFingerprint.take(root)
                if reuseSaved, let entry = cache.entries[root], entry.options == options, entry.measurement.complete,
                   let fingerprint, fingerprint == entry.fingerprint,
                   !(changes?.touches(root) ?? false) {
                    // Move the entry's id forward, so the next replay covers only what happened since this one.
                    // Without this every replay starts at the first walk and grows until it times out.
                    if changes?.available == true { cache.entries[root]?.eventID = replayedUpTo }
                    measurements.append(entry.measurement)
                    reused.insert(root)
                    progress?(index + 1, accepted.count)
                    continue
                }
                let eventID = FileEventHistory.currentEventID()
                let m = await BackgroundWork.run { DiskUsage.measure(root, options: options, cancellation: cancellation) }
                visited += m.entriesVisited
                walked += 1
                measurements.append(m)
                if m.complete, let fingerprint {
                    cache.entries[root] = ScanCache.Entry(
                        measurement: m, fingerprint: fingerprint, eventID: eventID, options: options, measuredAt: Date())
                } else {
                    cache.entries[root] = nil
                }
                progress?(index + 1, accepted.count)
            }
        } onCancel: {
            cancellation.cancel()
        }

        let wall = (clock.now - start) / .seconds(1)
        let memory = ScanMetrics.peakMemory()
        let metrics = ScanMetrics(
            wallSeconds: wall, entriesVisited: visited, entriesPerSecond: wall > 0 ? Double(visited) / wall : 0,
            rootsWalked: walked, rootsReused: reused.count, peakResidentBytes: memory.resident,
            peakFootprintBytes: memory.footprint)
        let validation: String
        if let changes, changes.available {
            validation = "fingerprint and file-system event log"
        } else {
            validation = "fingerprint only (event log not read)"
        }
        return SizeScanResult(measurements: measurements, reused: reused, refused: refused, metrics: metrics, validation: validation)
    }
}
