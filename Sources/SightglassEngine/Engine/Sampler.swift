import Foundation

/// The set of sources an engine reads. Any of them may be missing; what it
/// would have provided is then reported as unavailable.
public struct EngineSources: Sendable {
    public var machine: MachineInfo
    public var cpu: (any CPUSource)?
    public var memory: (any MemorySource)?
    public var network: (any NetworkSource)?
    public var gpu: (any GPUSource)?
    public var diskSpace: (any DiskSpaceSource)?
    public var diskIO: (any DiskIOSource)?
    public var battery: (any BatterySource)?
    public var thermal: (any ThermalSource)?
    public var processes: (any ProcessSource)?
    /// Set by the app and the command-line tool from the network module.
    public var tunnel: (any TunnelSource)?
    /// Cluster frequencies, read only while a view asks for them (`setFrequencyActive`).
    public var clusterFrequency: (any ClusterFrequencySource)?
    /// GPU power, read only while a view asks for it (`setGPUPowerActive`).
    public var gpuPower: (any GPUPowerSource)?
    /// Where worktrees are looked up from processes' working directories (the disk; nothing
    /// in fixture replays, so a replay does not depend on the Mac it runs on).
    public var files: any FileProbing = SystemFileProbe()
    /// The process whose cost is reported as the monitor's own.
    public var selfPid: Int32

    public init(machine: MachineInfo) {
        self.machine = machine
        self.selfPid = getpid()
    }
}

