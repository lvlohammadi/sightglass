import Foundation
import SightglassEngine

/// Two process sweeps and the measured time between them: what a rate needs.
public struct ProcessWindow: Sendable {
    /// The earlier sweep; nil on the first sample.
    public let previous: ProcessSweep?
    /// The later sweep.
    public let current: ProcessSweep
    /// Monotonic seconds between the sweeps, measured by the caller.
    public let elapsedSeconds: Double
    private let before: [ProcessKey: ProcessCounters]
    /// The later sweep's processes by pid.
    public let byPid: [Int32: ProcessCounters]

    /// A window over `previous` → `current`; with no `previous`, rates are unavailable.
    public init(previous: ProcessSweep?, current: ProcessSweep, elapsedSeconds: Double) {
        self.previous = previous; self.current = current; self.elapsedSeconds = elapsedSeconds
        before = Dictionary((previous?.processes ?? []).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        byPid = Dictionary(current.processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static let needsWindow = "Needs two samples"

    /// Share of one core the processes used over the window. A process that started
    /// inside the window counts from zero, as its whole CPU time falls inside it. An older
    /// process the earlier sweep did not read has no baseline and is left out: counting it
    /// from zero would charge its whole lifetime to this window.
    public func cpu(_ pids: [Int32]) -> Reading<Double> {
        guard let previous, elapsedSeconds > 0 else { return .unavailable(Self.needsWindow) }
        var nanoseconds: UInt64 = 0
        var present = 0, counted = 0
        for pid in pids {
            guard let p = byPid[pid] else { continue }
            present += 1
            let start: UInt64
            if let earlier = before[p.key] {
                start = earlier.cpuTimeNanoseconds
            } else if p.startTimeMicroseconds >= previous.takenAtMicroseconds {
                start = 0
            } else {
                continue
            }
            counted += 1
            if p.cpuTimeNanoseconds >= start { nanoseconds += p.cpuTimeNanoseconds - start }
        }
        if present > 0, counted == 0 { return .unavailable(Self.needsWindow) }
        return .measured(Double(nanoseconds) / 1e9 / elapsedSeconds)
    }

    /// Watts over the window from the per-process energy counter.
    public func energy(_ pids: [Int32]) -> Reading<Double> {
        if let reason = current.energyUnavailableReason { return .unavailable(reason) }
        guard let previous, elapsedSeconds > 0 else { return .unavailable(Self.needsWindow) }
        var nanojoules: UInt64 = 0
        var present = 0, counted = 0
        for pid in pids {
            guard let p = byPid[pid] else { continue }
            present += 1
            let start: UInt64
            if let earlier = before[p.key] {
                start = earlier.energyNanojoules
            } else if p.startTimeMicroseconds >= previous.takenAtMicroseconds {
                start = 0
            } else {
                continue
            }
            counted += 1
            if p.energyNanojoules >= start { nanojoules += p.energyNanojoules - start }
        }
        if present > 0, counted == 0 { return .unavailable(Self.needsWindow) }
        return .measured(Double(nanojoules) / 1e9 / elapsedSeconds)
    }

    /// Physical footprint, summed.
    public func memory(_ pids: [Int32]) -> UInt64 {
        pids.reduce(0) { $0 + (byPid[$1]?.footprintBytes ?? 0) }
    }

    /// What a runtime's own processes cost on the Mac, from the engine's owners.
    public func hostCost(ownerKey: String, owners: [Int32: Owner]) -> RuntimeHostCost? {
        let id = OwnerID(kind: .containerRuntime, key: ownerKey)
        let pids = owners.compactMap { $0.value.id == id ? $0.key : nil }
        guard !pids.isEmpty else { return nil }
        let name = owners.first { $0.value.id == id }?.value.name ?? ownerKey
        return RuntimeHostCost(cpu: cpu(pids), memoryBytes: memory(pids), energyWatts: energy(pids),
                               processCount: pids.count, owner: name)
    }
}
