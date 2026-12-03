import Foundation

/// The bytes one flow moved between two polls.
public struct FlowDelta: Sendable, Equatable {
    public var id: FlowID
    public var metadata: FlowMetadata
    /// Payload bytes and packets since the previous poll (all of them for a new flow).
    public var delta: FlowCounters
    /// Cumulative counters as of this poll.
    public var cumulative: FlowCounters
    /// First seen at this poll.
    public var isNew: Bool
    /// Ended; this is its last delta.
    public var isClosed: Bool
    /// The counters went backwards; the delta is the new cumulative value and is flagged.
    public var counterReset: Bool

    /// Creates a delta.
    public init(id: FlowID, metadata: FlowMetadata, delta: FlowCounters, cumulative: FlowCounters,
                isNew: Bool, isClosed: Bool, counterReset: Bool) {
        self.id = id; self.metadata = metadata; self.delta = delta; self.cumulative = cumulative
        self.isNew = isNew; self.isClosed = isClosed; self.counterReset = counterReset
    }
}

/// Turns cumulative per-flow counters into integer deltas.
///
/// Rules:
/// - The first batch only sets the baseline: traffic before monitoring started is not counted.
/// - A flow first seen after that counts in full, since it opened after the previous poll. This
///   includes a flow that opened and closed between two polls.
/// - A closed flow contributes its last delta and is then forgotten.
/// - A flow missing from a batch without being reported closed is forgotten; nothing already
///   counted changes.
/// - If any counter is lower than before, the source restarted the flow's counters: the delta is the
///   new value and `counterReset` is set.
public struct FlowAccountant: Sendable {
    private var last: [FlowID: FlowCounters] = [:]
    private var primed = false

    /// Creates an accountant with no baseline.
    public init() {}

    /// Number of flows being tracked.
    public var trackedFlows: Int { last.count }

    /// True after the first batch.
    public var hasBaseline: Bool { primed }

    /// Processes one batch and returns the deltas (empty for the first batch).
    public mutating func ingest(_ observations: [FlowObservation]) -> [FlowDelta] {
        guard primed else {
            for o in observations where !o.isClosed { last[o.id] = o.counters }
            primed = true
            return []
        }
        var deltas: [FlowDelta] = []
        deltas.reserveCapacity(observations.count)
        var seen = Set<FlowID>()
        seen.reserveCapacity(observations.count)
        var stillOpen = 0
        for o in observations {
            seen.insert(o.id)
            let current = o.counters
            var delta: FlowCounters
            var reset = false
            var isNew = false
            if let previous = last[o.id] {
                if current.rxBytes < previous.rxBytes || current.txBytes < previous.txBytes
                    || current.rxPackets < previous.rxPackets || current.txPackets < previous.txPackets {
                    reset = true
                    delta = current
                } else {
                    delta = FlowCounters(rxBytes: current.rxBytes - previous.rxBytes, txBytes: current.txBytes - previous.txBytes,
                                         rxPackets: current.rxPackets - previous.rxPackets, txPackets: current.txPackets - previous.txPackets)
                }
            } else {
                isNew = true
                delta = current
            }
            if o.isClosed { last[o.id] = nil } else { last[o.id] = current; stillOpen += 1 }
            deltas.append(FlowDelta(id: o.id, metadata: o.metadata, delta: delta, cumulative: current,
                                    isNew: isNew, isClosed: o.isClosed, counterReset: reset))
        }
        // Flows that vanished without a goodbye: forget them. Closed flows are in `seen` but no
        // longer tracked, so the tracked flows are compared with the ones still open in this batch.
        if last.count > stillOpen {
            for id in last.keys where !seen.contains(id) { last[id] = nil }
        }
        return deltas
    }
}