/// Reads each feed on its own interval, off the main thread at utility priority, and
/// publishes one coalesced snapshot per wake-up. What to read and how often comes from the
/// plan (`PerformancePolicy`); a feed the plan leaves out is never read.
public actor Sampler: HistoryReading {
    private let sources: EngineSources
    private let clock: any EngineClock
    private var plan: SamplingPlan

    private var sequence: UInt64 = 0
    /// When each feed was last read, and the interval it was read at then.
    private var lastRead: [Feed: MonotonicTime] = [:]
    private var readInterval: [Feed: Double] = [:]
    /// Wall-clock span of each feed's latest read, published with every snapshot.
    private var windows: [Feed: FeedWindow] = [:]
    private var processViewActive = false
    /// Views listing single processes; the per-process list is built only while one is open.
    private var processListViewers = 0
    private var frequencyViewers = 0
    /// Wall-clock time of each feed's last read, to tell a sleep from a pause (`elapsed`).
    private var lastWall: [Feed: Date] = [:]
    private var gpuPowerViewers = 0
    private var historyActive = true
    /// How many times each feed was read: for tests and the cost of a tick.
    public private(set) var readCounts: [Feed: Int] = [:]
    /// CPU time the engine spent reading and computing, on its own thread (nanoseconds).
    /// Counted per call, so other work in the process does not change it.
    public private(set) var cpuNanoseconds: UInt64 = 0
    /// How many times the engine woke up and read something.
    public private(set) var wakeUps = 0

    // Baselines for rates.
    private var previousTicks: [CoreTicks]?
    private var previousInterfaces: [InterfaceCounters]?
    private var previousMemory: MemoryCounters?
    private var previousDiskIO: DiskIOSnapshot?
    private var processWindowTicks: [CoreTicks]?
    /// Wall-clock time of the tick read that opened the current process window.
    private var processWindowStart: Date?
    private var previousSelf: (counters: ProcessCounters, time: MonotonicTime)?
    private var aggregator = OwnerAggregator()

    // Latest value of every feed.
    private var cpu = CPUVitals.unavailable(String(localized: "Not read yet", bundle: .sightglass))
    private var memory: MemoryVitals
    private var network = NetworkVitals.unavailable(String(localized: "Not read yet", bundle: .sightglass))
    private var gpu = GPUVitals.unavailable(String(localized: "Not read yet", bundle: .sightglass))
    private var volumes: [VolumeSpace] = []
    private var diskRead: Reading<Double> = .unavailable(String(localized: "Not read yet", bundle: .sightglass))
    private var diskWrite: Reading<Double> = .unavailable(String(localized: "Not read yet", bundle: .sightglass))
    private var battery = BatteryVitals.unavailable(String(localized: "Not read yet", bundle: .sightglass))
    private var thermal = ThermalVitals.unavailable(String(localized: "Not read yet", bundle: .sightglass))
    private var attribution: Attribution?
    private var attributionSequence: UInt64 = 0
    private var processSweeps: UInt64 = 0
    private var threadsRead = false
    private var selfCost = SelfCost.unknown

    private var rings = HistoryRings()
    private var owners = OwnerHistory()
    private var subscribers: [UUID: AsyncStream<Snapshot>.Continuation] = [:]
    private var loop: Task<Void, Never>?
    public private(set) var latest: Snapshot?

    public init(sources: EngineSources, clock: any EngineClock = SystemClock(), plan: SamplingPlan = .default) {
        self.sources = sources
        self.clock = clock
        self.plan = plan
        self.memory = .unavailable("Not read yet", totalBytes: sources.machine.memoryBytes)
        self.aggregator = OwnerAggregator(worktrees: WorktreeResolver(files: sources.files))
    }

    // MARK: Control

    public func start() {
        guard loop == nil else { return }
        // Utility priority: the readings are background work and belong on the efficiency
        // cores. Each wake-up may be coalesced by the plan's tolerance.
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let (delay, tolerance) = await self.tick()
                try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(delay * tolerance))
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    public var isRunning: Bool { loop != nil }

    /// Stops sampling and forgets every baseline, so the first values after a
    /// resume are not averaged across the pause.
    public func pause() {
        stop()
        previousTicks = nil; previousInterfaces = nil; previousMemory = nil; previousDiskIO = nil
        processWindowTicks = nil; processWindowStart = nil; previousSelf = nil
        aggregator.reset()
        lastRead = [:]; readInterval = [:]; windows = [:]
        rings.breakGrid()
    }

    /// A new plan applies from the next wake-up; a feed that became faster is read at once.
    public func setPlan(_ plan: SamplingPlan) {
        let wasRunning = loop != nil
        let faster = plan.intervals.contains { feed, interval in (self.plan.intervals[feed] ?? .infinity) > interval * 1.5 }
        self.plan = plan
        if wasRunning && faster {
            // Restart the loop so a sleeping 30 s wait does not delay the panel that just opened.
            stop(); start()
        }
    }

    public var currentPlan: SamplingPlan { plan }

    /// Tells the engine a view is listing threads. Kept for callers without a full plan.
    public func setProcessViewActive(_ active: Bool) { processViewActive = active }

    /// A view that lists single processes opened (true) or closed (false). Counted, so two
    /// views can be open; while none is, `Attribution.processes` is nil and costs nothing.
    public func setProcessListActive(_ active: Bool) {
        processListViewers = max(0, processListViewers + (active ? 1 : -1))
    }

    /// A view that shows cluster frequency opened (true) or closed (false). Counted; while none
    /// is open the frequency is not read (it costs about nine times the rest of the fast sample).
    public func setFrequencyActive(_ active: Bool) {
        frequencyViewers = max(0, frequencyViewers + (active ? 1 : -1))
    }

    /// A view that shows GPU power opened (true) or closed (false). Counted; while none is open
    /// the GPU energy counter is not read.
    public func setGPUPowerActive(_ active: Bool) {
        gpuPowerViewers = max(0, gpuPowerViewers + (active ? 1 : -1))
    }

    /// Whether a view is listing single processes.
    public var processListActive: Bool { processListViewers > 0 }

    /// A stream of snapshots that keeps only the newest one for a slow consumer.
    public func snapshots() -> AsyncStream<Snapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Snapshot.self, bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        if let latest { continuation.yield(latest) }
        return stream
    }

    private func removeSubscriber(_ id: UUID) { subscribers[id] = nil }

    public func history() -> VitalsHistory { rings.history() }

    public func ownerWindow(_ resource: HistoryResource, length: TimeInterval, end: Date, buckets: Int) -> HistoryWindow {
        owners.window(resource, length: length, end: end, buckets: buckets)
    }

    // MARK: Sampling

    /// Reads whatever is due, publishes, and returns the seconds until the next feed is due
    /// with the tolerance allowed on that wait. Nothing wakes the engine sooner than that.
    func tick() -> (delay: Double, tolerance: Double) {
        let now = clock.now()
        let due = plan.due(now: now, lastRead: lastRead)
        if !due.isEmpty {
            wakeUps += 1
            let snapshot = sample(due, now: now)
            for continuation in subscribers.values { continuation.yield(snapshot) }
        }
        guard let deadline = plan.nextDeadline(lastRead: lastRead) else {
            return (plan.intervals.isEmpty ? 60 : 0.01, plan.timerTolerance)
        }
        return (min(max(deadline.seconds(since: clock.now()), 0.01), plan.fastest ?? 60), plan.timerTolerance)
    }

    /// Takes one sample of the given tiers right now. Used by the command-line tool and tests.
    @discardableResult
    public func sampleOnce(_ tiers: SamplingPlan.TierSet = .all) -> Snapshot {
        sample(tiers.feeds, now: clock.now())
    }

    /// Reads the given feeds right now.
    @discardableResult
    public func sampleOnce(feeds: Set<Feed>) -> Snapshot {
        sample(feeds, now: clock.now())
    }

    /// Seconds since a feed was last read, and whether that is too long to rate across (the
    /// Mac slept, the app was paused): then the feed starts a new window instead.
    private func elapsed(_ feed: Feed, now: MonotonicTime) -> (seconds: Double, stale: Bool) {
        guard let last = lastRead[feed] else { return (0, false) }
        let seconds = now.seconds(since: last)
        let interval = max(readInterval[feed] ?? 1, plan.interval(feed) ?? 1)
        // The monotonic clock stops while the Mac sleeps, but some counters move during a sleep
        // (network in Power Nap): wall time far ahead of monotonic time means the window spans a
        // sleep, so it starts again instead of dividing a sleep's bytes by a second (a spike).
        if let wall = lastWall[feed], clock.wallNow().timeIntervalSince(wall) - seconds > max(2, interval) {
            return (seconds, true)
        }
        return (seconds, seconds > interval * 5)
    }

    private func markRead(_ feed: Feed, now: MonotonicTime) {
        // Taken just before the source is read: the read's own duration is microseconds.
        let wall = clock.wallNow()
        windows[feed] = FeedWindow(start: lastRead[feed] == nil ? nil : windows[feed]?.end, end: wall)
        lastRead[feed] = now
        lastWall[feed] = wall
        readInterval[feed] = plan.interval(feed) ?? 1
        readCounts[feed, default: 0] += 1
    }

    private func sample(_ feeds: Set<Feed>, now: MonotonicTime) -> Snapshot {
        let cpuAtStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        defer { cpuNanoseconds &+= clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) &- cpuAtStart }
        // Each feed is timed at its own read, not at the start of the wake-up: a rate divides
        // by the time between its two counter reads, whatever was read before it.
        if feeds.contains(.cpu) { sampleCPU(now: clock.now()) }
        if feeds.contains(.memory) { sampleMemory(now: clock.now()) }
        if feeds.contains(.network) { sampleNetwork(now: clock.now()) }
        if feeds.contains(.diskIO) { sampleDiskIO(now: clock.now()) }
        if feeds.contains(.gpu) {
            markRead(.gpu, now: clock.now())
            gpu = sources.gpu?.readGPU() ?? .unavailable(String(localized: "No GPU source", bundle: .sightglass))
            if gpuPowerViewers > 0, let power = sources.gpuPower {
                gpu.powerWatts = power.readGPUPower()
            } else {
                gpu.powerWatts = .unavailable(sources.gpuPower == nil ? "No GPU power source" : GPUVitals.powerNotRead)
            }
        }
        if feeds.contains(.processes) { sampleProcesses(now: clock.now()) }
        if feeds.contains(.sensors) { sampleSensors(now: clock.now()) }
        if feeds.contains(.battery) { markRead(.battery, now: clock.now()); battery = sources.battery?.readBattery() ?? .unavailable(String(localized: "No battery source", bundle: .sightglass)) }
        if feeds.contains(.diskSpace) { sampleSlow(now: clock.now()) }
        if !feeds.isDisjoint(with: Feed.vitals) {
            var resolution: [Feed: Double] = [:]
            for feed in [Feed.cpu, .memory, .network, .gpu, .diskIO, .sensors, .battery] {
                resolution[feed] = plan.interval(feed) ?? readInterval[feed] ?? 1
            }
            let gap = max(plan.fastest ?? 1, Feed.vitals.compactMap { readInterval[$0] }.max() ?? 1) * 5
            rings.record(now: now, wall: Date(), maxGap: gap, resolution: resolution, cpu: cpu, memory: memory, network: network, gpu: gpu,
                         diskRead: diskRead, diskWrite: diskWrite, battery: battery, thermal: thermal)
        }
        sequence += 1
        // On a chip not verified yet, private-source readings are marked as estimates (PRD 9).
        let snapshot = ChipVerification.mark(Snapshot(
            sequence: sequence, timestamp: Date(), machine: sources.machine,
            cpu: cpu, memory: memory, network: network, gpu: gpu,
            disk: DiskVitals(volumes: volumes, readBytesPerSecond: diskRead, writeBytesPerSecond: diskWrite),
            battery: battery, thermal: thermal, attribution: attribution, attributionSequence: attributionSequence,
            selfCost: selfCost, windows: windows))
        latest = snapshot
        return snapshot
    }

    private func sampleCPU(now: MonotonicTime) {
        if elapsed(.cpu, now: now).stale { previousTicks = nil }
        markRead(.cpu, now: now)
        guard let source = sources.cpu else { cpu = .unavailable(String(localized: "No CPU source", bundle: .sightglass)); return }
        do {
            let ticks = try source.readCoreTicks()
            var vitals = CPUCalculator.vitals(previous: previousTicks, current: ticks, kinds: source.coreKinds, load: source.loadAverage())
            if frequencyViewers > 0, let frequency = sources.clusterFrequency {
                let read = frequency.readFrequencies()
                vitals.performanceFrequencyHz = read.performance
                vitals.efficiencyFrequencyHz = read.efficiency
            } else {
                let reason = sources.clusterFrequency == nil ? "No frequency source" : "Read only while a view shows it"
                vitals.performanceFrequencyHz = .unavailable(reason)
                vitals.efficiencyFrequencyHz = .unavailable(reason)
            }
            cpu = vitals
            previousTicks = ticks
        } catch {
            cpu = .unavailable(Self.reason(error)); previousTicks = nil
        }
    }

    private func sampleMemory(now: MonotonicTime) {
        let (seconds, stale) = elapsed(.memory, now: now)
        if stale { previousMemory = nil }
        markRead(.memory, now: now)
        guard let source = sources.memory else {
            memory = .unavailable("No memory source", totalBytes: sources.machine.memoryBytes); return
        }
        do {
            let counters = try source.readMemory()
            memory = MemoryCalculator.vitals(current: counters, previous: previousMemory, elapsedSeconds: seconds)
            previousMemory = counters
        } catch {
            memory = .unavailable(Self.reason(error), totalBytes: sources.machine.memoryBytes); previousMemory = nil
        }
    }

    private func sampleNetwork(now: MonotonicTime) {
        let (seconds, stale) = elapsed(.network, now: now)
        if stale { previousInterfaces = nil }
        markRead(.network, now: now)
        guard let source = sources.network else { network = .unavailable(String(localized: "No network source", bundle: .sightglass)); return }
        do {
            let interfaces = try source.readInterfaces()
            network = NetworkCalculator.vitals(previous: previousInterfaces, current: interfaces, elapsedSeconds: seconds)
            if let details = (source as? any NetworkRouteSource)?.routeDetails() {
                network.router = details.router
                network.dnsServers = details.dns
            }
            if let tunnel = sources.tunnel {
                network.tunnel = tunnel.readTunnel()
                network.tunnelActive = network.tunnel.value?.active ?? false
            }
            previousInterfaces = interfaces
        } catch {
            network = .unavailable(Self.reason(error)); previousInterfaces = nil
        }
    }

    private func sampleDiskIO(now: MonotonicTime) {
        let (seconds, stale) = elapsed(.diskIO, now: now)
        if stale { previousDiskIO = nil }
        markRead(.diskIO, now: now)
        guard let source = sources.diskIO else {
            diskRead = .unavailable(String(localized: "No disk activity source", bundle: .sightglass)); diskWrite = diskRead; return
        }
        do {
            let io = try source.readDiskIO()
            (diskRead, diskWrite) = DiskIOCalculator.rates(previous: previousDiskIO, current: io, elapsedSeconds: seconds)
            previousDiskIO = io
        } catch {
            diskRead = .unavailable(Self.reason(error)); diskWrite = diskRead; previousDiskIO = nil
        }
    }

    private func sampleProcesses(now: MonotonicTime) {
        let stale = elapsed(.processes, now: now).stale
        markRead(.processes, now: now)
        guard let source = sources.processes else {
            attribution = nil
            return
        }
        if stale {
            aggregator.reset()
            processWindowTicks = nil; processWindowStart = nil
        }

        // Busy cores over the same window as the sweep, for the coverage figure.
        var busyCores: Reading<Double> = .unavailable(String(localized: "No CPU source", bundle: .sightglass))
        var window: (start: Date, end: Date)?
        if let cpuSource = sources.cpu, let ticks = try? cpuSource.readCoreTicks() {
            let readAt = Date()
            let shares = CPUCalculator.vitals(previous: processWindowTicks, current: ticks, kinds: cpuSource.coreKinds, load: [])
            busyCores = shares.total.map { $0 * Double(ticks.count) }
            window = processWindowStart.map { ($0, readAt) }
            processWindowTicks = ticks
            processWindowStart = readAt
        } else {
            // Without this read the kept baseline would be a window older than the rows': the
            // next sweep's busy cores would cover two windows and its rows one.
            processWindowTicks = nil; processWindowStart = nil
        }

        // Thread counts cost a call per process; while a view shows them they are refreshed
        // every third sweep (6 s), which is fresh enough for a count.
        processSweeps += 1
        // Thread counts are refreshed every third sweep while a view lists them. When threads
        // stop being wanted the counts go stale, so the first sweep after they are wanted
        // again reads every process (otherwise a panel showed a total of a few threads).
        let threads = plan.includeThreads || processViewActive
        if !threads { threadsRead = false }
        let sweep = source.sweep(includeThreads: threads && (processSweeps % 3 == 1 || !threadsRead))
        if threads { threadsRead = true }
        aggregator.processLimit = processListViewers > 0 ? OwnerAggregator.defaultProcessLimit : 0
        attribution = aggregator.aggregate(sweep: sweep, at: now, systemBusyCores: busyCores)
        attribution?.busyCores = busyCores
        attribution?.windowStart = window?.start
        attribution?.windowEnd = window?.end
        if let rows = attribution?.owners {
            attribution?.remainder = Remainder.compute(owners: rows, busyCores: busyCores, memoryUsed: memory.usedBytes,
                                                       systemPower: battery.systemPowerWatts)
        }
        if let attribution { owners.record(attribution, at: Date()) }
        attributionSequence += 1
    }

    private func sampleSensors(now: MonotonicTime) {
        let stale = elapsed(.sensors, now: now).stale
        markRead(.sensors, now: now)
        thermal = sources.thermal?.readThermal() ?? .unavailable(String(localized: "No thermal source", bundle: .sightglass))

        guard let source = sources.processes, let me = source.counters(for: sources.selfPid) else {
            selfCost = SelfCost(cpu: .unavailable(String(localized: "The monitor could not read its own process", bundle: .sightglass)),
                                footprintBytes: .unavailable(String(localized: "The monitor could not read its own process", bundle: .sightglass)),
                                energyWatts: .unavailable(String(localized: "The monitor could not read its own process", bundle: .sightglass)))
            previousSelf = nil
            return
        }
        var cost = SelfCost(cpu: .unavailable(CPUCalculator.waiting), footprintBytes: .measured(me.footprintBytes),
                            energyWatts: .unavailable(CPUCalculator.waiting))
        if let before = previousSelf, !stale, before.counters.key == me.key {
            let seconds = now.seconds(since: before.time)
            if let cpuRate = CounterRate.perSecond(previous: before.counters.cpuTimeNanoseconds, current: me.cpuTimeNanoseconds, elapsedSeconds: seconds) {
                cost.cpu = .measured(cpuRate / 1e9)
            }
            if let energy = CounterRate.perSecond(previous: before.counters.energyNanojoules, current: me.energyNanojoules, elapsedSeconds: seconds) {
                cost.energyWatts = .measured(energy / 1e9)
            }
        }
        selfCost = cost
        previousSelf = (me, now)
    }

    private var worktreesCheckedAt: MonotonicTime?

    private func sampleSlow(now: MonotonicTime) {
        markRead(.diskSpace, now: now)
        volumes = sources.diskSpace?.readVolumes() ?? []
        // Branch names are re-read every five minutes; re-probing every directory on each
        // slow tick was a fifth of the attribution cost.
        if worktreesCheckedAt.map({ now.seconds(since: $0) >= 300 }) ?? true {
            aggregator.invalidateWorktrees()
            worktreesCheckedAt = now
        }
    }

    private static func reason(_ error: any Error) -> String {
        (error as? SourceError)?.message ?? String(describing: error)
    }
}

