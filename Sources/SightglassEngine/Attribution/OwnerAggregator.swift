import Foundation

/// Turns two process sweeps into per-owner usage over the measured time between them.
public struct OwnerAggregator: Sendable {
    private var classifier: OwnerClassifier
    private var worktrees: WorktreeResolver
    private var previous: [ProcessKey: ProcessCounters] = [:]
    private var previousTime: MonotonicTime?
    private var previousTakenAt: UInt64 = 0
    /// How many processes `Attribution.processes` keeps; 0 builds no list at all.
    public var processLimit = 0
    public static let defaultProcessLimit = 200

    public init(classifier: OwnerClassifier = OwnerClassifier(), worktrees: WorktreeResolver = WorktreeResolver()) {
        self.classifier = classifier
        self.worktrees = worktrees
    }

    /// Sizes of everything the aggregator keeps between sweeps, for the bounded-memory tests.
    var retained: (baseline: Int, direct: Int, apps: Int, bundles: Int, worktrees: Int) {
        let c = classifier.cacheSizes
        return (previous.count, c.direct, c.apps, c.bundles, worktrees.cacheCount)
    }

    /// Forgets the baseline, so the next sweep starts a fresh window.
    public mutating func reset() {
        previous.removeAll(keepingCapacity: true)
        previousTime = nil
    }

    /// Lets branch changes and new repositories be noticed.
    public mutating func invalidateWorktrees() { worktrees.invalidate() }

    private struct Delta {
        var cpuNanoseconds: UInt64 = 0
        var energyNanojoules: UInt64 = 0
        var read: UInt64 = 0, written: UInt64 = 0, wakeups: UInt64 = 0
    }

    private struct Sums {
        var cpuNs = 0.0, energyNj = 0.0, read = 0.0, written = 0.0, wakeups = 0.0
        var memory: UInt64 = 0
        var processes = 0, threads = 0, withBaseline = 0
        var cpuTimeNs = 0.0
        var topName = "", topCPU = -1.0, topMemory: UInt64 = 0
    }

