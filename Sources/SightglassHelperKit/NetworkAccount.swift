import Darwin
import Foundation
import Synchronization

/// Per-process network totals for the helper's `otherNetwork` answer.
///
/// Each read polls the statistics client, adds every flow's growth since the previous read to its
/// process's row (pid, process instance, interface, medium, transport) and answers the rows of
/// other accounts. Closed flows are counted once with their final counters. A row nobody added to
/// for `retention` seconds is forgotten; the app has seen its bytes by then.
public final class HelperNetworkAccount: Sendable {
    /// A poll of the kernel's flows.
    public typealias Poll = @Sendable () -> Result<[NetworkStatisticsFlow], NetworkStatisticsClient.Failure>
    /// The user id of a process, nil when it is gone.
    public typealias OwnerUID = @Sendable (Int32) -> UInt32?

    struct Key: Hashable {
        var pid: Int32
        var uniqueProcessID: UInt64
        var interface: String?
        var medium: String?
        var provider: String
    }

    struct Row {
        var uid: UInt32
        var name: String
        var rx: UInt64 = 0, tx: UInt64 = 0, rxp: UInt64 = 0, txp: UInt64 = 0
        var since: UInt64
        var changed: UInt64
    }

    struct Counters: Equatable {
        var rx: UInt64, tx: UInt64, rxp: UInt64, txp: UInt64
    }

    struct State {
        var last: [UInt64: Counters] = [:]
        var rows: [Key: Row] = [:]
        /// Keyed by pid and process instance, so a reused pid is looked up again.
        var uids: [String: UInt32] = [:]
    }

    /// When counting began, in microseconds since 1970.
    public let sinceMicroseconds: UInt64
    private let poll: Poll
    private let ownerUID: OwnerUID
    private let retention: UInt64
    private let maxRows: Int
    private let state = Mutex(State())

    /// - Parameters:
    ///   - retention: seconds an unchanged row is kept.
    ///   - maxRows: rows held at most; the least recently changed go first. Four answers' worth by default.
    public init(poll: @escaping Poll, ownerUID: @escaping OwnerUID = { ListeningSocketReader.ownerUID($0) },
                now: UInt64 = HelperNetworkAccount.microsecondsNow(), retention: Double = 600,
                maxRows: Int = HelperProtocol.maxNetworkEntries * 4) {
        self.poll = poll; self.ownerUID = ownerUID; self.sinceMicroseconds = now
        self.retention = UInt64(retention * 1_000_000); self.maxRows = max(maxRows, 1)
    }

    /// Counts what happened since the last read and answers the rows not owned by `excludingUID`,
    /// busiest first, at most `HelperProtocol.maxNetworkEntries`.
    public func read(excludingUID: UInt32, now: UInt64) -> Result<[HelperProcessNetwork], NetworkStatisticsClient.Failure> {
        let flows: [NetworkStatisticsFlow]
        switch poll() {
        case .failure(let failure): return .failure(failure)
        case .success(let polled): flows = polled
        }
        return .success(state.withLock { s in
            for f in flows {
                let current = Counters(rx: f.rxBytes, tx: f.txBytes, rxp: f.rxPackets, txp: f.txPackets)
                let previous = s.last[f.id] ?? Counters(rx: 0, tx: 0, rxp: 0, txp: 0)
                if f.isClosed { s.last[f.id] = nil } else { s.last[f.id] = current }
                let delta = Counters(rx: Self.growth(previous.rx, current.rx), tx: Self.growth(previous.tx, current.tx),
                                     rxp: Self.growth(previous.rxp, current.rxp), txp: Self.growth(previous.txp, current.txp))
                guard delta.rx > 0 || delta.tx > 0 else { continue }
                let instance = "\(f.pid):\(f.uniqueProcessID)"
                let uid: UInt32
                if let cached = s.uids[instance] {
                    uid = cached
                } else if let found = ownerUID(f.pid) {
                    if s.uids.count >= maxRows { s.uids.removeAll() }
                    s.uids[instance] = found
                    uid = found
                } else {
                    // The process is gone and was never seen: its account is unknown, so its bytes
                    // stay in the remainder rather than risk counting the caller's own twice.
                    continue
                }
                let key = Key(pid: f.pid, uniqueProcessID: f.uniqueProcessID, interface: f.interfaceName, medium: f.medium,
                              provider: f.provider)
                var row = s.rows[key] ?? Row(uid: uid, name: f.processName, since: now, changed: now)
                row.rx &+= delta.rx; row.tx &+= delta.tx; row.rxp &+= delta.rxp; row.txp &+= delta.txp
                row.changed = now
                s.rows[key] = row
            }
            // Flows the client no longer reports (missed close) are dropped from the last counters.
            if s.last.count > flows.count * 2 + 1024 {
                let live = Set(flows.map(\.id))
                s.last = s.last.filter { live.contains($0.key) }
            }
            s.rows = s.rows.filter { now < $0.value.changed || now - $0.value.changed <= retention }
            if s.rows.count > maxRows {
                let keep = s.rows.sorted { $0.value.changed > $1.value.changed }.prefix(maxRows)
                s.rows = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            }
            let answer = s.rows.filter { $0.value.uid != excludingUID }
                .sorted { ($0.value.rx &+ $0.value.tx, $1.key.pid) > ($1.value.rx &+ $1.value.tx, $0.key.pid) }
                .prefix(HelperProtocol.maxNetworkEntries)
            return answer.map { key, row in
                HelperProcessNetwork(pid: key.pid, uniqueProcessID: key.uniqueProcessID, uid: row.uid, name: row.name,
                                     interface: key.interface, medium: key.medium, provider: key.provider, rxBytes: row.rx,
                                     txBytes: row.tx, rxPackets: row.rxp, txPackets: row.txp, sinceMicroseconds: row.since)
            }
        })
    }

    /// A counter's growth; a counter that went backwards started again, so its value is the growth.
    static func growth(_ old: UInt64, _ new: UInt64) -> UInt64 { new >= old ? new - old : new }

    /// Microseconds since 1970.
    public static func microsecondsNow() -> UInt64 {
        var now = timeval()
        gettimeofday(&now, nil)
        return UInt64(now.tv_sec) * 1_000_000 + UInt64(now.tv_usec)
    }
}
