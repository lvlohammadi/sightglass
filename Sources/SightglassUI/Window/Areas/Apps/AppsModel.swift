import AppKit
import Foundation
import Observation
import SightglassEngine
import SightglassHistory
import SightglassInsights

/// Columns of the owner table.
enum AppsSort: String, CaseIterable, Sendable {
    case cpu = "CPU", memory = "Memory", energy = "Energy", disk = "Disk", name = "Name"
}

/// One row of the Apps table, every figure in its three-state form.
struct AppRow: Identifiable, Equatable {
    var id: String
    var owner: Owner?
    var name: String
    var kind: String
    var cpu: Shown
    var memory: Shown
    var energy: Shown
    var disk: Shown
    var network: Shown
    var gpu: Shown
    /// For sorting; nil sorts last.
    var cpuValue: Double?
    var memoryValue: Double?
    var energyValue: Double?
    var diskValue: Double?
}

/// Pure table arithmetic, tested without views.
enum AppsTable {
    static let gpuReason = String(localized: "Per-app GPU use is not available on this Mac; the total is the GPU's own figure")

    static func row(_ o: OwnerUsage) -> AppRow {
        let disk = o.diskReadBytesPerSecond.combined(with: o.diskWriteBytesPerSecond, +)
        return AppRow(id: "\(o.owner.id.kind.rawValue):\(o.owner.id.key)", owner: o.owner, name: o.owner.name, kind: o.kindDescription,
                      cpu: .from(o.cpu, unit: "%") { Format.cpuPercent($0) }, memory: .bytes(.measured(o.memoryBytes)),
                      energy: .watts(o.energyWatts), disk: .rate(disk), network: .rate(o.networkBytesPerSecond),
                      gpu: .dash(gpuReason), cpuValue: o.cpu.value, memoryValue: Double(o.memoryBytes),
                      energyValue: o.energyWatts.value, diskValue: disk.value)
    }

    /// Owner rows, filtered by name or kind and sorted (busiest first, unknown values last).
    static func rows(_ attribution: Attribution?, sort: AppsSort, filter: String) -> [AppRow] {
        let all = (attribution?.owners ?? []).map(row)
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) || $0.kind.lowercased().contains(q) }
        func key(_ r: AppRow) -> Double? {
            switch sort {
            case .cpu: r.cpuValue
            case .memory: r.memoryValue
            case .energy: r.energyValue
            case .disk: r.diskValue
            case .name: nil
            }
        }
        return filtered.sorted { a, b in
            if sort == .name { return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending }
            switch (key(a), key(b)) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name < b.name
            }
        }
    }

    /// The remainder row: what no row accounts for (always an estimate, or unavailable).
    static func remainder(_ attribution: Attribution?) -> AppRow? {
        guard let r = attribution?.remainder else { return nil }
        return AppRow(id: "remainder", owner: nil, name: String(localized: "System (not readable)"), kind: String(localized: "Other users, the kernel, hardware"),
                      cpu: .from(r.cpu, unit: "%") { Format.cpuPercent($0) }, memory: .bytes(r.memoryBytes), energy: .watts(r.energyWatts),
                      disk: .dash(String(localized: "Not attributed")), network: .dash(String(localized: "Not attributed")), gpu: .dash(gpuReason),
                      cpuValue: r.cpu.value, memoryValue: r.memoryBytes.value.map { Double($0) }, energyValue: r.energyWatts.value, diskValue: nil)
    }

    /// The totals row: the machine's measured totals the rows plus the remainder add up to.
    static func totals(_ s: Snapshot?) -> AppRow? {
        guard let s else { return nil }
        let busy = s.attribution?.busyCores ?? .unavailable(String(localized: "Not measured"))
        return AppRow(id: "total", owner: nil, name: String(localized: "Total"), kind: totalKind(processes: s.attribution?.totalProcessCount ?? 0, gpu: s.gpu.utilization),
                      cpu: .from(busy, unit: "%") { Format.cpuPercent($0) }, memory: .bytes(s.memory.usedBytes),
                      energy: .watts(s.battery.systemPowerWatts),
                      disk: .rate(s.disk.readBytesPerSecond.combined(with: s.disk.writeBytesPerSecond, +)),
                      network: .rate(s.network.downBytesPerSecond.combined(with: s.network.upBytesPerSecond, +)),
                      gpu: .percent(s.gpu.utilization), cpuValue: busy.value, memoryValue: s.memory.usedBytes.value.map { Double($0) },
                      energyValue: s.battery.systemPowerWatts.value, diskValue: nil)
    }

    /// The Total row's second line: the process count, and the GPU's own busy figure when read
    /// (the only GPU figure there is; macOS gives none per app).
    static func totalKind(processes: Int, gpu: Reading<Double>) -> String {
        guard let busy = gpu.value else { return String(localized: "\(processes) processes") }
        return String(localized: "\(processes) processes · GPU \(Shown.percent(.measured(busy)).inline)")
    }

    /// Worktrees whose processes include this owner.
    static func belongsTo(_ owner: Owner, in attribution: Attribution?) -> [String] {
        var out: [String] = []
        switch owner.id.kind {
        case .containerRuntime: out.append(String(localized: "Container runtime"))
        case .agentSession: out.append(String(localized: "Coding agent session"))
        case .modelServer: out.append(String(localized: "Local model server"))
        default: break
        }
        for w in attribution?.worktrees ?? [] where w.path != nil && w.ownerNames.contains(owner.name) {
            out.append(String(localized: "Worktree \(w.title)"))
        }
        return out
    }
}

