import Foundation
import SightglassEngine

/// Latency, jitter and loss over a set of probes.
public struct QualityStats: Sendable, Codable, Equatable {
    public var sent: Int
    public var received: Int
    /// Seconds.
    public var minimum: Double?
    public var median: Double?
    public var mean: Double?
    public var maximum: Double?
    /// Mean absolute difference between consecutive round trips (as in RFC 3550, without smoothing), seconds.
    public var jitter: Double?
    /// Population standard deviation of the round trips, seconds (what `ping` prints as stddev).
    public var standardDeviation: Double?

    /// Lost share, 0...1; nil when nothing was sent.
    public var loss: Double? { sent > 0 ? Double(sent - received) / Double(sent) : nil }

    /// Statistics over probes in the order they were sent. A request that could not be sent
    /// because the network would not carry it is counted, as lost; only a probe that could not be
    /// made at all (`ProbeResult.wasNotProbed`) is left out.
    public init(_ probes: [ProbeResult]) {
        let sentProbes = probes.filter { !$0.wasNotProbed }
        sent = sentProbes.count
        let rtts = sentProbes.compactMap(\.roundTrip)
        received = rtts.count
        guard !rtts.isEmpty else { return }
        let sorted = rtts.sorted()
        minimum = sorted.first
        maximum = sorted.last
        median = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        let m = rtts.reduce(0, +) / Double(rtts.count)
        mean = m
        standardDeviation = (rtts.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(rtts.count)).squareRoot()
        if rtts.count >= 2 {
            jitter = zip(rtts.dropFirst(), rtts).map { abs($0 - $1) }.reduce(0, +) / Double(rtts.count - 1)
        }
    }

    /// A plain rating from the numbers; the numbers are always shown beside it.
    public var rating: QualityRating {
        if sent > 0 && received == 0 { return .down }
        guard let loss, let median else { return .unknown }
        if loss >= 0.05 || median > 0.150 || (jitter ?? 0) > 0.050 { return .poor }
        if loss > 0 || median > 0.060 || (jitter ?? 0) > 0.020 { return .fair }
        return .good
    }
}

/// A plain-language summary of quality.
public enum QualityRating: String, Sendable, Codable { case good, fair, poor, down, unknown }

/// A period when the public target stopped answering.
public struct DropEvent: Sendable, Codable, Equatable {
    public var start: Date
    /// Nil while the drop lasts.
    public var end: Date?
    /// True when the router kept answering during the drop (the problem is past the router);
    /// false when it stopped too (local link); nil when the router was not probed.
    public var routerReachable: Bool?

    /// Seconds the drop lasted, when it has ended.
    public var duration: Double? { end.map { $0.timeIntervalSince(start) } }
}

/// Finds drops in a stream of probe outcomes. A drop starts at the first of `threshold`
/// consecutive lost public probes and ends at the next reply.
public struct DropDetector: Sendable {
    public private(set) var events: [DropEvent] = []
    private var consecutiveLost = 0
    private var firstLostAt: Date?
    private var routerAnsweredDuring = false
    private var routerProbedDuring = false
    private let threshold: Int

    /// Creates a detector. Two consecutive losses count as a drop by default.
    public init(threshold: Int = 2) { self.threshold = max(1, threshold) }

    /// Feeds one round: the public probe's outcome and, when probed, the router's.
    public mutating func feed(at time: Date, publicReplied: Bool, routerReplied: Bool?) {
        if publicReplied {
            if var open = events.last, open.end == nil {
                open.end = time
                events[events.count - 1] = open
            }
            consecutiveLost = 0
            firstLostAt = nil
            routerAnsweredDuring = false
            routerProbedDuring = false
            return
        }
        if consecutiveLost == 0 { firstLostAt = time }
        consecutiveLost += 1
        if let routerReplied {
            routerProbedDuring = true
            if routerReplied { routerAnsweredDuring = true }
        }
        let reachable: Bool? = routerProbedDuring ? routerAnsweredDuring : nil
        if consecutiveLost == threshold, let start = firstLostAt {
            events.append(DropEvent(start: start, end: nil, routerReachable: reachable))
        } else if consecutiveLost > threshold, var open = events.last, open.end == nil {
            open.routerReachable = reachable
            events[events.count - 1] = open
        }
    }
}

