import AppKit
import os
import Foundation
import Synchronization
import Observation
import SightglassAI
import SightglassDeveloper
import SightglassEngine
import SightglassHistory
import SightglassInsights
import SightglassNetwork
import SightglassPackages

/// Where a store's data stands. Views show each state as it is: a stale value with its time,
/// an unavailable one with its reason, never a blank pretending to be data.
enum StoreState: Equatable, Sendable {
    /// Nothing asked for it yet.
    case idle
    /// The first read is under way.
    case loading
    case ready
    /// The value is from `since` and is no longer being refreshed (no view shows it).
    case stale(since: Date)
    case unavailable(reason: String)
}

/// One module's data for the views. A view calls `activate()` when it appears and
/// `deactivate()` when it goes away; the store reads only while at least one view is active,
/// at `interval`, so nothing is polled that nobody looks at.
@MainActor @Observable
final class ModuleStore<Value: Sendable> {
    private(set) var value: Value?
    private(set) var state: StoreState = .idle
    private(set) var updatedAt: Date?
    /// How many views show this store now.
    private(set) var viewers = 0

    @ObservationIgnored let interval: Duration
    @ObservationIgnored private let fetch: @Sendable () async throws -> Value
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// Set by `seed`: the value is fixed and reads no longer replace it.
    @ObservationIgnored private var seeded = false

    init(interval: Duration, fetch: @escaping @Sendable () async throws -> Value) {
        self.interval = interval
        self.fetch = fetch
    }

