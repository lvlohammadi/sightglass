import Foundation
import SightglassEngine
@testable import SightglassNetwork
import Synchronization

func fixture(_ name: String) throws -> String {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try String(contentsOf: url, encoding: .utf8)
}

func fixtureData(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)"))
}

/// A deterministic generator (SplitMix64) so randomized tests repeat exactly.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func meta(pid: Int32 = 100, name: String = "app", transport: TransportProtocol = .tcp, remote: String = "93.184.216.34",
          port: UInt16 = 443, interface: String? = "en0", index: UInt32 = 14, medium: FlowMedium? = nil) -> FlowMetadata {
    FlowMetadata(pid: pid, effectivePid: pid, processName: name, uniqueProcessID: UInt64(pid), transport: transport,
                 local: FlowEndpoint(address: IPAddress("192.168.1.2"), port: 50000),
                 remote: FlowEndpoint(address: IPAddress(remote), port: port),
                 interfaceIndex: interface == nil ? 0 : index, interfaceName: interface, tcpState: transport == .tcp ? "Established" : nil,
                 startedAt: nil, medium: medium)
}

func obs(_ id: UInt64, _ m: FlowMetadata, rx: UInt64, tx: UInt64, closed: Bool = false) -> FlowObservation {
    FlowObservation(id: FlowID(id), metadata: m, counters: FlowCounters(rxBytes: rx, txBytes: tx, rxPackets: rx / 1000, txPackets: tx / 1000),
                    isClosed: closed)
}

/// A flow source fed by the test.
final class ScriptedFlowSource: FlowSource, @unchecked Sendable {
    private let queue = Mutex<[Reading<FlowBatch>]>([])
    func push(_ observations: [FlowObservation]) {
        queue.withLock { $0.append(.measured(FlowBatch(observations: observations, takenAt: Date(), monotonic: MonotonicTime(nanoseconds: 0)))) }
    }
    func pushUnavailable(_ reason: String) { queue.withLock { $0.append(.unavailable(reason)) } }
    func poll() -> Reading<FlowBatch> {
        queue.withLock { $0.isEmpty ? .unavailable("no scripted batch") : $0.removeFirst() }
    }
}

/// Interface counters fed by the test.
final class ScriptedInterfaces: NetworkSource, @unchecked Sendable {
    private let queue = Mutex<[[InterfaceCounters]]>([])
    func push(_ counters: [(String, InterfaceKind, UInt64, UInt64)]) {
        queue.withLock { q in
            q.append(counters.map { InterfaceCounters(name: $0.0, displayName: $0.0, kind: $0.1, isPrimary: $0.0 == "en0", receivedBytes: $0.2, sentBytes: $0.3) })
        }
    }
    func readInterfaces() throws -> [InterfaceCounters] {
        try queue.withLock { q in
            guard !q.isEmpty else { throw SourceError("no scripted counters") }
            return q.removeFirst()
        }
    }
}

/// Owners by pid, no process sweep.
struct FixedOwners: OwnerLookup {
    var table: [Int32: Owner]
    func owner(of pid: Int32, processName: String) -> Owner? { table[pid] }
}

/// A clock the test advances.
final class StepClock: EngineClock, @unchecked Sendable {
    private let t = Mutex<UInt64>(1_000_000_000)
    func advance(_ seconds: Double) { t.withLock { $0 += UInt64(seconds * 1e9) } }
    func now() -> MonotonicTime { MonotonicTime(nanoseconds: t.withLock { $0 }) }
}

func owner(_ key: String, _ name: String, kind: OwnerKind = .app) -> Owner {
    Owner(id: OwnerID(kind: kind, key: key), name: name)
}