/// Fixed-size storage behind `VitalsHistory`: one point per second of wall-clock time,
/// whatever the read rate. A read that covers several seconds fills them all, so a graph
/// keeps its time scale when the performance mode reads every 10 s; `resolution` records how
/// coarse each point is. Memory is fixed from the first point: an hour of every series.
struct HistoryRings: Sendable {
    typealias Ring = RingBuffer<Double?>
    private static func ring() -> Ring { Ring(capacity: VitalsHistory.capacity) }
    static let resolutionFeeds: [Feed] = [.cpu, .memory, .network, .gpu, .diskIO, .sensors, .battery]

    var times = RingBuffer<Date>(capacity: VitalsHistory.capacity)
    var cpuTotal = ring(), cpuUser = ring(), cpuSystem = ring()
    var cores: [Ring] = []
    var memory = ring(), swap = ring(), gpu = ring()
    var netDown = ring(), netUp = ring(), diskRead = ring(), diskWrite = ring()
    var power = ring(), temperature = ring()
    var resolution: [Feed: RingBuffer<Double>] = [:]
    /// The engine-clock time of the newest point on the one-second grid. The grid follows the
    /// monotonic clock, so setting the wall clock never stretches or folds the history.
    private(set) var gridTime: MonotonicTime?

    /// The next point starts a new grid: after a pause nothing is filled across the gap.
    mutating func breakGrid() { gridTime = nil }

