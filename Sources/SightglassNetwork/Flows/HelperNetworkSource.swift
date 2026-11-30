import Darwin
import Foundation
import SightglassEngine
import SightglassHelperKit
import Synchronization

/// The bytes one process of another account (or root) moved on one interface within a window.
public struct OtherAccountTraffic: Sendable, Equatable {
    public var pid: Int32
    public var uniqueProcessID: UInt64
    public var processName: String
    /// The flows' interface; nil for flows with no fixed interface.
    public var interfaceName: String?
    public var medium: FlowMedium?
    public var transport: TransportProtocol
    public var delta: FlowCounters

    /// Creates a row.
    public init(pid: Int32, uniqueProcessID: UInt64, processName: String, interfaceName: String?, medium: FlowMedium?,
                transport: TransportProtocol, delta: FlowCounters) {
        self.pid = pid; self.uniqueProcessID = uniqueProcessID; self.processName = processName
        self.interfaceName = interfaceName; self.medium = medium; self.transport = transport; self.delta = delta
    }

    /// The row as a flow without endpoints, for owner and interface lookup.
    var metadata: FlowMetadata {
        FlowMetadata(pid: pid, effectivePid: pid, processName: processName, uniqueProcessID: uniqueProcessID,
                     transport: transport, local: FlowEndpoint(address: nil, port: 0), remote: FlowEndpoint(address: nil, port: 0),
                     interfaceIndex: 0, interfaceName: interfaceName, tcpState: nil, startedAt: nil, medium: medium)
    }
}

/// Network bytes of the processes this app cannot read, from the optional privileged helper.
public protocol OtherAccountsNetworkSource: Sendable {
    /// The bytes since the previous call; empty when the helper is missing, failed, or this call
    /// only set the baseline.
    func poll() -> [OtherAccountTraffic]
}

/// Asks the helper for its per-process totals and turns them into per-window bytes.
///
/// The helper's totals grow from when it started counting each row. The first answer, and the
/// first after the helper restarted or failed, only sets the baseline. A row seen before counts
/// its growth; a row new since the previous answer counts in full; a row the helper had been
/// counting before that but did not answer (beyond its cap) is baselined, never counted twice.
public final class HelperNetworkSource: OtherAccountsNetworkSource, Sendable {
    /// Asks the helper; nil when it is not installed or does not answer.
    public typealias Fetch = @Sendable (HelperRequest) -> HelperResponse?

    struct Key: Hashable {
        var pid: Int32
        var uniqueProcessID: UInt64
        var interface: String?
        var medium: String?
        var provider: String
    }

    /// What the previous answer said.
    struct Baseline: Equatable {
        var since: UInt64
        var takenAt: UInt64
        var totals: [Key: FlowCounters]
        /// When each total was last answered, to forget rows the helper dropped.
        var seenAt: [Key: UInt64]
    }

    private struct State {
        var baseline: Baseline?
        var retryAt: Date?
        var requestID = 0
    }

    private let fetch: Fetch
    private let uid: uid_t
    private let now: @Sendable () -> Date
    private let state = Mutex(State())
    /// After the helper is missing or fails, it is asked again only after this long.
    static let retryInterval: TimeInterval = 60
    /// Rows not answered for this long are forgotten (the helper keeps them 600 s).
    static let forgetAfterMicroseconds: UInt64 = 900_000_000

    /// Creates a source; the default asks the installed helper.
    public init(uid: uid_t = getuid(), now: @escaping @Sendable () -> Date = { Date() },
                fetch: @escaping Fetch = { HelperClient.send($0, timeout: 0.5) }) {
        self.uid = uid; self.now = now; self.fetch = fetch
    }

    public func poll() -> [OtherAccountTraffic] {
        let id: Int? = state.withLock { s in
            if let retry = s.retryAt, now() < retry { return nil }
            s.requestID += 1
            return s.requestID
        }
        guard let id else { return [] }
        let response = fetch(HelperRequest(id: id, operation: .otherNetwork, callerUID: uid))
        guard let response, response.error == nil, response.version == HelperProtocol.version, response.id == id,
              let rows = response.network, let since = response.networkSinceMicroseconds, let taken = response.takenAtMicroseconds else {
            state.withLock { s in
                s.retryAt = now().addingTimeInterval(Self.retryInterval)
                s.baseline = nil
            }
            return []
        }
        return state.withLock { s in
            s.retryAt = nil
            let (traffic, baseline) = Self.deltas(previous: s.baseline, rows: rows, since: since, takenAt: taken)
            s.baseline = baseline
            return traffic
        }
    }

    /// The bytes each row moved since `previous`, and the new baseline.
    static func deltas(previous: Baseline?, rows: [HelperProcessNetwork], since: UInt64,
                       takenAt: UInt64) -> ([OtherAccountTraffic], Baseline) {
        let start = previous.flatMap { $0.since == since ? $0 : nil }
        var next = start ?? Baseline(since: since, takenAt: takenAt, totals: [:], seenAt: [:])
        next.takenAt = takenAt
        var out: [OtherAccountTraffic] = []
        for row in rows.prefix(HelperProtocol.maxNetworkEntries) {
            let key = Key(pid: row.pid, uniqueProcessID: row.uniqueProcessID, interface: row.interface, medium: row.medium,
                          provider: row.provider)
            let total = FlowCounters(rxBytes: row.rxBytes, txBytes: row.txBytes, rxPackets: row.rxPackets, txPackets: row.txPackets)
            next.totals[key] = total
            next.seenAt[key] = takenAt
            guard let start else { continue }
            let old: FlowCounters
            if let known = start.totals[key] {
                old = known
            } else if row.sinceMicroseconds > start.takenAt {
                old = .zero
            } else {
                continue
            }
            let delta = FlowCounters(rxBytes: growth(old.rxBytes, total.rxBytes), txBytes: growth(old.txBytes, total.txBytes),
                                     rxPackets: growth(old.rxPackets, total.rxPackets), txPackets: growth(old.txPackets, total.txPackets))
            guard delta.rxBytes > 0 || delta.txBytes > 0 else { continue }
            out.append(OtherAccountTraffic(
                pid: row.pid, uniqueProcessID: row.uniqueProcessID, processName: row.name, interfaceName: row.interface,
                medium: row.medium.flatMap(FlowMedium.init(rawValue:)), transport: NStatFlowSource.transport(row.provider), delta: delta))
        }
        for (key, seen) in next.seenAt where takenAt > seen && takenAt - seen > forgetAfterMicroseconds {
            next.totals[key] = nil
            next.seenAt[key] = nil
        }
        return (out, next)
    }

    /// Totals only grow while the helper runs; a smaller one is a new row, counted from zero.
    static func growth(_ old: UInt64, _ new: UInt64) -> UInt64 { new >= old ? new - old : new }
}