/// One process with its owner, over a measured window.
struct ProcessRow: Identifiable, Equatable, Sendable {
    var pid: Int32
    var name: String
    var owner: String
    var ownerKey: String
    var cpu: Double
    var memory: UInt64
    var energy: Double
    var id: Int32 { pid }
}

/// Per-process rows from two engine sweeps over a measured window, read only while the
/// Processes view is showing (as `sightglass top --processes` does).
enum ProcessFeed {
    static func rows(window: Duration = .seconds(2)) async -> [ProcessRow] {
        let source = SystemProcessSource()
        let clock = ContinuousClock()
        let first = source.sweep(includeThreads: false)
        let start = clock.now
        try? await Task.sleep(for: window)
        let second = source.sweep(includeThreads: false)
        let elapsed = (clock.now - start) / .seconds(1)
        var classifier = OwnerClassifier()
        let owners = classifier.classify(second.processes).owners
        let before = Dictionary(first.processes.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return second.processes.compactMap { p in
            guard let a = before[p.key], p.cpuTimeNanoseconds >= a.cpuTimeNanoseconds, elapsed > 0 else { return nil }
            let owner = owners[p.pid]
            return ProcessRow(pid: p.pid, name: p.name, owner: owner?.name ?? "—",
                              ownerKey: owner.map { "\($0.id.kind.rawValue):\($0.id.key)" } ?? "",
                              cpu: Double(p.cpuTimeNanoseconds - a.cpuTimeNanoseconds) / 1e9 / elapsed, memory: p.footprintBytes,
                              energy: Double(p.energyNanojoules &- a.energyNanojoules) / 1e9 / elapsed)
        }
        .sorted { $0.cpu != $1.cpu ? $0.cpu > $1.cpu : $0.pid < $1.pid }
    }
}

/// The inspector's history for one owner: four small series over the last hour.
struct OwnerHistory: Equatable, Sendable {
    var cpu: [Double?]
    var memory: [Double?]
    var energy: [Double?]
    var disk: [Double?]
    /// "2.1× its usual memory", when history supports it.
    var marks: [String]
    var unclaimed: [String]
}

enum OwnerHistoryLoader {
    /// One value per minute for the last hour; nil where the owner was not kept by name.
    static func load(_ history: any HistoryQuerying, owner: Owner, now: Date) async throws -> OwnerHistory {
        let range = DateInterval(start: now.addingTimeInterval(-3_600), end: now)
        func series(_ m: OwnerMeasure) async throws -> [Double?] {
            let stacked = try await history.stackedOwners(m, in: range, step: 60, top: 20)
            let index = stacked.owners.firstIndex { $0.id == owner.id }
            var out = [Double?](repeating: nil, count: 60)
            for p in stacked.points {
                let slot = Int(p.start.timeIntervalSince(range.start) / 60)
                guard (0..<60).contains(slot), let index, index < p.values.count, p.values[index] > 0 else { continue }
                out[slot] = p.values[index]
            }
            return out
        }
        let context = RuleContext(history: history, now: now)
        let memoryMark = try await NormalForThisMac.report(
            NormalRequest(subject: .owner(owner.id, .memory), name: "\(owner.name) memory", noun: "memory", unit: .bytes), context: context)
        let cpuMark = try await NormalForThisMac.report(
            NormalRequest(subject: .owner(owner.id, .cpuTime), name: "\(owner.name) CPU", noun: "CPU", unit: .shareOfCore), context: context)
        return OwnerHistory(cpu: try await series(.cpuTime), memory: try await series(.memory), energy: try await series(.energy),
                            disk: try await series(.diskWrite), marks: (memoryMark.marks + cpuMark.marks).map(\.text),
                            unclaimed: Array(Set(memoryMark.unclaimed + cpuMark.unclaimed)).sorted())
    }
}

/// The Apps area's state.
@MainActor @Observable
final class AppsViewModel {
    enum Mode: String, CaseIterable {
        case apps = "Apps", processes = "Processes"

