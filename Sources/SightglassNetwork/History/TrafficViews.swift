import Foundation
import SightglassEngine

/// Bytes per second, received and sent.
public struct TrafficRate: Sendable, Codable, Equatable {
    public var rxBytesPerSecond: Double
    public var txBytesPerSecond: Double

    /// Creates a rate.
    public init(rxBytesPerSecond: Double, txBytesPerSecond: Double) {
        self.rxBytesPerSecond = rxBytesPerSecond; self.txBytesPerSecond = txBytesPerSecond
    }

    /// An amount spread over `seconds`.
    public init(_ amount: TrafficAmount, seconds: Double) {
        let s = max(seconds, 1e-9)
        self.init(rxBytesPerSecond: Double(amount.rxBytes) / s, txBytesPerSecond: Double(amount.txBytes) / s)
    }
}

/// One site's share of an app's traffic, or one app's share of a site's.
public struct TrafficShare<Item: Sendable & Codable & Equatable>: Sendable, Codable, Equatable {
    public var item: Item
    public var amount: TrafficAmount
    /// Rate over the window; nil for totals over a range.
    public var rate: TrafficRate?
}

/// By app: one row per app, with its sites.
public struct AppTraffic: Sendable, Codable, Equatable, Identifiable {
    public var app: AppRef
    public var amount: TrafficAmount
    public var rate: TrafficRate?
    /// The app's sites, busiest first.
    public var sites: [TrafficShare<Site>]
    /// The app's bytes per interface.
    public var interfaces: [String: TrafficAmount]
    public var id: String { app.key }
}

/// By site: one row per site, with its apps.
public struct SiteTraffic: Sendable, Codable, Equatable, Identifiable {
    public var site: Site
    public var amount: TrafficAmount
    public var rate: TrafficRate?
    /// The apps that used it, busiest first.
    public var apps: [TrafficShare<AppRef>]
    /// Full host names inside a registrable-domain group.
    public var memberNames: [String]
    public var id: String { site.key }
}

/// An interface's counters next to what the flows account for.
///
/// The invariant: `attributed + remainder == measured`, per direction, exactly, by construction.
/// What makes the remainder up is listed: IP and transport headers (estimated from data packets),
/// pure acknowledgements, other users' and root's processes, flows inside Network.framework's own
/// stack, and non-IP traffic.
public struct InterfaceReconciliation: Sendable, Codable, Equatable, Identifiable {
    public var interface: String
    public var displayName: String
    public var kind: InterfaceKind
    /// The interface's own counters (exact, 64-bit, IP packet bytes).
    public var measuredRx: UInt64
    public var measuredTx: UInt64
    /// Sum of per-flow payload bytes charged to apps on this interface.
    public var attributedRx: UInt64
    public var attributedTx: UInt64
    /// Header bytes of the attributed data packets (estimate).
    public var estimatedHeadersRx: UInt64
    public var estimatedHeadersTx: UInt64
    /// False when per-flow data was unavailable for part of the window.
    public var attributionAvailable: Bool
    public var id: String { interface }

    /// measured − attributed. Negative only when the flow and interface reads straddle a burst.
    public var remainderRx: Int64 { Int64(bitPattern: measuredRx &- attributedRx) }
    public var remainderTx: Int64 { Int64(bitPattern: measuredTx &- attributedTx) }
}

/// The three views over one set of slices, plus the reconciliation.
public struct TrafficReport: Sendable, Codable, Equatable {
    /// The range asked for.
    public var range: DateInterval
    /// The part of it covered by recorded data; nil when nothing was recorded.
    public var covered: DateInterval?
    /// Window length for rates; nil for a report over a range.
    public var windowSeconds: Double?
    public var apps: [AppTraffic]
    public var sites: [SiteTraffic]
    public var interfaces: [InterfaceReconciliation]
    /// Total of the per-app rows over the counted interfaces.
    public var attributed: TrafficAmount
    /// Bytes of flows with no fixed interface whose medium is unknown or mixed (unconnected UDP).
    /// They crossed some interface and sit inside that interface's remainder.
    public var unboundAttributed: TrafficAmount
    /// False when any window in the range had no per-flow data.
    public var attributionAvailable: Bool