    /// Adds one point per whole second since the last point, each with the newest values.
    /// A wait longer than `maxGap` is a gap, not a run of repeated values: one empty point
    /// marks it and the grid starts again.
    mutating func record(now: MonotonicTime, wall: Date, maxGap: Double, resolution steps: [Feed: Double], cpu: CPUVitals,
                         memory m: MemoryVitals, network: NetworkVitals, gpu g: GPUVitals, diskRead r: Reading<Double>,
                         diskWrite w: Reading<Double>, battery: BatteryVitals, thermal: ThermalVitals) {
        var count = 1
        if let grid = gridTime {
            let elapsed = now.seconds(since: grid)
            if elapsed < 0.5 { return }   // faster than the grid: the point already stands
            if elapsed > maxGap {
                appendGap(at: wall.addingTimeInterval(-1), coreCount: cpu.cores.count, steps: steps)
            } else {
                count = min(max(Int(elapsed.rounded()), 1), VitalsHistory.capacity)
            }
        }
        for i in stride(from: count - 1, through: 0, by: -1) {
            append(time: wall.addingTimeInterval(-Double(i)), steps: steps, cpu: cpu, memory: m, network: network, gpu: g,
                   diskRead: r, diskWrite: w, battery: battery, thermal: thermal)
        }
        gridTime = now
    }

