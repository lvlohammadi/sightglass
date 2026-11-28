import Foundation
import SightglassEngine

/// The transport a flow uses, as the statistics interface reports it.
public enum TransportProtocol: String, Sendable, Codable, CaseIterable {
    case tcp, udp
    /// QUIC as its own flow kind. The unprivileged interface never reports it: QUIC over a
    /// socket arrives as `udp`, and QUIC inside Network.framework's own stack is not visible.
    case quic
}

/// Stable identity of one flow for the lifetime of a monitor. Never reused.
public struct FlowID: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    /// Monotonic number given by the flow source.
    public var value: UInt64
    /// Creates an identifier.
    public init(_ value: UInt64) { self.value = value }
    public static func < (lhs: FlowID, rhs: FlowID) -> Bool { lhs.value < rhs.value }
    public var description: String { "#\(value)" }
}

/// The link medium a flow's bytes went over, from the statistics interface's per-medium counters.
public enum FlowMedium: String, Sendable, Codable {
    case wifi, wired, cellular
}

/// What a flow is: who opened it, between which endpoints, over which interface.
public struct FlowMetadata: Sendable, Equatable, Codable {
    /// The process that owns the socket.
    public var pid: Int32
    /// The process the traffic is done for, when the socket was delegated (for example a
    /// download daemon working for an app). Equal to `pid` when not delegated.
    public var effectivePid: Int32
    /// Name the system gave for the owning process (up to 64 characters).
    public var processName: String
    /// The system's unique process identifier; tells a reused pid apart.
    public var uniqueProcessID: UInt64
    public var transport: TransportProtocol
    public var local: FlowEndpoint
    public var remote: FlowEndpoint
    /// Interface index; 0 when the flow is not bound to an interface yet.
    public var interfaceIndex: UInt32
    /// BSD name of the interface ("en0", "utun7", "lo0"), when the index resolves.
    public var interfaceName: String?
    /// TCP state ("Established", "TimeWait"); nil for UDP.
    public var tcpState: String?
    /// When the flow started, from the system's own start time.
    public var startedAt: Date?
    /// Set when every byte of the flow so far went over one medium. Used to place a flow that has
    /// no fixed interface (an unconnected UDP socket).
    public var medium: FlowMedium?

    /// Creates flow metadata.
    public init(pid: Int32, effectivePid: Int32, processName: String, uniqueProcessID: UInt64,
                transport: TransportProtocol, local: FlowEndpoint, remote: FlowEndpoint,
                interfaceIndex: UInt32, interfaceName: String?, tcpState: String?, startedAt: Date?,
                medium: FlowMedium? = nil) {
        self.pid = pid; self.effectivePid = effectivePid; self.processName = processName
        self.uniqueProcessID = uniqueProcessID; self.transport = transport; self.local = local
        self.remote = remote; self.interfaceIndex = interfaceIndex; self.interfaceName = interfaceName
        self.tcpState = tcpState; self.startedAt = startedAt; self.medium = medium
    }

    /// The pid traffic is charged to: the effective pid when the socket was delegated.
    public var attributedPid: Int32 { effectivePid > 0 ? effectivePid : pid }
}

/// Cumulative counters of one flow since it opened. Payload bytes: TCP and UDP
/// headers and IP headers are not included (the interface counters include them).
public struct FlowCounters: Sendable, Equatable, Codable {
    public var rxBytes: UInt64
    public var txBytes: UInt64
    public var rxPackets: UInt64
    public var txPackets: UInt64

    /// Creates counters.
    public init(rxBytes: UInt64 = 0, txBytes: UInt64 = 0, rxPackets: UInt64 = 0, txPackets: UInt64 = 0) {
        self.rxBytes = rxBytes; self.txBytes = txBytes; self.rxPackets = rxPackets; self.txPackets = txPackets
    }

    /// No traffic.
    public static let zero = FlowCounters()
}

/// One flow as the source last saw it.
public struct FlowObservation: Sendable, Equatable {
    public var id: FlowID
    public var metadata: FlowMetadata
    public var counters: FlowCounters
    /// The flow has ended; these are its final counters and it will not be reported again.
    public var isClosed: Bool

    /// Creates an observation.
    public init(id: FlowID, metadata: FlowMetadata, counters: FlowCounters, isClosed: Bool) {
        self.id = id; self.metadata = metadata; self.counters = counters; self.isClosed = isClosed
    }
}

/// Everything a flow source saw at one poll.
public struct FlowBatch: Sendable {
    /// Every live flow, plus every flow that ended since the previous poll (with its final counters).
    public var observations: [FlowObservation]
    /// Wall-clock time of the poll.
    public var takenAt: Date
    /// Monotonic time of the poll.
    public var monotonic: MonotonicTime

    /// Creates a batch.
    public init(observations: [FlowObservation], takenAt: Date, monotonic: MonotonicTime) {
        self.observations = observations; self.takenAt = takenAt; self.monotonic = monotonic
    }
}

/// A source of per-flow counters.
public protocol FlowSource: Sendable {
    /// Reads every flow. `.unavailable` when the system interface cannot be used; never an empty
    /// list in place of "unknown".
    func poll() -> Reading<FlowBatch>
}
