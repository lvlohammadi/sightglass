import Foundation
import SightglassEngine

/// Settings for the recorder.
public struct RecorderConfiguration: Sendable {
    /// The engine's vitals interval in seconds; used as a sample's window when the previous
    /// sample is too far back to measure one.
    public var vitalsInterval: Double
    /// A silence longer than this (seconds of monotonic time) is recorded as a gap. It must stay
    /// above the engine's slowest cadence: with nothing on screen the Efficient mode reads every
    /// 10 s and lets each wake-up slip by a quarter (12.5 s), and a 5-second menu bar refresh
    /// wakes every 5 to 6.25 s. At 5 s every one of those samples was a "stalled" gap whose
    /// window was cut to `vitalsInterval`, so a quiet Mac recorded a tenth of its time.
    public var gapThreshold: Double
    /// A disagreement between the wall clock and the monotonic clock larger than this
    /// (seconds) is a clock change.
    public var clockChangeTolerance: Double
    /// Seconds of monotonic time between maintenance passes.
    public var maintenanceInterval: Double
    /// CPU share (0...1) a sample must reach to be marked as a spike...
    public var spikeLevel: Double
    /// ...and how far above the average of the previous minute it must be.
    public var spikeRise: Double
    /// Width of the store's finest owner bucket; usage samples are cut at these boundaries
    /// (see `UsageSample.split(atBucketsOf:)`).
    public var usageBucketMilliseconds: Int64 = TierLadder.owners.baseWidthMilliseconds

    /// Creates a configuration with defaults matching the engine's 1-second vitals tier.
    public init(vitalsInterval: Double = 1, gapThreshold: Double = 20, clockChangeTolerance: Double = 2,
                maintenanceInterval: Double = 60, spikeLevel: Double = 0.8, spikeRise: Double = 0.4) {
        self.vitalsInterval = vitalsInterval; self.gapThreshold = gapThreshold
        self.clockChangeTolerance = clockChangeTolerance; self.maintenanceInterval = maintenanceInterval
        self.spikeLevel = spikeLevel; self.spikeRise = spikeRise
    }
}