/// Settings for the quality probe. Every outbound probe is off until the user turns it on.
public struct QualitySettings: Sendable, Codable, Equatable {
    /// Probe the router.
    public var probeRouter: Bool
    /// The public target the user chose (address or host name); nil means none.
    public var publicTarget: String?
    /// Host name whose lookup time is measured; nil means none.
    public var dnsTestHost: String?
    /// Seconds between rounds.
    public var interval: Double
    /// Skip rounds while Low Power Mode is on.
    public var pauseInLowPowerMode: Bool

    /// Defaults: everything off, one round every 5 seconds when on, paused in Low Power Mode.
    public init(probeRouter: Bool = false, publicTarget: String? = nil, dnsTestHost: String? = nil,
                interval: Double = 5, pauseInLowPowerMode: Bool = true) {
        self.probeRouter = probeRouter; self.publicTarget = publicTarget; self.dnsTestHost = dnsTestHost
        self.interval = interval; self.pauseInLowPowerMode = pauseInLowPowerMode
    }
}

/// One probe round.
public struct QualityRound: Sendable, Codable, Equatable {
    public var at: Date
    public var router: ProbeResult?
    public var publicTarget: ProbeResult?
    public var dns: DNSTiming?

    /// Creates a round (the monitor makes them; recorders and tests read or build them).
    public init(at: Date, router: ProbeResult?, publicTarget: ProbeResult?, dns: DNSTiming?) {
        self.at = at; self.router = router; self.publicTarget = publicTarget; self.dns = dns
    }
}

/// The quality picture over the rounds kept.
public struct QualityReport: Sendable, Codable, Equatable {
    public var router: IPAddress?
    public var routerStats: QualityStats?
    public var publicTarget: String?
    public var publicAddress: IPAddress?
    public var publicStats: QualityStats?
    /// The interface the public target is routed through, from the routing table.
    public var publicPathInterface: String?
    /// True when that interface is a tunnel: the tunnel app may answer locally, so the figure is
    /// not internet latency.
    public var publicPathIsTunnel: Bool
    public var dnsSeconds: [Double]
    public var drops: [DropEvent]
    /// Why rounds were skipped, if they were.
    public var paused: String?
    public var rounds: Int
    /// Why the public target has no figures: its name could not be looked up. Nil otherwise.
    public var publicTargetError: String?
    /// Why the last probe to the router could not be sent (`ProbeResult.error`); nil when it was.
    public var routerProbeError: String?
    /// Why the last probe to the public target could not be sent; nil when it was.
    public var publicProbeError: String?
}