    func activate() {
        viewers += 1
        // A seeded or simulated store keeps what it holds; nothing reads.
        guard viewers == 1, loop == nil, !seeded else { return }
        if value == nil { state = .loading }
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let interval = self?.interval else { return }
                try? await Task.sleep(for: interval, tolerance: interval / 5)
            }
        }
    }

    func deactivate() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        loop?.cancel()
        loop = nil
        if !seeded, let updatedAt, case .ready = state { state = .stale(since: updatedAt) }
    }

    /// Holds the store in `state` for review renders of the stale and failed panels: reads no
    /// longer replace it, and a failed store has no value. Only `--render` uses it.
    func simulate(_ state: StoreState) {
        seeded = true
        if case .unavailable = state { value = nil }
        self.state = state
    }

    /// `simulate` as a value, so stores of different value types can be held in one list.
    var simulateHook: (StoreState) -> Void { { [weak self] in self?.simulate($0) } }

    /// Fills the store with a fixed value that later reads never replace. Only `--render` uses
    /// it, so the images draw fixture data instead of this Mac's folders.
    func seed(_ fixed: Value) {
        seeded = true
        value = fixed
        updatedAt = Date()
        state = .ready
    }

    /// Reads once now, whether or not a view is active (on demand).
    func refresh() async {
        guard !seeded else { return }
        do {
            let fresh = try await fetch()
            value = fresh
            updatedAt = Date()
            state = viewers > 0 || loop != nil ? .ready : .stale(since: Date())
        } catch {
            if case .unavailable = state {} else { Log.stores.error("A module store could not refresh: \(String(describing: error), privacy: .private)") }
            state = .unavailable(reason: (error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }
}

/// Package inventory: shared caches and installed toolchains. Dependency folders are scanned
/// only on request (`PackagesScanner.dependencies`), never on a timer.
struct PackagesInventory: Sendable {
    var caches: [SharedCache]
    var toolchains: [Toolchain]
    var runningJobs: [RunningJob]
}

/// Recorded history on disk (the SQLite store), for the timeline, insights and `why`.
@MainActor @Observable
final class RecordedHistoryStore {
    private(set) var state: StoreState = .idle
    /// Read access for queries; nil until the store is open.
    private(set) var reader: (any HistoryQuerying)?
    /// What the recorder keeps in each performance mode (ARCHITECTURE.md, "Performance modes").
    static let recordedSeries: [PerformanceMode: [String]] = [
        .efficient: ["vitals every 10 s (menu bar values at its refresh)", "disk space every 2 min", "connectivity every 10 s",
                     "fans and system power every 30 s", "owners every 30 s"],
        .balanced: ["vitals every 2 s", "disk space every 1 min", "connectivity every 2 s", "fans and system power every 10 s",
                    "owners every 10 s"],
        .detailed: ["vitals every second", "disk space every 30 s", "connectivity every second", "fans and system power every 5 s",
                    "owners every 5 s"],
    ]

    /// Reads `reader` instead of the store on disk (`--demo`).
    func use(_ reader: any HistoryQuerying) {
        self.reader = reader
        state = .ready
    }

    func open(configuration: HistoryConfiguration = HistoryConfiguration()) {
        guard reader == nil else { return }
        state = .loading
        do {
            reader = try HistoryReader(configuration: configuration)
            state = .ready
        } catch {
            Log.history.error("History could not be read: \(String(describing: error), privacy: .private)")
            state = .unavailable(reason: String(describing: error))
        }
    }

    func activate() { open() }
    func deactivate() {}

    @ObservationIgnored private var recording: Task<Void, Never>?
    @ObservationIgnored private var recorder: HistoryRecorder?
    @ObservationIgnored private var recorderLock: RecorderLock?

    /// Records every snapshot the sampler publishes into the SQLite store, until `stopRecording`.
    /// What a snapshot carries, and so what is recorded and how finely, follows the
    /// performance mode (`recordedSeries`).
    func startRecording(from sampler: Sampler, configuration: HistoryConfiguration = HistoryConfiguration()) {
        guard recording == nil else { return }
        // A copy from before the recorder lock (0.1.0 pre-releases) records the same file without
        // taking the lock; two writers corrupt it, so this copy only reads and says why.
        if let older = PreLockRecorder.running(RecordingApps.current(), ownPid: getpid()) {
            Log.history.notice("\(older, privacy: .public) is recording without the recorder lock; this copy only reads the history")
            state = .unavailable(reason: String(localized: "\(older) is also running and records the same history in an older way. Quit it to record here."))
            return
        }
        // One recorder per database: another copy of the app (another bundle identifier, so its own
        // single-instance lock) may already be recording this file. Then this copy only reads.
        guard let lock = RecorderLock.claim(database: configuration.fileURL) else {
            let holder = RecorderLock.holder(database: configuration.fileURL).map { " (process \($0))" } ?? ""
            Log.history.notice("Another Sightglass is recording this history\(holder, privacy: .public); this copy only reads it")
            return
        }
        recorderLock = lock
        let store: HistoryStore
        do { store = try HistoryStore(configuration: configuration) } catch {
            recorderLock = nil
            Log.history.error("History could not be opened for recording: \(String(describing: error), privacy: .private)")
            state = .unavailable(reason: "History could not be opened: \(error)")
            return
        }
        let recorder = HistoryRecorder(writer: store, maintenance: { _ = await store.maintain() })
        self.recorder = recorder
        self.writer = store
        recording = Task(priority: .utility) {
            // Once per file: rows a pre-lock copy left without an owner cannot be read or restored.
            if let removed = try? await store.repairOrphans(), removed > 0 {
                Log.history.notice("Removed \(removed) history rows that had lost their owner (two copies recorded one file)")
            }
            await recorder.record(from: sampler)   // also records the busiest single processes
        }
    }

    @ObservationIgnored private var writer: HistoryStore?

    /// The open store, for usage samples from outside the engine's snapshots (per-app network
    /// traffic); nil while not recording.
    var usageWriter: HistoryStore? { writer }

    /// The running recorder, for flushing at quit without the main actor.
    var activeRecorder: HistoryRecorder? { recorder }

    /// Writes a marker (an alert that fired) into the recorded history; nothing when not recording.
    func addMarker(_ marker: Marker) async { await recorder?.mark(marker) }

    func pauseRecording() async { await recorder?.pause() }
    func resumeRecording() async { await recorder?.resume() }

    func stopRecording() async {
        recording?.cancel()
        recording = nil
        await recorder?.stop()
        recorderLock = nil
    }
}

/// Insights evaluated on a slow cadence while a view shows them, and on demand.
@MainActor @Observable
final class InsightsStore {
    let findings: ModuleStore<InsightsReport>

    /// `holdings` gives the disk sizes the modules last measured, for the idle-cost rule.
    init(history: RecordedHistoryStore, holdings: @escaping @MainActor () -> [DiskHolding] = { [] }) {
        findings = ModuleStore(interval: .seconds(300)) { @MainActor in
            history.open()
            guard let reader = history.reader else { throw StoreError.unavailable("No recorded history yet") }
            return try await InsightsEngine(history: reader, diskHoldings: holdings()).evaluate(.allFindings, at: Date())
        }
    }

    var report: InsightsReport? { findings.value }
    var state: StoreState { findings.state }
    func activate() { findings.activate() }
    func deactivate() { findings.deactivate() }
}

struct StoreError: LocalizedError {
    var message: String
    static func unavailable(_ message: String) -> StoreError { StoreError(message: message) }
    var errorDescription: String? { message }
}

/// Every module store the app's views bind to. Built once, on the main actor.
@MainActor
final class ModuleStores {
    let historyStore = RecordedHistoryStore()
    let developer: ModuleStore<DeveloperSnapshot>
    let packages: ModuleStore<PackagesInventory>
    let network: ModuleStore<NetworkSample>
    let ai: ModuleStore<AISnapshot>
    let insights: InsightsStore

    /// Stores over given fetchers (`--demo`).
    init(developer: ModuleStore<DeveloperSnapshot>, packages: ModuleStore<PackagesInventory>, network: ModuleStore<NetworkSample>,
         ai: ModuleStore<AISnapshot>, history: (any HistoryQuerying)?) {
        self.developer = developer
        self.packages = packages
        self.network = network
        self.ai = ai
        if let history { historyStore.use(history) }
        insights = InsightsStore(history: historyStore)
    }

    init() {
        // Each monitor is built on its store's first read, not here: the history recorder
        // creates these stores at launch, and the network monitor opens the per-connection
        // statistics feed as soon as it exists (it ran in every state, costing more the
        // busier the network was).
        let developerMonitor = LazyBox { DeveloperMonitor(configuration: DeveloperConfiguration(folders: ScanFolders.paths())) }
        developer = ModuleStore(interval: .seconds(2)) {
            // The scan folders are read on every poll, so a change in Settings applies at once.
            let monitor = developerMonitor.value
            await monitor.setFolders(ScanFolders.paths())
            return await monitor.poll()
        }
        let scanner = LazyBox { PackagesScanner() }
        packages = ModuleStore(interval: .seconds(600)) {
            let scanner = scanner.value
            async let caches = scanner.caches(measure: true)
            async let toolchains = scanner.toolchains(measure: true)
            return PackagesInventory(caches: await caches.caches, toolchains: await toolchains.toolchains,
                                     runningJobs: await scanner.runningJobs())
        }
        // The optional helper adds other accounts' bytes; without it this is the plain monitor.
        let networkMonitor = LazyBox {
            NetworkMonitor(otherAccounts: HelperNetworkSource(),
                           owners: EngineOwnerLookup(source: HelperProcessSource(base: SystemProcessSource())))
        }
        network = ModuleStore(interval: .seconds(1)) { await networkMonitor.value.sample() }
        let aiMonitor = LazyBox { AIMonitor() }
        ai = ModuleStore(interval: .seconds(5)) { await aiMonitor.value.poll() }
        let developerStore = developer
        insights = InsightsStore(history: historyStore) { DiskHoldingsFeed.holdings(developerStore.value) }
    }
}

/// A value made on first use, once, from any thread.
final class LazyBox<Value: Sendable>: Sendable {
    private let make: @Sendable () -> Value
    private let stored = Mutex<Value?>(nil)
    init(_ make: @escaping @Sendable () -> Value) { self.make = make }
    var value: Value { stored.withLock { v in if let v { return v }; let made = make(); v = made; return made } }
    /// Whether it has been made (tests).
    var isMade: Bool { stored.withLock { $0 != nil } }
}

/// A running copy of Sightglass, as `PreLockRecorder` needs it.
struct RecordingApp: Equatable {
    var bundleIdentifier: String
    var version: String
    var pid: Int32
}

enum RecordingApps {
    static func current() -> [RecordingApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier, id.hasPrefix(HistoryConfiguration.appBundleIdentifier),
                  let url = app.bundleURL, let version = Bundle(url: url)?.infoDictionary?["CFBundleShortVersionString"] as? String
            else { return nil }
            return RecordingApp(bundleIdentifier: id, version: version, pid: app.processIdentifier)
        }
    }
}

/// Copies older than 1.0.0 record the shared history without `RecorderLock`.
enum PreLockRecorder {
    /// "Sightglass 0.1.0 (pid 123)" for another running copy that predates the lock, or nil.
    static func running(_ apps: [RecordingApp], ownPid: Int32) -> String? {
        apps.first { $0.pid != ownPid && predatesLock($0.version) }.map { "Sightglass \($0.version) (pid \($0.pid))" }
    }

    static func predatesLock(_ version: String) -> Bool {
        let major = Int(version.split(separator: ".").first ?? "") ?? 0
        return major < 1
    }
}
