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
    /// The process whose cost is reported as the monitor's own.
    public var selfPid: Int32

    public init(machine: MachineInfo) {
        self.machine = machine
        self.selfPid = getpid()
    }
}

/// Reads the sources on their tiers, off the main thread, and publishes one
/// coalesced snapshot per tick.
public actor Sampler: HistoryReading {
    private let sources: EngineSources
    private let clock: any EngineClock
    private var plan: SamplingPlan

    private var sequence: UInt64 = 0
    private var last = SamplingPlan.TierTimes()
    private var processViewActive = false
    private var historyActive = true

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

    // Latest value of every tier.
    private var cpu = CPUVitals.unavailable("Not read yet")
    private var memory: MemoryVitals
    private var network = NetworkVitals.unavailable("Not read yet")
    private var gpu = GPUVitals.unavailable("Not read yet")
    private var volumes: [VolumeSpace] = []
    private var diskRead: Reading<Double> = .unavailable("Not read yet")
    private var diskWrite: Reading<Double> = .unavailable("Not read yet")
    private var battery = BatteryVitals.unavailable("Not read yet")
    private var thermal = ThermalVitals.unavailable("Not read yet")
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
    }

    // MARK: Control

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let delay = await self.tick()
                try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(delay * 0.1))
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
        last = SamplingPlan.TierTimes()
    }

    public func setPlan(_ plan: SamplingPlan) { self.plan = plan }

    /// Tells the engine a view is showing per-process data, so it sweeps more often.
    public func setProcessViewActive(_ active: Bool) { processViewActive = active }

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

    /// Samples whatever is due, publishes, and returns the seconds until the next tick.
    private func tick() -> Double {
        let now = clock.now()
        let due = plan.due(now: now, last: last, processViewActive: processViewActive)
        if !due.isEmpty {
            let snapshot = sample(due, now: now)
            for continuation in subscribers.values { continuation.yield(snapshot) }
        }
        guard let deadline = plan.nextDeadline(last: last, processViewActive: processViewActive) else { return 0.01 }
        return min(max(deadline.seconds(since: clock.now()), 0.01), plan.vitalsInterval)
    }

    /// Takes one sample of the given tiers right now. Used by the command-line tool and tests.
    @discardableResult
    public func sampleOnce(_ tiers: SamplingPlan.TierSet = .all) -> Snapshot {
        sample(tiers, now: clock.now())
    }

    private func sample(_ tiers: SamplingPlan.TierSet, now: MonotonicTime) -> Snapshot {
        if tiers.contains(.vitals) { sampleVitals(now: now) }
        if tiers.contains(.processes) { sampleProcesses(now: now) }
        if tiers.contains(.sensors) { sampleSensors(now: now) }
        if tiers.contains(.slow) { sampleSlow(now: now) }
        if tiers.contains(.vitals) { rings.append(time: Date(), cpu: cpu, memory: memory, network: network, gpu: gpu,
                                                  diskRead: diskRead, diskWrite: diskWrite,
                                                  battery: battery, thermal: thermal) }
        sequence += 1
        let snapshot = Snapshot(
            sequence: sequence, timestamp: Date(), machine: sources.machine,
            cpu: cpu, memory: memory, network: network, gpu: gpu,
            disk: DiskVitals(volumes: volumes, readBytesPerSecond: diskRead, writeBytesPerSecond: diskWrite),
            battery: battery, thermal: thermal, attribution: attribution, attributionSequence: attributionSequence,
            selfCost: selfCost)
        latest = snapshot
        return snapshot
    }

    private func sampleVitals(now: MonotonicTime) {
        let elapsed = last.vitals.map { now.seconds(since: $0) }
        // After a stall the old baseline would average over the gap; start a new window instead.
        let stale = (elapsed ?? 0) > plan.vitalsInterval * 5
        if stale {
            previousTicks = nil; previousInterfaces = nil; previousMemory = nil; previousDiskIO = nil
        }
        let seconds = elapsed ?? 0
        last.vitals = now

        if let source = sources.cpu {
            do {
                let ticks = try source.readCoreTicks()
                var vitals = CPUCalculator.vitals(previous: previousTicks, current: ticks, kinds: source.coreKinds, load: source.loadAverage())
                vitals.performanceFrequencyHz = cpu.performanceFrequencyHz
                vitals.efficiencyFrequencyHz = cpu.efficiencyFrequencyHz
                cpu = vitals
                previousTicks = ticks
            } catch {
                cpu = .unavailable(Self.reason(error)); previousTicks = nil
            }
        } else {
            cpu = .unavailable("No CPU source")
        }

        if let source = sources.memory {
            do {
                let counters = try source.readMemory()
                memory = MemoryCalculator.vitals(current: counters, previous: previousMemory, elapsedSeconds: seconds)
                previousMemory = counters
            } catch {
                memory = .unavailable(Self.reason(error), totalBytes: sources.machine.memoryBytes); previousMemory = nil
            }
        } else {
            memory = .unavailable("No memory source", totalBytes: sources.machine.memoryBytes)
        }

        if let source = sources.network {
            do {
                let interfaces = try source.readInterfaces()
                network = NetworkCalculator.vitals(previous: previousInterfaces, current: interfaces, elapsedSeconds: seconds)
                if let details = (source as? SystemNetworkSource)?.routeDetails() {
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
        } else {
            network = .unavailable("No network source")
        }

        if let source = sources.diskIO {
            do {
                let io = try source.readDiskIO()
                (diskRead, diskWrite) = DiskIOCalculator.rates(previous: previousDiskIO, current: io, elapsedSeconds: seconds)
                previousDiskIO = io
            } catch {
                diskRead = .unavailable(Self.reason(error)); diskWrite = diskRead; previousDiskIO = nil
            }
        } else {
            diskRead = .unavailable("No disk activity source"); diskWrite = diskRead
        }

        gpu = sources.gpu?.readGPU() ?? .unavailable("No GPU source")
    }

    private func sampleProcesses(now: MonotonicTime) {
        guard let source = sources.processes else {
            attribution = nil
            last.processes = now
            return
        }
        if let before = last.processes,
           now.seconds(since: before) > plan.processInterval(viewActive: processViewActive) * 5 {
            aggregator.reset()
            processWindowTicks = nil; processWindowStart = nil
        }
        last.processes = now

        // Busy cores over the same window as the sweep, for the coverage figure.
        var busyCores: Reading<Double> = .unavailable("No CPU source")
        var window: (start: Date, end: Date)?
        if let cpuSource = sources.cpu, let ticks = try? cpuSource.readCoreTicks() {
            let readAt = Date()
            let shares = CPUCalculator.vitals(previous: processWindowTicks, current: ticks, kinds: cpuSource.coreKinds, load: [])
            busyCores = shares.total.map { $0 * Double(ticks.count) }
            window = processWindowStart.map { ($0, readAt) }
            processWindowTicks = ticks
            processWindowStart = readAt
        }

        // Thread counts cost a call per process; while a view shows them they are refreshed
        // every third sweep (6 s), which is fresh enough for a count.
        processSweeps += 1
        let sweep = source.sweep(includeThreads: processViewActive && (processSweeps % 3 == 1 || !threadsRead))
        if processViewActive { threadsRead = true }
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
        let stale = last.sensors.map { now.seconds(since: $0) > plan.sensorInterval(viewActive: processViewActive) * 5 } ?? false
        last.sensors = now
        thermal = sources.thermal?.readThermal() ?? .unavailable("No thermal source")
        battery = sources.battery?.readBattery() ?? .unavailable("No battery source")

        guard let source = sources.processes, let me = source.counters(for: sources.selfPid) else {
            selfCost = SelfCost(cpu: .unavailable("The monitor could not read its own process"),
                                footprintBytes: .unavailable("The monitor could not read its own process"),
                                energyWatts: .unavailable("The monitor could not read its own process"))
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
        last.slow = now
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

/// Fixed-size storage behind `VitalsHistory`.
struct HistoryRings: Sendable {
    typealias Ring = RingBuffer<Double?>
    private static func ring() -> Ring { Ring(capacity: VitalsHistory.capacity) }

    var times = RingBuffer<Date>(capacity: VitalsHistory.capacity)
    var cpuTotal = ring(), cpuUser = ring(), cpuSystem = ring()
    var cores: [Ring] = []
    var memory = ring(), swap = ring(), gpu = ring()
    var netDown = ring(), netUp = ring(), diskRead = ring(), diskWrite = ring()
    var power = ring(), temperature = ring()

    mutating func append(time: Date, cpu: CPUVitals, memory m: MemoryVitals, network: NetworkVitals, gpu g: GPUVitals,
                         diskRead r: Reading<Double>, diskWrite w: Reading<Double>,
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
        sources.processes = SystemProcessSource()
        return sources
    }
}