    private mutating func appendGap(at time: Date, coreCount: Int, steps: [Feed: Double]) {
        times.append(time)
        for ring in [\HistoryRings.cpuTotal, \.cpuUser, \.cpuSystem, \.memory, \.swap, \.gpu, \.netDown, \.netUp,
                     \.diskRead, \.diskWrite, \.power, \.temperature] as [WritableKeyPath<HistoryRings, Ring>] {
            self[keyPath: ring].append(nil)
        }
        for i in cores.indices { cores[i].append(nil) }
        appendResolution(steps)
    }

    private mutating func appendResolution(_ steps: [Feed: Double]) {
        for feed in Self.resolutionFeeds {
            resolution[feed, default: RingBuffer<Double>(capacity: VitalsHistory.capacity)].append(steps[feed] ?? 1)
        }
    }

    private mutating func append(time: Date, steps: [Feed: Double], cpu: CPUVitals, memory m: MemoryVitals, network: NetworkVitals,
                                 gpu g: GPUVitals, diskRead r: Reading<Double>, diskWrite w: Reading<Double>,
                                 battery: BatteryVitals, thermal: ThermalVitals) {
        times.append(time)
        cpuTotal.append(cpu.total.value)
        cpuUser.append(cpu.user.value)
        cpuSystem.append(cpu.system.value)
        if cores.count != cpu.cores.count {
            cores = cpu.cores.map { _ in Self.ring() }
        }
        for (i, core) in cpu.cores.enumerated() { cores[i].append(core.usage.value) }
        memory.append(m.usedFraction.value)
        // Not `.map(Double.init)`: on a UInt64 that resolves to Double(bitPattern:).
        swap.append(m.swapUsedBytes.value.map { Double($0) })
        gpu.append(g.utilization.value)
        netDown.append(network.downBytesPerSecond.value)
        netUp.append(network.upBytesPerSecond.value)
        diskRead.append(r.value)
        diskWrite.append(w.value)
        power.append(battery.systemPowerWatts.value)
        temperature.append(thermal.cpuTemperatureCelsius.value)
        appendResolution(steps)
    }