    /// - Parameter systemBusyCores: average number of busy cores over the same window,
    ///   from the CPU tick counters; used for the coverage figure.
    /// - Returns: nil for the first sweep or when no time has passed.
    public mutating func aggregate(sweep: ProcessSweep, at time: MonotonicTime,
                                   systemBusyCores: Reading<Double>) -> Attribution? {
        defer {
            previous.removeAll(keepingCapacity: true)
            for p in sweep.processes { previous[p.key] = p }
            previousTime = time
            previousTakenAt = sweep.takenAtMicroseconds
        }
        guard let previousTime else { return nil }
        let elapsed = time.seconds(since: previousTime)
        guard elapsed > 0 else { return nil }

        let classification = classifier.classify(sweep.processes)
        var perOwner: [OwnerID: Sums] = [:]
        var ownerInfo: [OwnerID: Owner] = [:]
        var perWorktree: [String: (ref: WorktreeRef?, sums: Sums, owners: [String: Double], ids: Set<OwnerID>)] = [:]
        var totalThreads = 0
        let listing = processLimit > 0
        var listed: [(p: ProcessCounters, owner: OwnerID, delta: Delta?)] = []
        if listing { listed.reserveCapacity(sweep.processes.count) }

        for p in sweep.processes {
            guard let owner = classification.owners[p.pid] else { continue }
            ownerInfo[owner.id] = owner

            // A delta exists when we saw this exact process before, or when it
            // started inside the window (then everything it used is in the window).
            var delta: Delta?
            if let before = previous[p.key] {
                if p.cpuTimeNanoseconds >= before.cpuTimeNanoseconds {
                    delta = Delta(
                        cpuNanoseconds: p.cpuTimeNanoseconds - before.cpuTimeNanoseconds,
                        energyNanojoules: p.energyNanojoules >= before.energyNanojoules ? p.energyNanojoules - before.energyNanojoules : 0,
                        read: p.diskBytesRead >= before.diskBytesRead ? p.diskBytesRead - before.diskBytesRead : 0,
                        written: p.diskBytesWritten >= before.diskBytesWritten ? p.diskBytesWritten - before.diskBytesWritten : 0,
                        wakeups: p.wakeups >= before.wakeups ? p.wakeups - before.wakeups : 0)
                }
            } else if p.startTimeMicroseconds >= previousTakenAt {
                delta = Delta(cpuNanoseconds: p.cpuTimeNanoseconds, energyNanojoules: p.energyNanojoules,
                              read: p.diskBytesRead, written: p.diskBytesWritten, wakeups: p.wakeups)
            }

            func add(to s: inout Sums) {
                s.processes += 1
                s.threads += p.threadCount
                s.memory += p.footprintBytes
                s.cpuTimeNs += Double(p.cpuTimeNanoseconds)
                let cpu = delta.map { Double($0.cpuNanoseconds) }
                if let delta {
                    s.withBaseline += 1
                    s.cpuNs += Double(delta.cpuNanoseconds)
                    s.energyNj += Double(delta.energyNanojoules)
                    s.read += Double(delta.read); s.written += Double(delta.written)
                    s.wakeups += Double(delta.wakeups)
                }
                let score = cpu ?? 0
                if score > s.topCPU || (score == s.topCPU && p.footprintBytes > s.topMemory) {
                    s.topCPU = score; s.topMemory = p.footprintBytes; s.topName = p.name
                }
            }

            add(to: &perOwner[owner.id, default: Sums()])
            totalThreads += p.threadCount
            if listing { listed.append((p, owner.id, delta)) }

            let ref = p.workingDirectory.flatMap { worktrees.worktree(for: $0) }
            let slot = ref?.path ?? ""
            var entry = perWorktree[slot] ?? (ref, Sums(), [:], [])
            add(to: &entry.sums)
            entry.owners[owner.name, default: 0] += delta.map { Double($0.cpuNanoseconds) } ?? 0
            entry.ids.insert(owner.id)
            perWorktree[slot] = entry
        }

        let waiting = "Waiting for a second sample"
        func energy(_ sums: Sums) -> Reading<Double> {
            if let reason = sweep.energyUnavailableReason { return .unavailable(reason) }
            return rate(sums, sums.energyNj, scale: 1e9)
        }
        func rate(_ sums: Sums, _ value: Double, scale: Double = 1) -> Reading<Double> {
            sums.withBaseline > 0 ? .measured(value / scale / elapsed) : .unavailable(waiting)
        }

        var owners: [OwnerUsage] = perOwner.compactMap { id, s in
            guard let owner = ownerInfo[id] else { return nil }
            return OwnerUsage(
                owner: owner, processCount: s.processes,
                sessionCount: classification.sessionRoots[id]?.count ?? 0,
                cpu: rate(s, s.cpuNs, scale: 1e9), memoryBytes: s.memory,
                energyWatts: energy(s),
                diskReadBytesPerSecond: rate(s, s.read), diskWriteBytesPerSecond: rate(s, s.written),
                wakeupsPerSecond: rate(s, s.wakeups),
                networkBytesPerSecond: .unavailable(OwnerUsage.noNetwork),
                threadCount: s.threads, cpuTimeSeconds: s.cpuTimeNs / 1e9, topProcessName: s.topName)
        }
        owners.sort(by: Self.busierFirst)

        var slices: [WorktreeUsage] = perWorktree.map { slot, entry in
            let names = entry.owners.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
            return WorktreeUsage(path: slot.isEmpty ? nil : slot, repository: entry.ref?.repository, branch: entry.ref?.branch,
                                 processCount: entry.sums.processes, cpu: rate(entry.sums, entry.sums.cpuNs, scale: 1e9),
                                 memoryBytes: entry.sums.memory, energyWatts: energy(entry.sums),
                                 ownerNames: names, ownerIDs: entry.ids.sorted { ($0.kind.rawValue, $0.key) < ($1.kind.rawValue, $1.key) })
        }
        // Worktrees busiest first; the remainder always last.
        slices.sort {
            if ($0.path == nil) != ($1.path == nil) { return $1.path == nil }
            let a = $0.cpu.value ?? 0, b = $1.cpu.value ?? 0
            if a != b { return a > b }
            if $0.memoryBytes != $1.memoryBytes { return $0.memoryBytes > $1.memoryBytes }
            return ($0.path ?? "") < ($1.path ?? "")
        }

        let attributedCores = owners.compactMap(\.cpu.value).reduce(0, +)
        let coverage: Reading<Double> = systemBusyCores.map { busy in
            busy > 0.001 ? min(1, attributedCores / busy) : 1
        }

        var result = Attribution(owners: owners, worktrees: slices, totalProcessCount: sweep.totalCount,
                                 unreadableProcessCount: sweep.unreadableCount, threadCount: totalThreads,
                                 attributedCPUFraction: coverage, elapsedSeconds: elapsed)
        if listing {
            // The same deltas the owner sums used, divided by the same window.
            func measured(_ delta: Delta?, _ value: (Delta) -> UInt64, scale: Double = 1) -> Reading<Double> {
                delta.map { .measured(Double(value($0)) / scale / elapsed) } ?? .unavailable(waiting)
            }
            var processes = listed.map { entry in
                ProcessUsage(pid: entry.p.pid, name: entry.p.name, ownerID: entry.owner,
                             cpu: measured(entry.delta, { $0.cpuNanoseconds }, scale: 1e9),
                             memoryBytes: entry.p.footprintBytes,
                             energyWatts: sweep.energyUnavailableReason.map { .unavailable($0) }
                                 ?? measured(entry.delta, { $0.energyNanojoules }, scale: 1e9),
                             diskReadBytesPerSecond: measured(entry.delta, { $0.read }),
                             diskWriteBytesPerSecond: measured(entry.delta, { $0.written }),
                             threadCount: entry.p.threadCount)
            }
            processes.sort {
                let a = $0.cpu.value ?? 0, b = $1.cpu.value ?? 0
                if a != b { return a > b }
                if $0.memoryBytes != $1.memoryBytes { return $0.memoryBytes > $1.memoryBytes }
                return $0.pid < $1.pid
            }
            result.processesOmitted = max(processes.count - processLimit, 0)
            result.processes = Array(processes.prefix(processLimit))
        }
        return result
    }

    static func busierFirst(_ a: OwnerUsage, _ b: OwnerUsage) -> Bool {
        let ca = a.cpu.value ?? 0, cb = b.cpu.value ?? 0
        if ca != cb { return ca > cb }
        if a.memoryBytes != b.memoryBytes { return a.memoryBytes > b.memoryBytes }
        return a.owner.name < b.owner.name
    }
}
