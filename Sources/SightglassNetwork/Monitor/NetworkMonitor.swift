import Darwin
import Foundation
import SightglassEngine

/// One connection (flow) as the "by connection" view shows it.
public struct ConnectionTraffic: Sendable, Codable, Equatable, Identifiable {
    public var id: FlowID
    public var app: AppRef
    public var pid: Int32
    public var processName: String
    public var transport: TransportProtocol
    public var local: FlowEndpoint
    public var remote: FlowEndpoint
    public var site: Site
    public var interface: String?
    public var tcpState: String?
    /// When the flow started (the system's start time, or first sight).
    public var firstSeen: Date
    /// The last poll at which its counters moved.
    public var lastSeen: Date
    /// Since the flow opened.
    public var total: TrafficAmount
    /// Within the last window.
    public var window: TrafficAmount
    public var rate: TrafficRate?
    /// Ended within the last window.
    public var isClosed: Bool
    /// First seen within the last window.
    public var isNewInWindow: Bool
}

/// The rate of one interface over the last window.
public struct InterfaceRate: Sendable, Codable, Equatable, Identifiable {
    public var interface: String
    public var displayName: String
    public var kind: InterfaceKind
    public var isPrimary: Bool
    public var window: TrafficAmount
    public var rate: TrafficRate?
    public var id: String { interface }
}

/// What one sample of the network module produced.
public struct NetworkSample: Sendable, Codable, Equatable {
    public var takenAt: Date
    /// Measured length of the window since the previous sample; nil for the first sample.
    public var windowSeconds: Double?
    public var interfaces: [InterfaceRate]
    /// By app, with sites. Unavailable when the statistics interface is, or on the first sample.
    public var apps: Reading<[AppTraffic]>
    /// By site, with apps.
    public var sites: Reading<[SiteTraffic]>
    /// By connection.
    public var connections: Reading<[ConnectionTraffic]>
    /// Per-interface counters next to the attributed bytes and the remainder.
    public var reconciliation: [InterfaceReconciliation]
    /// Attributed bytes with no interface to charge (see `TrafficReport.unboundAttributed`).
    public var unboundAttributed: TrafficAmount
    /// CPU time the whole process used during this sample (rusage), in seconds.
    public var sampleCPUSeconds: Double
    /// Number of flows the source reported in this sample.
    public var flowCount: Int
}