    /// Builds the views. Slices and interface amounts must cover the same windows.
    public static func build(range: DateInterval, covered: DateInterval?, windowSeconds: Double?, slices: [TrafficSlice],
                             interfaces: [InterfaceAmount], scope: InterfaceScope, grouping: SiteGrouping,
                             attributionAvailable: Bool) -> TrafficReport {
        let counted = slices.filter { scope.includes($0.interface, kind: $0.interfaceKind) }
        func rate(_ a: TrafficAmount) -> TrafficRate? { windowSeconds.map { TrafficRate(a, seconds: $0) } }

        // By app.
        var appTotals: [String: (app: AppRef, amount: TrafficAmount, sites: [String: (Site, TrafficAmount)], ifs: [String: TrafficAmount])] = [:]
        // By site.
        var siteTotals: [String: (site: Site, amount: TrafficAmount, apps: [String: (AppRef, TrafficAmount)], members: Set<String>)] = [:]
        var attributed = TrafficAmount.zero
        for s in counted {
            let site = grouping.group(s.site)
            attributed += s.amount
            var a = appTotals[s.app.key] ?? (s.app, .zero, [:], [:])
            a.amount += s.amount
            a.sites[site.key, default: (site, .zero)].1 += s.amount
            a.ifs[s.interface, default: .zero] += s.amount
            appTotals[s.app.key] = a
            var t = siteTotals[site.key] ?? (site, .zero, [:], [])
            t.amount += s.amount
            t.apps[s.app.key, default: (s.app, .zero)].1 += s.amount
            if let host = s.site.hostName, site.key != s.site.key { t.members.insert(host) }
            siteTotals[site.key] = t
        }
        let apps = appTotals.values.map { a in
            AppTraffic(app: a.app, amount: a.amount, rate: rate(a.amount),
                       sites: a.sites.values.map { TrafficShare(item: $0.0, amount: $0.1, rate: rate($0.1)) }.sorted(by: Self.busier),
                       interfaces: a.ifs)
        }.sorted { busier($0.amount, $0.app.key, $1.amount, $1.app.key) }
        let sites = siteTotals.values.map { t in
            SiteTraffic(site: t.site, amount: t.amount, rate: rate(t.amount),
                        apps: t.apps.values.map { TrafficShare(item: $0.0, amount: $0.1, rate: rate($0.1)) }.sorted(by: Self.busier),
                        memberNames: t.members.sorted())
        }.sorted { busier($0.amount, $0.site.key, $1.amount, $1.site.key) }

        // Reconciliation per interface, over every interface in scope that moved bytes or had flows.
        var perInterface: [String: InterfaceReconciliation] = [:]
        for i in interfaces where scope.includes(i.interface, kind: i.kind) {
            var r = perInterface[i.interface] ?? InterfaceReconciliation(
                interface: i.interface, displayName: i.displayName, kind: i.kind, measuredRx: 0, measuredTx: 0,
                attributedRx: 0, attributedTx: 0, estimatedHeadersRx: 0, estimatedHeadersTx: 0,
                attributionAvailable: attributionAvailable)
            r.measuredRx += i.rxBytes; r.measuredTx += i.txBytes
            perInterface[i.interface] = r
        }
        for s in counted {
            var r = perInterface[s.interface] ?? InterfaceReconciliation(
                interface: s.interface, displayName: s.interface, kind: s.interfaceKind, measuredRx: 0, measuredTx: 0,
                attributedRx: 0, attributedTx: 0, estimatedHeadersRx: 0, estimatedHeadersTx: 0,
                attributionAvailable: attributionAvailable)
            r.attributedRx += s.amount.rxBytes; r.attributedTx += s.amount.txBytes
            let h = s.estimatedHeaderBytes
            r.estimatedHeadersRx += h.rx; r.estimatedHeadersTx += h.tx
            perInterface[s.interface] = r
        }
        // Bytes on flows with no fixed interface are inside some interface's remainder; they get no row.
        let unbound = perInterface.removeValue(forKey: NetworkMonitor.unboundInterface)
        let reconciliation = perInterface.values
            .filter { $0.measuredRx + $0.measuredTx + $0.attributedRx + $0.attributedTx > 0 }
            .sorted { ($0.measuredRx + $0.measuredTx, $1.interface) > ($1.measuredRx + $1.measuredTx, $0.interface) }
        return TrafficReport(range: range, covered: covered, windowSeconds: windowSeconds, apps: apps, sites: sites,
                             interfaces: reconciliation, attributed: attributed,
                             unboundAttributed: TrafficAmount(rxBytes: unbound?.attributedRx ?? 0, txBytes: unbound?.attributedTx ?? 0),
                             attributionAvailable: attributionAvailable)
    }

    static func busier<T>(_ a: TrafficShare<T>, _ b: TrafficShare<T>) -> Bool {
        a.amount.totalBytes > b.amount.totalBytes
    }

    static func busier(_ a: TrafficAmount, _ ak: String, _ b: TrafficAmount, _ bk: String) -> Bool {
        a.totalBytes != b.totalBytes ? a.totalBytes > b.totalBytes : ak < bk
    }
}