/// Runs the probe rounds and keeps the last hour.
public actor QualityMonitor {
    public private(set) var settings: QualitySettings
    private var rounds: [QualityRound] = []
    private var detector = DropDetector()
    private var sequence: UInt16 = 0
    private let keep: Int
    private let routerAddress: @Sendable () -> IPAddress?
    private let routeLookup: @Sendable (IPAddress) -> RouteLookup?
    private let lowPower: @Sendable () -> Bool
    private var resolvedTarget: (name: String, address: IPAddress)?
    private var pauseReason: String?
    private var lookupError: String?
    private let names: NameBook?

    /// Creates a monitor.
    /// - Parameters:
    ///   - router: returns the current router address.
    ///   - route: returns the route the kernel would use for an address.
    ///   - lowPower: returns true while Low Power Mode is on.
    public init(settings: QualitySettings, keep: Int = 720,
                router: @escaping @Sendable () -> IPAddress? = { LinkReader.currentRouter() },
                route: @escaping @Sendable (IPAddress) -> RouteLookup? = { RouteTable.lookup($0) },
                lowPower: @escaping @Sendable () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
                names: NameBook? = nil) {
        self.names = names
        self.settings = settings
        self.keep = keep
        self.routerAddress = router
        self.routeLookup = route
        self.lowPower = lowPower
    }

    /// Changes the settings. A new public target starts with no drops: a drop open for the old
    /// target would otherwise be ended by the new target's first reply.
    public func update(_ settings: QualitySettings) {
        if settings.publicTarget != self.settings.publicTarget { detector = DropDetector() }
        self.settings = settings
        resolvedTarget = nil
        lookupError = nil
    }

    /// Runs one round now (router, public target, DNS), unless paused. Blocking work runs off the actor.
    @discardableResult
    public func runRound() async -> QualityRound? {
        if settings.pauseInLowPowerMode && lowPower() {
            pauseReason = "Paused while Low Power Mode is on"
            return nil
        }
        pauseReason = nil
        let s = settings
        sequence &+= 1
        let seq = sequence
        let router = s.probeRouter ? routerAddress() : nil
        if let target = s.publicTarget, resolvedTarget?.name != target {
            if let literal = IPAddress(target) {
                resolvedTarget = (target, literal)
            } else {
                let lookup = await Task.detached { DNSTiming.measure(target) }.value
                // A name this Mac resolved to these exact addresses: usable for site labels.
                for address in lookup.addresses { names?.record(target, for: address, source: .observedOnThisMac) }
                if let first = lookup.addresses.first(where: { $0.family == .v4 }) ?? lookup.addresses.first {
                    resolvedTarget = (target, first)
                }
                lookupError = resolvedTarget == nil ? Self.lookupFailure(target, lookup) : nil
            }
        }
        let target = resolvedTarget?.address
        async let routerResult: ProbeResult? = Task.detached { router.map { ICMPProbe(target: $0).send(sequence: seq) } }.value
        async let publicResult: ProbeResult? = Task.detached { target.map { ICMPProbe(target: $0).send(sequence: seq) } }.value
        async let dnsResult: DNSTiming? = Task.detached { s.dnsTestHost.map { DNSTiming.measure($0) } }.value
        let round = QualityRound(at: Date(), router: await routerResult, publicTarget: await publicResult, dns: await dnsResult)
        if let dns = round.dns { for address in dns.addresses { names?.record(dns.host, for: address, source: .observedOnThisMac) } }
        rounds.append(round)
        if rounds.count > keep { rounds.removeFirst(rounds.count - keep) }
        feedDetector(round)
        return round
    }

    /// Feeds the drop detector one round. A request the network would not carry (no route, the
    /// link is down) is a lost probe, so a complete loss of link shows as a drop; only a probe
    /// that could not be made at all says nothing.
    func feedDetector(_ round: QualityRound) {
        if let p = round.publicTarget, !p.wasNotProbed {
            detector.feed(at: round.at, publicReplied: p.isReply,
                          routerReplied: round.router.flatMap { $0.wasNotProbed ? nil : $0.isReply })
        }
    }

    /// Why a target that is a name gave no address to probe.
    static func lookupFailure(_ target: String, _ lookup: DNSTiming) -> String {
        "\(target) could not be looked up (\(lookup.error ?? "no address"))"
    }

    /// The probes sent to the target probed last. After the router or the public target changes,
    /// the kept rounds still hold the earlier target's round trips; they are not this one's.
    static func toLatestTarget(_ probes: [ProbeResult]) -> [ProbeResult] {
        guard let target = probes.last?.target else { return [] }
        return probes.filter { $0.target == target }
    }

    /// The report over every kept round, for the targets probed last.
    public func report() -> QualityReport {
        let routerProbes = Self.toLatestTarget(rounds.compactMap(\.router))
        // A name that does not resolve now has no figures: an earlier target's are not its.
        let unresolved = settings.publicTarget != nil && resolvedTarget == nil && lookupError != nil
        let publicProbes = unresolved ? [] : Self.toLatestTarget(rounds.compactMap(\.publicTarget))
        let lookups = rounds.compactMap(\.dns)
        let address = resolvedTarget?.address
        let path = address.flatMap { routeLookup($0) }
        return QualityReport(
            router: routerProbes.last?.target, routerStats: routerProbes.isEmpty ? nil : QualityStats(routerProbes),
            publicTarget: settings.publicTarget, publicAddress: address,
            publicStats: publicProbes.isEmpty ? nil : QualityStats(publicProbes),
            publicPathInterface: path?.interface, publicPathIsTunnel: path?.isTunnel ?? false,
            dnsSeconds: lookups.filter { $0.host == lookups.last?.host }.compactMap(\.seconds), drops: detector.events, paused: pauseReason,
            rounds: rounds.count, publicTargetError: unresolved ? lookupError : nil,
            routerProbeError: routerProbes.last?.error, publicProbeError: publicProbes.last?.error)
    }
}
