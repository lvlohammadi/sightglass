import Foundation
import Observation
import SightglassEngine

/// Everything the menu bar items, panels and window read. Updated at most once per
/// engine tick, on the main actor.
@MainActor @Observable
final class AppModel {
    private(set) var snapshot: Snapshot?
    private(set) var history = VitalsHistory()
    private(set) var isPaused = false
    /// Owner order per list, kept stable so rows do not jump on every sample.
    private(set) var cpuOwners: [OwnerUsage] = []
    private(set) var memoryOwners: [OwnerUsage] = []
    private(set) var energyOwners: [OwnerUsage] = []
    private(set) var diskOwners: [OwnerUsage] = []
    /// Memory each owner held at the start of the growth window, for "+1.2 GB" deltas.
    private(set) var memoryGrowth: [OwnerID: Int64] = [:]
    private(set) var memoryGrowthMinutes: Int = 0

    let settings: AppSettings
    let sampler: Sampler

    /// How many panels and windows are showing per-process data right now.
    private var viewers = 0
    private var stream: Task<Void, Never>?
    private var rankings = (cpu: StableRanking<OwnerID>(), memory: StableRanking<OwnerID>(),
                            energy: StableRanking<OwnerID>(), disk: StableRanking<OwnerID>())
    private var memoryMarks: [(time: Date, memory: [OwnerID: UInt64])] = []
    private var rankedSequence: UInt64 = 0

    init(settings: AppSettings, sampler: Sampler) {
        self.settings = settings
        self.sampler = sampler
    }

    func start() {
        guard stream == nil else { return }
        let sampler = sampler
        var plan = SamplingPlan.default
        plan.vitalsInterval = settings.vitalsInterval
        stream = Task { [weak self] in
            await sampler.setPlan(plan)
            let snapshots = await sampler.snapshots()
            await sampler.start()
            for await snapshot in snapshots {
                guard let self else { return }
                await self.apply(snapshot)
            }
        }
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        Task { [sampler] in
            if paused { await sampler.pause() } else { await sampler.start() }
        }
    }

    /// A panel or window that shows per-process data opened or closed.
    func viewerAppeared() {
        viewers += 1
        if viewers == 1 {
            Task { [sampler] in
                await sampler.setProcessViewActive(true)
                let h = await sampler.history()
                await MainActor.run { self.history = h }
            }
        }
    }

    func viewerDisappeared() {
        viewers = max(0, viewers - 1)
        if viewers == 0 {
            Task { [sampler] in await sampler.setProcessViewActive(false) }
            // Drop the copy; the engine keeps its own ring buffers.
            history = VitalsHistory()
        }
    }

    var hasViewers: Bool { viewers > 0 }

    private func apply(_ snapshot: Snapshot) async {
        self.snapshot = snapshot
        // Owners change only when the process tier runs, every 2 to 5 s.
        if let attribution = snapshot.attribution, snapshot.attributionSequence != rankedSequence {
            rankedSequence = snapshot.attributionSequence
            rank(attribution)
        }
        if viewers > 0 {
            history = await sampler.history()
        }
    }

    private func rank(_ attribution: Attribution) {
        let owners = attribution.owners
        func ordered(_ sorted: [OwnerUsage], _ ranking: inout StableRanking<OwnerID>) -> [OwnerUsage] {
            let byID = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, $0) })
            return ranking.order(sorted.prefix(12).map(\.id)).compactMap { byID[$0] }
        }
        cpuOwners = ordered(owners, &rankings.cpu)
        memoryOwners = ordered(owners.sorted { $0.memoryBytes > $1.memoryBytes }, &rankings.memory)
        energyOwners = ordered(owners.sorted { ($0.energyWatts.value ?? 0) > ($1.energyWatts.value ?? 0) }, &rankings.energy)
        diskOwners = ordered(owners.sorted {
            ($0.diskReadBytesPerSecond.value ?? 0) + ($0.diskWriteBytesPerSecond.value ?? 0)
                > ($1.diskReadBytesPerSecond.value ?? 0) + ($1.diskWriteBytesPerSecond.value ?? 0)
        }, &rankings.disk)

        // Memory growth over the last ten minutes, from a mark taken once a minute.
        let now = Date()
        if memoryMarks.last.map({ now.timeIntervalSince($0.time) >= 60 }) ?? true {
            memoryMarks.append((now, Dictionary(uniqueKeysWithValues: owners.map { ($0.id, $0.memoryBytes) })))
            memoryMarks.removeAll { now.timeIntervalSince($0.time) > 660 }
        }
        if let oldest = memoryMarks.first, now.timeIntervalSince(oldest.time) >= 120 {
            memoryGrowthMinutes = Int(now.timeIntervalSince(oldest.time) / 60)
            memoryGrowth = Dictionary(uniqueKeysWithValues: owners.compactMap { owner in
                oldest.memory[owner.id].map { (owner.id, Int64(owner.memoryBytes) - Int64($0)) }
            })
        } else {
            memoryGrowth = [:]
            memoryGrowthMinutes = 0
        }
    }

    // MARK: Derived

    /// What the glyph says: a notice for a warning, critical for a critical condition.
    var health: Health {
        if isPaused { return .paused }
        guard let s = snapshot else { return .calm }
        if s.memory.pressure.value == .critical || s.thermal.pressure.value == .critical { return .critical }
        if s.memory.pressure.value == .warning || s.thermal.pressure.value == .serious { return .notice }
        return .calm
    }

    /// A one-line status for the overview panel's header.
    var statusLine: (text: String, tone: Chip.Style) {
        guard let s = snapshot else { return ("Starting…", .plain) }
        if isPaused { return ("Recording is paused", .plain) }
        if s.memory.pressure.value == .critical { return ("Memory pressure is critical", .crit) }
        if s.thermal.pressure.value == .critical { return ("The Mac is overheating", .crit) }
        if s.memory.pressure.value == .warning { return ("Memory pressure is high", .warn) }
        if s.thermal.pressure.value == .serious { return ("The Mac is slowing down to cool off", .warn) }
        return ("Everything looks normal", .ok)
    }
}