        /// The name the switch shows.
        var label: String {
            switch self {
            case .apps: String(localized: "Apps")
            case .processes: String(localized: "Processes")
            }
        }
    }
    var mode: Mode = .apps { didSet { if mode != oldValue { modeChanged() } } }
    var sort: AppsSort = .cpu
    var filter = ""
    var selection: String? { didSet { if selection != oldValue { loadInspector() } } }
    private(set) var processes: [ProcessRow]?
    private(set) var inspector: OwnerHistory?
    private(set) var inspectorPhase: AreaPhase = .loading
    var pendingQuit: Owner?
    private(set) var lastError: String?

    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let attributionSource: @MainActor () -> Attribution?
    @ObservationIgnored private let totalsSource: @MainActor () -> AppRow?
    @ObservationIgnored private let history: @MainActor () -> (any HistoryQuerying)?
    @ObservationIgnored private var processLoop: Task<Void, Never>?
    @ObservationIgnored private var active = false

    /// Live: owners and totals from the engine's latest snapshot.
    convenience init(snapshot: @escaping @MainActor () -> Snapshot?, history: @escaping @MainActor () -> (any HistoryQuerying)?) {
        self.init(attribution: { snapshot()?.attribution }, totals: { AppsTable.totals(snapshot()) }, history: history)
    }

    /// From any attribution and totals row (demo data for renders, fixtures for tests).
    init(attribution: @escaping @MainActor () -> Attribution?, totals: @escaping @MainActor () -> AppRow?,
         history: @escaping @MainActor () -> (any HistoryQuerying)?, now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
        self.attributionSource = attribution
        self.totalsSource = totals
        self.history = history
    }

    var attribution: Attribution? { attributionSource() }
    var totalsRow: AppRow? { totalsSource() }
    var rows: [AppRow] { AppsTable.rows(attribution, sort: sort, filter: filter) }
    var phase: AreaPhase { attribution == nil ? .loading : .ready }

    var processRows: [ProcessRow] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let all = processes ?? []
        let filtered = q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) || $0.owner.lowercased().contains(q) }
        switch sort {
        case .memory: return filtered.sorted { $0.memory != $1.memory ? $0.memory > $1.memory : $0.pid < $1.pid }
        case .energy: return filtered.sorted { $0.energy != $1.energy ? $0.energy > $1.energy : $0.pid < $1.pid }
        case .name: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .cpu, .disk: return filtered
        }
    }

    var selectedOwner: OwnerUsage? {
        attribution?.owners.first { "\($0.owner.id.kind.rawValue):\($0.owner.id.key)" == selection }
    }

    func activate() {
        active = true
        modeChanged()
    }

    func deactivate() {
        active = false
        processLoop?.cancel()
        processLoop = nil
    }

    private func modeChanged() {
        // The process table has no Disk column: a sort by it would leave the rows in CPU order
        // with no header marked, so it becomes the CPU sort it is drawn as.
        if mode == .processes, sort == .disk { sort = .cpu }
        processLoop?.cancel()
        processLoop = nil
        guard active, mode == .processes else { return }
        processLoop = Task { [weak self] in
            while !Task.isCancelled {
                let rows = await ProcessFeed.rows()
                guard !Task.isCancelled else { return }
                self?.processes = rows
                try? await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
            }
        }
    }

    func loadInspector() {
        Task { [weak self] in await self?.loadInspectorNow() }
    }

    /// Reads the selected owner's hour of history and its usual-range marks; awaitable.
    func loadInspectorNow() async {
        inspector = nil
        guard let owner = selectedOwner?.owner else { return }
        guard let reader = history() else { inspectorPhase = .unavailable(String(localized: "Recorded history could not be opened")); return }
        inspectorPhase = .loading
        do {
            let h = try await OwnerHistoryLoader.load(reader, owner: owner, now: now())
            guard selectedOwner?.owner.id == owner.id else { return }
            inspector = h
            inspectorPhase = h.cpu.allSatisfy({ $0 == nil }) && h.memory.allSatisfy({ $0 == nil })
                ? .empty(String(localized: "No recorded history for \(owner.name) in the last hour")) : .ready
        } catch {
            inspectorPhase = .unavailable((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    /// The running app behind an owner, if it is one macOS can ask to quit.
    /// None in `--demo`: the demo's apps are not this Mac's running apps.
    static func runningApp(_ owner: Owner) -> NSRunningApplication? {
        guard !DemoMode.isOn, owner.id.kind == .app, let path = owner.bundlePath else { return nil }
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == path }
    }

    /// Asks the app to quit, as the Dock does: unsaved work prompts as usual.
    func confirmQuit() {
        guard let owner = pendingQuit else { return }
        pendingQuit = nil
        if let app = Self.runningApp(owner), app.terminate() { lastError = nil } else { lastError = String(localized: "\(owner.name) did not accept the request to quit") }
    }

    static func quitConfirmation(_ owner: Owner) -> Confirmation {
        Confirmation(title: String(localized: "Quit \(owner.name)?"), lines: [String(localized: "Asks \(owner.name) to quit, as the Dock does"), String(localized: "Unsaved work prompts as usual")],
                     total: nil, verb: String(localized: "Quit"), irreversible: false)
    }
}