/// Feeds the engine's snapshots into a history writer.
///
/// - Places each sample on the wall-clock axis and measures its window on the monotonic clock.
/// - Records gaps instead of joining across them: the Mac asleep (the clock that counts
///   through sleep ran ahead of the one that does not), sampling stalled, recording paused,
///   or the app not running (time since the newest stored sample at the first snapshot).
/// - Detects wall-clock changes by comparing the wall clock with the monotonic clock. A jump
///   forward leaves a gap of instants that never happened; a jump back means the next
///   stretch of the axis is recorded a second time (sums stay exact; nothing is overwritten
///   or dropped). Both leave a clock-change marker.
/// - Leaves markers for thermal-state changes, app launches and CPU spikes.
public actor HistoryRecorder {
    private let writer: any HistoryWriting
    private let clock: any HistoryClock
    private let configuration: RecorderConfiguration
    private let maintenance: (@Sendable () async -> Void)?

    private var last: (wall: Date, continuous: UInt64, awake: UInt64)?
    private var started = false
    private var pausedAt: Date?
    /// True between `pause()` and `resume()`. `pausedAt` alone cannot say so: it stays set
    /// after `resume()` until the next snapshot writes the gap.
    private var paused = false
    private var lastAttribution: Attribution?
    private var lastAttributionSequence: UInt64 = 0
    private var knownOwners: Set<OwnerID>?
    private var lastThermal: ThermalPressure?
    private var recentCPU: [Double] = []
    private var lastSpike: UInt64?
    private var lastMaintenance: UInt64?

    /// Creates a recorder.
    /// - Parameter maintenance: called about every `maintenanceInterval` seconds, for example
    ///   `{ await store.maintain() }`.
    public init(writer: any HistoryWriting, clock: any HistoryClock = SystemHistoryClock(),
                configuration: RecorderConfiguration = RecorderConfiguration(),
                maintenance: (@Sendable () async -> Void)? = nil) {
        self.writer = writer; self.clock = clock; self.configuration = configuration; self.maintenance = maintenance
    }

    /// Records snapshots until the stream ends, then flushes.
    public func run(_ snapshots: AsyncStream<Snapshot>) async {
        for await snapshot in snapshots { await ingest(snapshot) }
        await stop()
    }

    /// Records a sampler's snapshots until the stream ends, with the engine's list of the busiest
    /// single processes switched on so per-process history is recorded too.
    public func record(from sampler: Sampler) async {
        await sampler.setProcessListActive(true)
        await run(await sampler.snapshots())
        await sampler.setProcessListActive(false)
    }

    /// Adds a marker from outside the snapshot stream, such as an alert that fired.
    public func mark(_ marker: Marker) async {
        await writer.addMarker(marker)
    }

    /// Stops recording until `resume()`; the stretch in between becomes a "paused" gap.
    public func pause() async {
        guard !paused else { return }
        paused = true
        // Paused again before a snapshot arrived: the gap still starts at the first pause.
        if pausedAt == nil { pausedAt = last?.wall ?? clock.wallNow() }
        await writer.flush()
    }

    /// Resumes after `pause()`.
    public func resume() {
        guard paused else { return }
        paused = false
        // The gap is written with the next snapshot, which also starts a fresh window.
        last = nil
    }

    /// Writes everything held in memory.
    public func stop() async {
        await writer.flush()
    }

    /// Records one snapshot taken just now.
    public func ingest(_ snapshot: Snapshot) async {
        if paused { return }   // paused and not yet resumed
        let wall = clock.wallNow()
        let continuous = clock.continuousNanoseconds()
        let awake = clock.awakeNanoseconds()
        let nominal = Int64(configuration.vitalsInterval * 1e9)
        var duration = nominal

        if let pausedAt {
            await writer.recordGap(Gap(start: pausedAt, end: wall.addingTimeInterval(-configuration.vitalsInterval), reason: .paused))
            self.pausedAt = nil
        } else if !started {
            if let newest = await writer.newestSampleTime(),
               wall.timeIntervalSince(newest) > configuration.gapThreshold {
                await writer.recordGap(Gap(start: newest, end: wall.addingTimeInterval(-configuration.vitalsInterval),
                                           reason: .notRunning))
            }
        } else if let last {
            duration = await measure(from: last, wall: wall, continuous: continuous, awake: awake, nominal: nominal)
        }
        started = true
        last = (wall, continuous, awake)

        await writer.record(SnapshotBridge.vitals(snapshot, time: wall, durationNanoseconds: duration))
        if let attribution = snapshot.attribution, isNewSweep(snapshot, attribution) {
            lastAttribution = attribution
            lastAttributionSequence = snapshot.attributionSequence
            if let usage = SnapshotBridge.usage(attribution, time: wall) {
                for part in usage.split(atBucketsOf: configuration.usageBucketMilliseconds) { await writer.record(part) }
            }
            await markLaunches(attribution, at: wall)
        }
        await markThermal(snapshot, at: wall)
        await markSpike(snapshot, at: wall, continuous: continuous)

        if let maintenance, continuous - (lastMaintenance ?? 0) >= UInt64(configuration.maintenanceInterval * 1e9) || lastMaintenance == nil {
            lastMaintenance = continuous
            await maintenance()
        }
    }

    /// True for an attribution from a sweep not recorded yet. The engine numbers its sweeps;
    /// a snapshot without a number (0) falls back to comparing the attribution itself.
    private func isNewSweep(_ snapshot: Snapshot, _ attribution: Attribution) -> Bool {
        if snapshot.attributionSequence != 0 { return snapshot.attributionSequence != lastAttributionSequence }
        return attribution != lastAttribution
    }

    /// The window of this sample, recording gaps and clock changes since the previous one.
    private func measure(from last: (wall: Date, continuous: UInt64, awake: UInt64), wall: Date,
                         continuous: UInt64, awake: UInt64, nominal: Int64) async -> Int64 {
        let real = Double(continuous &- last.continuous) / 1e9   // includes sleep
        let awakeSeconds = Double(awake &- last.awake) / 1e9
        let slept = real - awakeSeconds
        let jump = wall.timeIntervalSince(last.wall) - real
        var gapped = false

        if abs(jump) > configuration.clockChangeTolerance {
            await writer.addMarker(Marker(time: wall, kind: .clockChange, value: jump,
                                          detail: jump > 0 ? "Clock set forward" : "Clock set back"))
            if jump > 0 {
                // These instants never happened.
                await writer.recordGap(Gap(start: last.wall.addingTimeInterval(real), end: wall, reason: .clockChange))
            }
        }
        let silenceEnd = wall.addingTimeInterval(-configuration.vitalsInterval)
        let silenceStart = last.wall
        if slept > 1 {
            gapped = true
            if silenceEnd > silenceStart { await writer.recordGap(Gap(start: silenceStart, end: silenceEnd, reason: .sleep)) }
        } else if awakeSeconds > configuration.gapThreshold {
            gapped = true
            if silenceEnd > silenceStart { await writer.recordGap(Gap(start: silenceStart, end: silenceEnd, reason: .stalled)) }
        }
        guard !gapped else { return nominal }
        let measured = Int64(awake &- last.awake)
        return measured > 0 ? measured : nominal
    }

    private func markLaunches(_ attribution: Attribution, at time: Date) async {
        let current = Set(attribution.owners.map(\.owner.id))
        defer { knownOwners = current }
        guard let known = knownOwners else { return }
        for usage in attribution.owners where usage.owner.id.kind == .app && !known.contains(usage.owner.id) {
            await writer.addMarker(Marker(time: time, kind: .launch, owner: usage.owner, detail: "\(usage.owner.name) started"))
        }
    }

    private func markThermal(_ snapshot: Snapshot, at time: Date) async {
        guard let pressure = snapshot.thermal.pressure.value else { return }
        defer { lastThermal = pressure }
        guard let previous = lastThermal, previous != pressure else { return }
        let level: Double = switch pressure { case .nominal: 0; case .fair: 1; case .serious: 2; case .critical: 3 }
        await writer.addMarker(Marker(time: time, kind: .thermalChange, series: SeriesDescriptor.thermalPressure.key,
                                      value: level, detail: "Thermal state \(pressure.rawValue)"))
    }

    private func markSpike(_ snapshot: Snapshot, at time: Date, continuous: UInt64) async {
        guard let share = snapshot.cpu.total.value else { return }
        defer {
            recentCPU.append(share)
            if recentCPU.count > 60 { recentCPU.removeFirst(recentCPU.count - 60) }
        }
        guard recentCPU.count >= 10 else { return }
        let average = recentCPU.reduce(0, +) / Double(recentCPU.count)
        let quiet = lastSpike.map { continuous &- $0 >= 60_000_000_000 } ?? true
        guard share >= configuration.spikeLevel, share - average >= configuration.spikeRise, quiet else { return }
        lastSpike = continuous
        await writer.addMarker(Marker(time: time, kind: .spike, series: SeriesDescriptor.cpuTotal.key, value: share,
                                      detail: "CPU rose to \(Int((share * 100).rounded()))%"))
    }
}
