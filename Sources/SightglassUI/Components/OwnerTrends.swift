import Foundation
import Observation
import SightglassEngine

/// The last minute of each busy owner, for the small trend in an owner row (DESIGN.md 16.3).
/// Fed from the process sweeps the engine already does (every 5 s with only the menu bar,
/// every 2 s with a panel open); bounded to the busiest owners per resource and to 60 s, so
/// it holds at most a few hundred numbers. Nothing is sampled for it.
@MainActor @Observable
final class OwnerTrends {
    static let shared = OwnerTrends()

    enum Resource: CaseIterable { case cpu, memory, energy, disk }

    struct Point: Equatable {
        var time: Date
        var value: Double?
    }

    static let window: TimeInterval = 60
    static let ownersPerResource = 24

    private(set) var points: [Resource: [OwnerID: [Point]]] = [:]
    @ObservationIgnored private var lastSequence: UInt64 = 0

    init() {}

    func record(_ snapshot: Snapshot?) {
        guard let snapshot, let attribution = snapshot.attribution, snapshot.attributionSequence != lastSequence else { return }
        lastSequence = snapshot.attributionSequence
        record(attribution.owners, at: snapshot.timestamp)
    }

    func record(_ owners: [OwnerUsage], at now: Date) {
        var next = points
        for resource in Resource.allCases {
            var table = next[resource] ?? [:]
            let busiest = owners.sorted { Self.value(resource, $0) ?? 0 > Self.value(resource, $1) ?? 0 }.prefix(Self.ownersPerResource)
            let present = Set(busiest.map(\.id))
            for owner in busiest {
                var list = table[owner.id] ?? []
                list.append(Point(time: now, value: Self.value(resource, owner)))
                list.removeAll { now.timeIntervalSince($0.time) > Self.window }
                table[owner.id] = list
            }
            // An owner that dropped out of the busiest keeps its points until they age out.
            for id in table.keys where !present.contains(id) {
                table[id]?.removeAll { now.timeIntervalSince($0.time) > Self.window }
                if table[id]?.isEmpty ?? true { table[id] = nil }
            }
            next[resource] = table
        }
        points = next
    }

    /// The owner's last minute as values placed on a 60 s axis ending now, oldest first.
    func trend(_ resource: Resource, _ id: OwnerID) -> [Point] { points[resource]?[id] ?? [] }

    static func value(_ resource: Resource, _ o: OwnerUsage) -> Double? {
        switch resource {
        case .cpu: o.cpu.value
        case .memory: Double(o.memoryBytes)
        case .energy: o.energyWatts.value
        case .disk:
            o.diskReadBytesPerSecond.value.map { $0 + (o.diskWriteBytesPerSecond.value ?? 0) }
        }
    }
}

/// The last minute of each listed process, for the trend in a process row. Fed only while the
/// engine builds the process list (a Processes view is open); bounded to the busiest processes
/// per resource and to 60 s, and emptied when the list stops.
@MainActor @Observable
final class ProcessTrends {
    static let shared = ProcessTrends()
    static let processesPerResource = 40

    private(set) var points: [OwnerTrends.Resource: [Int32: [OwnerTrends.Point]]] = [:]
    @ObservationIgnored private var lastSequence: UInt64 = 0

    func record(_ snapshot: Snapshot?) {
        guard let snapshot, snapshot.attributionSequence != lastSequence else { return }
        lastSequence = snapshot.attributionSequence
        guard let processes = snapshot.attribution?.processes else {
            if !points.isEmpty { points = [:] }
            return
        }
        record(processes, at: snapshot.timestamp)
    }

    func record(_ processes: [ProcessUsage], at now: Date) {
        var next: [OwnerTrends.Resource: [Int32: [OwnerTrends.Point]]] = [:]
        for resource in OwnerTrends.Resource.allCases {
            let old = points[resource] ?? [:]
            var table: [Int32: [OwnerTrends.Point]] = [:]
            let busiest = processes.sorted { Self.value(resource, $0) ?? -1 > Self.value(resource, $1) ?? -1 }
                .prefix(Self.processesPerResource)
            for p in busiest {
                var list = old[p.pid] ?? []
                list.append(OwnerTrends.Point(time: now, value: Self.value(resource, p)))
                list.removeAll { now.timeIntervalSince($0.time) > OwnerTrends.window }
                table[p.pid] = list
            }
            next[resource] = table
        }
        points = next
    }

    func trend(_ resource: OwnerTrends.Resource, _ pid: Int32) -> [OwnerTrends.Point] { points[resource]?[pid] ?? [] }

    static func value(_ resource: OwnerTrends.Resource, _ p: ProcessUsage) -> Double? {
        switch resource {
        case .cpu: p.cpu.value
        case .memory: Double(p.memoryBytes)
        case .energy: p.energyWatts.value
        case .disk: p.diskReadBytesPerSecond.value.map { $0 + (p.diskWriteBytesPerSecond.value ?? 0) }
        }
    }
}
