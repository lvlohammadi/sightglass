import Foundation
import Observation
import SightglassAI
import SightglassDeveloper
import SightglassPackages
import SightglassEngine
import SightglassNetwork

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
    /// Per-owner history for the panel that asked for it (CPU, 1 h), refreshed on each sweep.
    private(set) var ownerWindow: HistoryWindow?
    @ObservationIgnored private var ownerWindowRequest: (resource: HistoryResource, length: TimeInterval)?
    /// Memory each owner held at the start of the growth window, for "+1.2 GB" deltas.
    private(set) var memoryGrowth: [OwnerID: Int64] = [:]
    private(set) var memoryGrowthMinutes: Int = 0
    /// The main window is open and not minimised.
    var windowShowing = false
    /// The Mac runs on battery, from the last battery reading. Changes only when it flips.
    private(set) var onBattery = false
    /// The plan the engine runs on, from `PerformanceController`.
    private(set) var plan: SamplingPlan?

    let settings: AppSettings
    let sampler: Sampler
    /// This Mac, fixed for the app's life (read once, not from each snapshot).
    let machine = MachineInfo.current()

    /// Module stores, created on first use so a menu-bar-only app builds none of them.
    @ObservationIgnored private lazy var stores = DemoMode.isOn ? DemoMode.stores() : ModuleStores()
    /// Recorded history on disk. (`history` is the engine's in-memory hour of vitals.)
    var historyStore: RecordedHistoryStore { stores.historyStore }
    var developer: ModuleStore<DeveloperSnapshot> { stores.developer }
    var packages: ModuleStore<PackagesInventory> { stores.packages }
    var network: ModuleStore<NetworkSample> { stores.network }
    var ai: ModuleStore<AISnapshot> { stores.ai }
    var insights: InsightsStore { stores.insights }

    /// How many panels and windows are showing per-process data right now.
    private var viewers = 0
    private var stream: Task<Void, Never>?
    /// Band floors in each list's own unit: cores, bytes, watts, bytes per second.
    private var rankings = (cpu: BandedRanking<OwnerID>(floor: 0.02), memory: BandedRanking<OwnerID>(floor: 50e6),
                            energy: BandedRanking<OwnerID>(floor: 0.1), disk: BandedRanking<OwnerID>(floor: 50e3))
    private var memoryMarks: [(time: Date, memory: [OwnerID: UInt64])] = []
    private var rankedSequence: UInt64 = 0

    init(settings: AppSettings, sampler: Sampler) {
        self.settings = settings
        self.sampler = sampler
    }

    /// Whether `start()` has run.
    var isStarted: Bool { stream != nil }

    func start() {
        guard stream == nil else { return }
        let sampler = sampler
        let plan = plan
        stream = Task { [weak self] in
            if let plan { await sampler.setPlan(plan) }
            // Demo frequency costs nothing to read, and renders draw views that never appear on
            // screen to ask for it: under --demo it is always on.
            if DemoMode.isOn { await sampler.setFrequencyActive(true) }
            let snapshots = await sampler.snapshots()
            await sampler.start()
            for await snapshot in snapshots {
                guard let self else { return }
                await self.apply(snapshot)
            }
        }
    }

    /// Runs the engine on a new plan (`PerformanceController` decides it).
    func apply(plan: SamplingPlan) {
        self.plan = plan
        Task { [sampler] in await sampler.setPlan(plan) }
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
                let h = await sampler.history()
                await MainActor.run { self.history = h }
            }
        }
    }

    func viewerDisappeared() {
        viewers = max(0, viewers - 1)
        if viewers == 0 {
            // Drop the copy; the engine keeps its own ring buffers.
            history = VitalsHistory()
        }
    }

    var hasViewers: Bool { viewers > 0 }

    /// A panel shows per-owner history for `length` seconds; nil stops the queries.
    func requestOwnerWindow(_ resource: HistoryResource?, length: TimeInterval = 3_600) {
        ownerWindowRequest = resource.map { ($0, length) }
        if resource == nil { ownerWindow = nil } else { refreshOwnerWindow() }
    }

    private func refreshOwnerWindow() {
        guard let request = ownerWindowRequest else { return }
        let source: any HistoryReading = sampler
        Task { [weak self] in
            let window = await source.ownerWindow(request.resource, length: request.length, end: Date(), buckets: 180)
            await MainActor.run { self?.ownerWindow = window }
        }
    }

    private func apply(_ snapshot: Snapshot) async {
        var snapshot = snapshot
        // Per-app network from the network monitor, while a view reads it (`OwnerNetwork`).
        if var attribution = snapshot.attribution {
            attribution.owners = OwnerNetwork.merge(attribution.owners, sample: OwnerNetworkFeed.shared.latest, privacy: OwnerNetworkFeed.shared.privacy)
            snapshot.attribution = attribution
        }
        self.snapshot = snapshot
        if let ac = snapshot.battery.isOnACPower.value, snapshot.battery.isPresent, onBattery == ac { onBattery = !ac }
        // Owners change only when the process tier runs, every 2 to 5 s.
        if let attribution = snapshot.attribution, snapshot.attributionSequence != rankedSequence {
            rankedSequence = snapshot.attributionSequence
            rank(attribution)
            refreshOwnerWindow()
        } else if snapshot.attribution == nil, !cpuOwners.isEmpty {
            // After a pause or a stall the engine starts a new window: old rows are not current.
            cpuOwners = []; memoryOwners = []; energyOwners = []; diskOwners = []
        }
        if viewers > 0 {
            history = await sampler.history()
        }
    }

    private func rank(_ attribution: Attribution) {
        let owners = attribution.owners
        /// Ranks by the figure the list shows; the 16 largest are kept.
        func ordered(_ value: (OwnerUsage) -> Double, _ ranking: inout BandedRanking<OwnerID>) -> [OwnerUsage] {
            let top = owners.sorted { value($0) > value($1) }.prefix(16)
            let byID = Dictionary(uniqueKeysWithValues: top.map { ($0.id, $0) })
            return ranking.order(top.map { ($0.id, value($0)) }).compactMap { byID[$0] }
        }
        cpuOwners = ordered({ $0.cpu.value ?? 0 }, &rankings.cpu)
        memoryOwners = ordered({ Double($0.memoryBytes) }, &rankings.memory)
        energyOwners = ordered({ $0.energyWatts.value ?? 0 }, &rankings.energy)
        diskOwners = ordered({ ($0.diskReadBytesPerSecond.value ?? 0) + ($0.diskWriteBytesPerSecond.value ?? 0) }, &rankings.disk)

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

extension EngineSources {
    /// This Mac's sources plus the network module's tunnel decision.
    static func withNetwork() -> EngineSources {
        var sources = EngineSources.system()
        sources.tunnel = SystemTunnelSource()
        return sources
    }
}