/// Ties the flow source, interface counters, attribution, sites and history together.
public actor NetworkMonitor {
    private struct LiveFlow {
        var firstSeen: Date
        var lastSeen: Date
    }

    private let flows: any FlowSource
    private let otherAccounts: (any OtherAccountsNetworkSource)?
    private let interfaces: any NetworkSource
    private let resolver: AppResolver
    private var sites: SiteResolver
    private let history: any TrafficHistory
    private let clock: any EngineClock
    public private(set) var privacy: PrivacySettings
    private var accountant = FlowAccountant()
    private var lastInterfaces: [String: InterfaceCounters] = [:]
    private var lastTime: MonotonicTime?
    private var lastDate: Date?
    private var live: [FlowID: LiveFlow] = [:]
    private var lastObservations: [FlowObservation] = []
    private var mediumInterfaces: [FlowMedium: String]

    /// Creates a monitor. `otherAccounts` adds the bytes of processes this app cannot read (the
    /// optional helper's counts), so they leave the reconciliation remainder.
    public init(flows: any FlowSource = NStatFlowSource(), otherAccounts: (any OtherAccountsNetworkSource)? = nil,
                interfaces: any NetworkSource = SystemNetworkSource(),
                owners: any OwnerLookup = EngineOwnerLookup(), names: NameBook = NameBook(),
                roles: NetworkRoles = NetworkRoles(), history: any TrafficHistory = InMemoryTrafficHistory(),
                privacy: PrivacySettings = PrivacySettings(), clock: any EngineClock = SystemClock(),
                mediumInterfaces: [FlowMedium: String] = [:], loadHostsFile: Bool = true) {
        self.mediumInterfaces = mediumInterfaces
        self.flows = flows
        self.otherAccounts = otherAccounts
        self.interfaces = interfaces
        self.resolver = AppResolver(lookup: owners)
        if loadHostsFile, let text = try? String(contentsOfFile: "/etc/hosts", encoding: .utf8) {
            names.loadHosts(text)
        }
        self.sites = SiteResolver(names: names, roles: roles)
        self.history = history
        self.privacy = privacy
        self.clock = clock
    }

    /// Replaces the table of router, DNS, local and tunnel addresses used to label sites.
    public func updateRoles(_ roles: NetworkRoles) { sites.roles = roles }

    /// Changes the privacy settings and applies the site retention at once.
    public func updatePrivacy(_ settings: PrivacySettings) async {
        privacy = settings
        await history.applyRetention(settings, now: Date())
    }

    /// The history this monitor writes to.
    public nonisolated var store: any TrafficHistory { history }

    /// Takes one sample. The first sample only sets the baseline.
    public func sample(scope: InterfaceScope = .external, grouping: SiteGrouping = .fullName) async -> NetworkSample {
        let cpuStart = Self.processCPUSeconds()
        let polled = flows.poll()
        let others = otherAccounts?.poll() ?? []
        let now = clock.now()
        let date = Date()
        let counters = (try? interfaces.readInterfaces()) ?? []

        // Interface deltas over the same window.
        var interfaceAmounts: [InterfaceAmount] = []
        var kinds: [String: InterfaceKind] = [:]
        var rates: [InterfaceRate] = []
        let window = lastTime.map { now.seconds(since: $0) }
        for c in counters {
            kinds[c.name] = c.kind
            guard let previous = lastInterfaces[c.name] else { continue }
            // A recreated interface starts again from zero: its current value is the delta.
            let rx = c.receivedBytes >= previous.receivedBytes ? c.receivedBytes - previous.receivedBytes : c.receivedBytes
            let tx = c.sentBytes >= previous.sentBytes ? c.sentBytes - previous.sentBytes : c.sentBytes
            interfaceAmounts.append(InterfaceAmount(interface: c.name, displayName: c.displayName, kind: c.kind, rxBytes: rx, txBytes: tx))
            let amount = TrafficAmount(rxBytes: rx, txBytes: tx)
            rates.append(InterfaceRate(interface: c.name, displayName: c.displayName, kind: c.kind, isPrimary: c.isPrimary,
                                       window: amount, rate: window.map { TrafficRate(amount, seconds: $0) }))
        }
        lastInterfaces = Dictionary(counters.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let previousDate = lastDate
        lastTime = now
        lastDate = date

        var slices: [TrafficSlice] = []
        var connections: [ConnectionTraffic] = []
        var flowCount = 0
        let appsReading: Reading<[AppTraffic]>
        let sitesReading: Reading<[SiteTraffic]>
        let connectionsReading: Reading<[ConnectionTraffic]>
        var available = false

        switch polled {
        case .unavailable(let reason):
            appsReading = .unavailable(reason); sitesReading = .unavailable(reason); connectionsReading = .unavailable(reason)
            accountant = FlowAccountant()
            live.removeAll()
        case .measured(let batch), .estimated(let batch):
            flowCount = batch.observations.count
            lastObservations = batch.observations
            let wasPrimed = accountant.hasBaseline
            let deltas = accountant.ingest(batch.observations)
            if !wasPrimed {
                for o in batch.observations where !o.isClosed {
                    live[o.id] = LiveFlow(firstSeen: o.metadata.startedAt ?? date, lastSeen: date)
                }
                let reason = String(localized: "The first sample sets the baseline; traffic is counted from the next one", bundle: .sightglass)
                appsReading = .unavailable(reason); sitesReading = .unavailable(reason); connectionsReading = .unavailable(reason)
            } else {
                available = true
                var merged: [String: TrafficSlice] = [:]
                for d in deltas {
                    let app = resolver.app(for: d.metadata)
                    let site = sites.site(for: d.metadata)
                    let interface = Self.interface(for: d.metadata, media: mediumInterfaces)
                    let kind = kinds[interface] ?? Self.kind(of: interface)
                    var state = live[d.id] ?? LiveFlow(firstSeen: d.metadata.startedAt ?? date, lastSeen: date)
                    if d.delta != .zero { state.lastSeen = date }
                    if d.isClosed { live[d.id] = nil } else { live[d.id] = state }
                    let amount = TrafficAmount(d.delta)
                    if amount != .zero {
                        let slice = privacy.apply(to: TrafficSlice(
                            app: app, site: site, interface: interface, interfaceKind: kind, transport: d.metadata.transport,
                            isIPv6: d.metadata.remote.address?.family == .v6, amount: amount))
                        let key = "\(slice.app.key)|\(slice.site.key)|\(interface)|\(slice.transport.rawValue)|\(slice.isIPv6)"
                        if var existing = merged[key] { existing.amount += amount; merged[key] = existing } else { merged[key] = slice }
                    }
                    guard scope.includes(interface, kind: kind) || d.metadata.interfaceIndex == 0 else { continue }
                    let shownApp = privacy.isExcluded(app) ? PrivacySettings.excludedApp : app
                    connections.append(ConnectionTraffic(
                        id: d.id, app: shownApp, pid: d.metadata.pid, processName: d.metadata.processName,
                        transport: d.metadata.transport, local: d.metadata.local, remote: d.metadata.remote,
                        site: privacy.isExcluded(app) ? .notRecorded : site, interface: d.metadata.interfaceName,
                        tcpState: d.metadata.tcpState, firstSeen: state.firstSeen, lastSeen: state.lastSeen,
                        total: TrafficAmount(d.cumulative), window: amount, rate: window.map { TrafficRate(amount, seconds: $0) },
                        isClosed: d.isClosed, isNewInWindow: d.isNew))
                }
                // Other accounts' processes: per process and interface, no sites (the helper does
                // not read whom they talked to), measured by the kernel like the user's own flows.
                for o in others {
                    let metadata = o.metadata
                    let app = resolver.app(for: metadata)
                    let interface = Self.interface(for: metadata, media: mediumInterfaces)
                    let slice = privacy.apply(to: TrafficSlice(
                        app: app, site: .otherAccount, interface: interface, interfaceKind: kinds[interface] ?? Self.kind(of: interface),
                        transport: o.transport, isIPv6: false, amount: TrafficAmount(o.delta)))
                    let key = "\(slice.app.key)|\(slice.site.key)|\(interface)|\(slice.transport.rawValue)|false"
                    if var existing = merged[key] { existing.amount += slice.amount; merged[key] = existing } else { merged[key] = slice }
                }
                slices = Array(merged.values)
                connections.sort {
                    if $0.window.totalBytes != $1.window.totalBytes { return $0.window.totalBytes > $1.window.totalBytes }
                    if $0.total.totalBytes != $1.total.totalBytes { return $0.total.totalBytes > $1.total.totalBytes }
                    return $0.id < $1.id
                }
                let report = TrafficReport.build(
                    range: DateInterval(start: previousDate ?? date, end: date), covered: nil, windowSeconds: window,
                    slices: slices, interfaces: interfaceAmounts, scope: scope, grouping: grouping, attributionAvailable: true)
                appsReading = .measured(report.apps)
                sitesReading = .measured(report.sites)
                connectionsReading = .measured(connections)
            }
        }

        let whole = TrafficReport.build(
            range: DateInterval(start: previousDate ?? date, end: date), covered: nil, windowSeconds: window,
            slices: slices, interfaces: interfaceAmounts, scope: scope, grouping: grouping, attributionAvailable: available)

        if let previousDate, !interfaceAmounts.isEmpty {
            await history.record(TrafficBatch(start: previousDate, end: date, slices: slices.map { privacy.forHistory($0) },
                                              interfaces: interfaceAmounts, attributionAvailable: available))
        }
        return NetworkSample(takenAt: date, windowSeconds: window, interfaces: rates.sorted { $0.interface < $1.interface },
                             apps: appsReading, sites: sitesReading, connections: connectionsReading,
                             reconciliation: whole.interfaces, unboundAttributed: whole.unboundAttributed, sampleCPUSeconds: Self.processCPUSeconds() - cpuStart,
                             flowCount: flowCount)
    }

    /// The remote address `pid` exchanged the most bytes with at the last sample, outside
    /// `excludingInterface`, among internet addresses. For the tunnel app this is its server, as a
    /// best guess: tunnel apps also make direct connections of their own.
    public func busiestRemote(of pid: Int32, excludingInterface: String?) -> IPAddress? {
        var totals: [IPAddress: UInt64] = [:]
        for o in lastObservations where o.metadata.pid == pid && o.metadata.interfaceName != excludingInterface {
            guard let address = o.metadata.remote.address, address.scope == .publicInternet else { continue }
            totals[address, default: 0] += o.counters.rxBytes + o.counters.txBytes
        }
        return totals.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    }

    /// Name of the pseudo-interface for flows with no fixed interface and mixed or unknown media.
    public static let unboundInterface = "unbound"

    /// The interface a flow's bytes are charged to: its own, or, for a flow with no fixed interface
    /// whose bytes all went over one medium, that medium's interface.
    static func interface(for flow: FlowMetadata, media: [FlowMedium: String]) -> String {
        if let name = flow.interfaceName { return name }
        if let medium = flow.medium, let name = media[medium] { return name }
        return unboundInterface
    }

    /// Sets which interface carries each medium (the Wi-Fi interface, the one wired interface).
    public func updateMediumInterfaces(_ media: [FlowMedium: String]) { mediumInterfaces = media }

    /// The kind of an interface the counters did not list (it went away within the window).
    static func kind(of name: String) -> InterfaceKind {
        if name.hasPrefix("lo") { return .loopback }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") { return .tunnel }
        if name.hasPrefix("en") { return .physical }
        return .other
    }

    /// User plus system CPU time of this process so far.
    static func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }
}