    func history() -> VitalsHistory {
        var h = VitalsHistory()
        h.times = times.elements
        h.cpuTotal = cpuTotal.elements; h.cpuUser = cpuUser.elements; h.cpuSystem = cpuSystem.elements
        h.cores = cores.map(\.elements)
        h.memoryUsedFraction = memory.elements; h.swapUsedBytes = swap.elements; h.gpu = gpu.elements
        h.networkDown = netDown.elements; h.networkUp = netUp.elements
        h.diskRead = diskRead.elements; h.diskWrite = diskWrite.elements
        h.systemPowerWatts = power.elements; h.cpuTemperature = temperature.elements
        h.resolution = resolution.mapValues(\.elements)
        return h
    }
}

extension EngineSources {
    /// The real sources for this Mac.
    public static func system() -> EngineSources {
        let machine = MachineInfo.current()
        var sources = EngineSources(machine: machine)
        sources.cpu = SystemCPUSource()
        sources.memory = SystemMemorySource()
        sources.network = SystemNetworkSource()
        sources.gpu = SystemGPUSource()
        sources.diskSpace = SystemDiskSpaceSource()
        sources.diskIO = SystemDiskIOSource()
        sources.battery = SystemBatterySource()
        sources.thermal = SystemThermalSource(chip: machine.chip)
        // Through the optional privileged helper when it is installed; the same source without it.
        sources.processes = HelperProcessSource(base: SystemProcessSource())
        sources.clusterFrequency = SystemClusterFrequencySource()
        sources.gpuPower = SystemGPUPowerSource()
        return sources
    }
}
