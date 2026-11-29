import Foundation
import SightglassEngine

/// Bytes and packets moved. Integers throughout; nothing is rounded.
public struct TrafficAmount: Sendable, Codable, Equatable {
    public var rxBytes: UInt64
    public var txBytes: UInt64
    public var rxPackets: UInt64
    public var txPackets: UInt64

    /// Creates an amount.
    public init(rxBytes: UInt64 = 0, txBytes: UInt64 = 0, rxPackets: UInt64 = 0, txPackets: UInt64 = 0) {
        self.rxBytes = rxBytes; self.txBytes = txBytes; self.rxPackets = rxPackets; self.txPackets = txPackets
    }

    /// From a flow delta.
    public init(_ counters: FlowCounters) {
        self.init(rxBytes: counters.rxBytes, txBytes: counters.txBytes, rxPackets: counters.rxPackets, txPackets: counters.txPackets)
    }

    /// Nothing.
    public static let zero = TrafficAmount()

    /// Received plus sent bytes.
    public var totalBytes: UInt64 { rxBytes + txBytes }

    public static func + (a: TrafficAmount, b: TrafficAmount) -> TrafficAmount {
        TrafficAmount(rxBytes: a.rxBytes + b.rxBytes, txBytes: a.txBytes + b.txBytes,
                      rxPackets: a.rxPackets + b.rxPackets, txPackets: a.txPackets + b.txPackets)
    }

    public static func += (a: inout TrafficAmount, b: TrafficAmount) { a = a + b }
}

/// Traffic of one app to one site over one interface, within one sample window.
public struct TrafficSlice: Sendable, Codable, Equatable {
    public var app: AppRef
    public var site: Site
    public var interface: String
    public var interfaceKind: InterfaceKind
    public var transport: TransportProtocol
    /// IPv6 or IPv4 at the remote end; used for the header estimate.
    public var isIPv6: Bool
    public var amount: TrafficAmount

    /// Creates a slice.
    public init(app: AppRef, site: Site, interface: String, interfaceKind: InterfaceKind, transport: TransportProtocol,
                isIPv6: Bool, amount: TrafficAmount) {
        self.app = app; self.site = site; self.interface = interface; self.interfaceKind = interfaceKind
        self.transport = transport; self.isIPv6 = isIPv6; self.amount = amount
    }

    /// Bytes of IP and transport headers for the data packets counted: an estimate, because pure
    /// acknowledgements are not counted per flow and option lengths vary.
    /// IPv4 + TCP with timestamps 52, IPv6 + TCP 72, IPv4 + UDP 28, IPv6 + UDP 48 bytes per packet.
    public var estimatedHeaderBytes: (rx: UInt64, tx: UInt64) {
        let perPacket: UInt64
        switch (transport, isIPv6) {
        case (.tcp, false): perPacket = 52
        case (.tcp, true): perPacket = 72
        case (_, false): perPacket = 28
        case (_, true): perPacket = 48
        }
        return (amount.rxPackets * perPacket, amount.txPackets * perPacket)
    }
}

/// An interface's own counters over a window.
public struct InterfaceAmount: Sendable, Codable, Equatable {
    public var interface: String
    public var displayName: String
    public var kind: InterfaceKind
    public var rxBytes: UInt64
    public var txBytes: UInt64

    /// Creates an interface amount.
    public init(interface: String, displayName: String, kind: InterfaceKind, rxBytes: UInt64, txBytes: UInt64) {
        self.interface = interface; self.displayName = displayName; self.kind = kind
        self.rxBytes = rxBytes; self.txBytes = txBytes
    }
}

/// Everything recorded for one sample window. Slices and interface counters cover the same window.
public struct TrafficBatch: Sendable, Codable, Equatable {
    public var start: Date
    public var end: Date
    public var slices: [TrafficSlice]
    public var interfaces: [InterfaceAmount]
    /// False when per-flow data was unavailable for this window: the interface counters stand,
    /// and nothing in this window is attributed.
    public var attributionAvailable: Bool

    /// Creates a batch.
    public init(start: Date, end: Date, slices: [TrafficSlice], interfaces: [InterfaceAmount], attributionAvailable: Bool) {
        self.start = start; self.end = end; self.slices = slices; self.interfaces = interfaces
        self.attributionAvailable = attributionAvailable
    }
}

/// Which interfaces a view counts.
public enum InterfaceScope: Hashable, Sendable, Codable {
    /// Everything except loopback. With a tunnel up, tunnelled bytes are counted on the tunnel and
    /// again, wrapped, on the physical interface (charged to the tunnel app there).
    case external
    /// Ethernet, Wi-Fi, tethering: what left the Mac.
    case physical
    case tunnel
    case loopback
    case all
    case interface(String)

    /// True when the interface is counted.
    public func includes(_ name: String, kind: InterfaceKind) -> Bool {
        switch self {
        case .external: kind != .loopback
        case .physical: kind == .physical
        case .tunnel: kind == .tunnel
        case .loopback: kind == .loopback
        case .all: true
        case .interface(let wanted): wanted == name
        }
    }
}

/// A range of time for totals.
public enum TrafficRange {
    /// From local midnight to now.
    public static func today(now: Date = Date(), calendar: Calendar = .current) -> DateInterval {
        DateInterval(start: calendar.startOfDay(for: now), end: now)
    }

    /// From the start of the calendar week to now.
    public static func thisWeek(now: Date = Date(), calendar: Calendar = .current) -> DateInterval {
        let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        return DateInterval(start: start, end: now)
    }

    /// From the first of the month to now.
    public static func thisMonth(now: Date = Date(), calendar: Calendar = .current) -> DateInterval {
        let start = calendar.dateInterval(of: .month, for: now)?.start ?? calendar.startOfDay(for: now)
        return DateInterval(start: start, end: now)
    }

    /// The last `seconds` up to now.
    public static func last(_ seconds: TimeInterval, now: Date = Date()) -> DateInterval {
        DateInterval(start: now.addingTimeInterval(-seconds), end: now)
    }
}

/// A question to the traffic history.
public struct TrafficQuery: Sendable, Equatable {
    public var range: DateInterval
    public var scope: InterfaceScope
    public var grouping: SiteGrouping

    /// Creates a query.
    public init(range: DateInterval, scope: InterfaceScope = .external, grouping: SiteGrouping = .fullName) {
        self.range = range; self.scope = scope; self.grouping = grouping
    }
}

/// Where traffic history lives. In memory now; the SQLite history store can implement the same
/// protocol later without the views changing.
public protocol TrafficHistory: Sendable {
    /// Adds one sample window.
    func record(_ batch: TrafficBatch) async
    /// Totals over a range: by app, by site and by interface, with the remainder.
    func report(_ query: TrafficQuery) async -> TrafficReport
    /// Replaces every recorded site with "not recorded"; totals stay.
    func clearSites() async
    /// Forgets everything.
    func clearAll() async
    /// Applies the site retention: site detail older than the cut-off becomes "not recorded".
    func applyRetention(_ privacy: PrivacySettings, now: Date) async
}
