import Foundation
import SightglassEngine
import SightglassHistory

/// The four questions of DESIGN 15.3.
public enum WhyQuestion: String, Sendable, Codable, CaseIterable {
    /// "Why is it slow?"
    case slow
    /// "Why is it hot?"
    case hot
    /// "Why is the battery draining?"
    case battery
    /// "Why is the disk filling?"
    case disk

    /// The question as a person asks it.
    public var question: String {
        switch self {
        case .slow: "Why is it slow?"
        case .hot: "Why is it hot?"
        case .battery: "Why is the battery draining?"
        case .disk: "Why is the disk filling?"
        }
    }
}

/// One chip of a cause chain: a measured fact with its number and time.
public struct CauseLink: Sendable, Hashable, Codable {
    /// The chip's text ("fans 4,100 rpm", "Spotify 114% of a core").
    public var text: String
    /// The owner the link names, if any.
    public var owner: Owner?
    /// The numbers behind the chip.
    public var facts: [Fact]
    /// What opens when the chip is clicked.
    public var evidence: Evidence

    /// Creates a link.
    public init(text: String, owner: Owner?, facts: [Fact], evidence: Evidence) {
        self.text = text; self.owner = owner; self.facts = facts; self.evidence = evidence
    }
}

/// Why a chain ends where it does.
public struct ChainStop: Sendable, Hashable, Codable {
    /// The kind of stop.
    public enum Kind: String, Sendable, Codable {
        /// Too little was recorded to judge.
        case notEnoughData
        /// The data shows no problem to explain.
        case noProblem
        /// The data does not support the next link.
        case notSupported
    }
    /// The kind of stop.
    public var kind: Kind
    /// What is said instead of a link.
    public var text: String
    /// Numbers behind the stop, when there are any.
    public var facts: [Fact]

    /// Creates a stop.
    public init(kind: Kind, text: String, facts: [Fact]) { self.kind = kind; self.text = text; self.facts = facts }
}

/// The answer to one question: links read left to right, effect first, each caused by the next.
public struct CauseChain: Sendable, Hashable, Codable {
    /// The question answered.
    public var question: WhyQuestion
    /// The stretch of history read.
    public var window: TimeRange
    /// The chips, effect first.
    public var links: [CauseLink]
    /// Why the chain ends; nil when its last link names an owner.
    public var stop: ChainStop?

    /// Creates a chain.
    public init(question: WhyQuestion, window: TimeRange, links: [CauseLink], stop: ChainStop?) {
        self.question = question; self.window = window; self.links = links; self.stop = stop
    }

    /// "fans 4,100 rpm ← 91 °C ← Spotify 114% of a core", then the stop if there is one.
    public var text: String {
        let chain = links.map(\.text).joined(separator: " ← ")
        guard let stop else { return chain }
        return chain.isEmpty ? stop.text : chain + ". " + stop.text
    }
}

/// Settings for the cause chains.
public struct WhySettings: Sendable, Equatable, Codable {
    /// How far back "slow" and "hot" look.
    public var window: TimeInterval = 600
    /// How far back "battery" looks.
    public var batteryWindow: TimeInterval = 1_800
    /// How far back "disk" looks.
    public var diskWindow: TimeInterval = 6 * 3_600
    /// Fewest recorded seconds in the window before anything is said, as a share of the window.
    public var minimumCoverage: Double = 0.5
    /// A CPU temperature at or above this counts as hot (with thermal state fair or worse).
    public var hotCelsius: Double = 80
    /// Busy cores as a share of all cores at or above which the CPU counts as saturated.
    public var saturatedShare: Double = 0.8
    /// Share an owner must have of the resource to be named as its cause.
    public var ownerShare: Double = 0.25
    /// Share of system power an owner must draw to be named as the battery's cause.
    public var powerShare: Double = 0.15
    /// Smallest fall in charge that counts as draining (a fraction).
    public var drainFraction: Double = 0.01
    /// Smallest fall in free space that counts as filling, in bytes.
    public var diskLossBytes: Double = 1e9
    /// Product defaults.
    public init() {}
}

/// Builds cause chains by explicit rules over recorded history.
public enum Why {
    /// Answers one question as of `context.now`.
    public static func chain(_ question: WhyQuestion, context c: RuleContext, settings s: WhySettings = WhySettings()) async throws -> CauseChain {
        switch question {
        case .hot: try await hot(c, s)
        case .slow: try await slow(c, s)
        case .battery: try await battery(c, s)
        case .disk: try await disk(c, s)
        }
    }

    static func window(_ c: RuleContext, _ seconds: TimeInterval) -> TimeRange {
        TimeRange(start: c.now.addingTimeInterval(-seconds), end: c.now)
    }

    static func notEnough(_ covered: Double, _ window: TimeRange, _ s: WhySettings, what: String) -> ChainStop? {
        let need = window.duration * s.minimumCoverage
        if covered <= 0 { return ChainStop(kind: .notEnoughData, text: "No \(what) recorded in the last \(Format.duration(seconds: window.duration)).", facts: []) }
        if covered < need {
            return ChainStop(kind: .notEnoughData,
                             text: "Only \(Format.duration(seconds: covered)) of \(what) recorded in the last "
                                 + "\(Format.duration(seconds: window.duration)); \(Format.duration(seconds: need)) are needed.",
                             facts: [Fact("recorded", covered, .seconds, range: window)])
        }
        return nil
    }

    /// The top CPU owner over a window, linked only if it holds `ownerShare` of busy CPU.
    static func cpuOwner(_ c: RuleContext, _ s: WhySettings, _ w: TimeRange, busy: SeriesTotals) async throws -> (CauseLink?, ChainStop?) {
        let owners = try await c.history.ownerTotals(.cpuTime, in: w.interval, limit: 3)
        guard let top = owners.owners.first, let owner = top.owner, top.sum > 0 else {
            return (nil, ChainStop(kind: .notEnoughData, text: "No per-owner CPU recorded in that stretch.", facts: []))
        }
        let base = busy.sum > 0 ? Double(busy.sum) : Double(owners.total)
        let share = base > 0 ? Double(top.sum) / base : 0
        let facts = [Fact("\(owner.name) average", top.average, .shareOfCore, range: w),
                     Fact("share of busy CPU", min(1, share), .fraction, range: w, estimated: true)]
        guard share >= s.ownerShare else {
            return (nil, ChainStop(kind: .notSupported,
                                   text: "No single owner stands out: the busiest, \(owner.name), did \(FactFormat.text(min(1, share), .fraction)) of the CPU work.",
                                   facts: facts))
        }
        let link = CauseLink(text: "\(owner.name) \(facts[0].text) over \(Format.duration(seconds: w.duration))", owner: owner,
                             facts: facts, evidence: Evidence(range: w, series: [SeriesDescriptor.cpuTotal.key], measures: [.cpuTime]))
        return (link, nil)
    }

    // MARK: Hot

    static func hot(_ c: RuleContext, _ s: WhySettings) async throws -> CauseChain {
        let w = window(c, s.window)
        var chain = CauseChain(question: .hot, window: w, links: [], stop: nil)
        let temperature = try await c.history.totals(.cpuTemperature, in: w.interval)
        if let stop = notEnough(temperature.coveredSeconds, w, s, what: "CPU temperature") { chain.stop = stop; return chain }
        let pressure = try await c.history.totals(.thermalPressure, in: w.interval)
        let fans = try await c.history.totals(InsightSeries.fanSpeed, in: w.interval)
        if let rpm = fans.average, rpm > 0 {
            let facts = [Fact("fans average", rpm, .rpm, range: w), Fact("fans fastest", fans.peak ?? rpm, .rpm, at: fans.peakAt)]
            chain.links.append(CauseLink(text: "fans \(facts[0].text)", owner: nil, facts: facts,
                                         evidence: Evidence(range: w, series: [InsightSeries.fanSpeed.key])))
        }
        let hottest = temperature.peak ?? 0
        let state = pressure.peak ?? 0
        var facts = [Fact("CPU average", temperature.average ?? 0, .celsius, range: w),
                     Fact("CPU hottest", hottest, .celsius, at: temperature.peakAt)]
        if pressure.sampleCount > 0 { facts.append(Fact("highest thermal level", state, .level, range: w)) }
        let tempLink = CauseLink(text: "CPU \(facts[1].text)", owner: nil, facts: facts,
                                 evidence: Evidence(range: w, series: [SeriesDescriptor.cpuTemperature.key, SeriesDescriptor.thermalPressure.key]))
        chain.links.append(tempLink)
        guard hottest >= s.hotCelsius || state >= 1 else {
            // A thermal state that was not recorded is unknown, not nominal.
            let thermalText = pressure.sampleCount > 0 ? " and the thermal state stayed nominal" : "; the thermal state was not recorded"
            chain.stop = ChainStop(kind: .noProblem,
                                   text: "Not hot: the CPU reached \(facts[1].text) at most\(thermalText).",
                                   facts: facts)
            return chain
        }
        let busy = try await c.history.totals(.cpuTotal, in: w.interval)
        let (link, stop) = try await cpuOwner(c, s, w, busy: busy)
        if let link { chain.links.append(link) }
        chain.stop = stop
        return chain
    }

    // MARK: Slow

    static func slow(_ c: RuleContext, _ s: WhySettings) async throws -> CauseChain {
        let w = window(c, s.window)
        var chain = CauseChain(question: .slow, window: w, links: [], stop: nil)
        let busy = try await c.history.totals(.cpuTotal, in: w.interval)
        if let stop = notEnough(busy.coveredSeconds, w, s, what: "CPU activity") { chain.stop = stop; return chain }
        let pressure = try await c.history.series(.memoryPressure, in: w.interval, step: 60)
        let pressured = pressure.points.filter { $0.maximum >= 1 }
        let thermal = try await c.history.totals(.thermalPressure, in: w.interval)
        let busyCores = busy.average ?? 0
        let busyShare = busyCores / Double(c.coreCount)

        if !pressured.isEmpty {
            let level = pressured.map(\.maximum).max() ?? 1
            let minutes = pressured.reduce(0) { $0 + $1.width }
            let facts = [Fact("highest memory pressure", level, .level, range: w), Fact("minutes under pressure", minutes, .seconds, range: w)]
            chain.links.append(CauseLink(text: "memory pressure \(level >= 2 ? "critical" : "warning") for \(Format.duration(seconds: minutes))",
                                         owner: nil, facts: facts, evidence: Evidence(range: w, series: [SeriesDescriptor.memoryPressure.key])))
            let swap = try await c.history.series(.swapUsed, in: w.interval, step: 60)
            if let first = swap.points.first, let last = swap.points.last, last.average > first.average {
                let swapFacts = [Fact("swap", last.average, .bytes, at: last.start), Fact("swap grew by", last.average - first.average, .bytes, range: w)]
                chain.links.append(CauseLink(text: "swap \(swapFacts[0].text) (+\(FactFormat.text(last.average - first.average, .bytes)))",
                                             owner: nil, facts: swapFacts, evidence: Evidence(range: w, series: [SeriesDescriptor.swapUsed.key])))
            }
            let used = try await c.history.totals(.memoryUsed, in: w.interval)
            let owners = try await c.history.ownerTotals(.memory, in: w.interval, limit: 3)
            guard let top = owners.owners.first, let owner = top.owner, let usedAverage = used.average, usedAverage > 0 else {
                chain.stop = ChainStop(kind: .notEnoughData, text: "No per-owner memory recorded in that stretch.", facts: [])
                return chain
            }
            let share = top.average / usedAverage
            let ownerFacts = [Fact("\(owner.name) memory", top.average, .bytes, range: w),
                              Fact("share of memory used", share, .fraction, range: w, estimated: true)]
            guard share >= s.ownerShare else {
                chain.stop = ChainStop(kind: .notSupported,
                                       text: "Memory is spread out: the largest owner, \(owner.name), holds \(ownerFacts[1].text) of memory in use.",
                                       facts: ownerFacts)
                return chain
            }
            chain.links.append(CauseLink(text: "\(owner.name) \(ownerFacts[0].text)", owner: owner, facts: ownerFacts,
                                         evidence: Evidence(range: w, series: [SeriesDescriptor.memoryUsed.key], measures: [.memory])))
            return chain
        }

        if busyShare >= s.saturatedShare {
            let facts = [Fact("busy cores", busyCores, .cores, range: w), Fact("share of all cores", busyShare, .fraction, range: w)]
            chain.links.append(CauseLink(text: "CPU \(facts[1].text) busy (\(Format.fixed(busyCores, decimals: 1)) of \(c.coreCount) cores)",
                                         owner: nil, facts: facts, evidence: Evidence(range: w, series: [SeriesDescriptor.cpuTotal.key])))
            let (link, stop) = try await cpuOwner(c, s, w, busy: busy)
            if let link { chain.links.append(link) }
            chain.stop = stop
            return chain
        }

        if let state = thermal.peak, state >= 2 {
            let facts = [Fact("highest thermal level", state, .level, range: w)]
            chain.links.append(CauseLink(text: "thermal state \(state >= 3 ? "critical" : "serious") (throttling)", owner: nil, facts: facts,
                                         evidence: Evidence(range: w, series: [SeriesDescriptor.thermalPressure.key])))
            let (link, stop) = try await cpuOwner(c, s, w, busy: busy)
            if let link { chain.links.append(link) }
            chain.stop = stop
            return chain
        }

        var facts = [Fact("busy CPU", busyShare, .fraction, range: w)]
        if thermal.sampleCount > 0 { facts.append(Fact("highest thermal level", thermal.peak ?? 0, .level, range: w)) }
        let pressureText = pressure.points.isEmpty ? "memory pressure not recorded" : "memory pressure normal"
        let thermalText = thermal.sampleCount > 0 ? "no throttling" : "thermal state not recorded"
        chain.stop = ChainStop(kind: .noProblem,
                               text: "No measured cause in the last \(Format.duration(seconds: w.duration)): CPU \(facts[0].text) busy, "
                                   + "\(pressureText), \(thermalText).",
                               facts: facts)
        return chain
    }

    // MARK: Battery

    static func battery(_ c: RuleContext, _ s: WhySettings) async throws -> CauseChain {
        let w = window(c, s.batteryWindow)
        var chain = CauseChain(question: .battery, window: w, links: [], stop: nil)
        let charge = try await c.history.series(.batteryCharge, in: w.interval, step: 60)
        let covered = charge.points.reduce(0) { $0 + $1.coveredSeconds }
        if let stop = notEnough(covered, w, s, what: "battery charge") { chain.stop = stop; return chain }
        guard let first = charge.points.first, let last = charge.points.last else { return chain }
        let drop = first.average - last.average
        let span = TimeRange(start: first.start, end: min(last.end, c.now))
        let rate = -drop / max(span.duration, 60) * 3_600
        let chargeFacts = [Fact("from", first.average, .fraction, range: TimeRange(start: first.start, end: first.end)),
                           Fact("to", last.average, .fraction, range: TimeRange(start: last.start, end: last.end)),
                           Fact("rate", rate, .fractionPerHour, range: span)]
        guard drop >= s.drainFraction else {
            chain.stop = ChainStop(kind: .noProblem,
                                   text: "Not draining: charge went from \(chargeFacts[0].text) to \(chargeFacts[1].text) "
                                       + "in \(Format.duration(seconds: span.duration)).",
                                   facts: chargeFacts)
            return chain
        }
        chain.links.append(CauseLink(text: "battery \(chargeFacts[2].text) (\(chargeFacts[0].text) → \(chargeFacts[1].text))", owner: nil,
                                     facts: chargeFacts, evidence: Evidence(range: span, series: [SeriesDescriptor.batteryCharge.key])))
        let system = try await c.history.totals(.systemEnergy, in: span.interval)
        guard let watts = system.average, system.sampleCount > 0, system.sum > 0 else {
            chain.stop = ChainStop(kind: .notEnoughData, text: "System power was not recorded, so no owner can be weighed against it.", facts: [])
            return chain
        }
        let powerFacts = [Fact("system power", watts, .watts, range: span, estimated: system.estimated)]
        chain.links.append(CauseLink(text: "system \(powerFacts[0].text)", owner: nil, facts: powerFacts,
                                     evidence: Evidence(range: span, series: [SeriesDescriptor.systemEnergy.key])))
        let owners = try await c.history.ownerTotals(.energy, in: span.interval, limit: 3)
        guard let top = owners.owners.first, let owner = top.owner, top.sum > 0 else {
            chain.stop = ChainStop(kind: .notEnoughData, text: "No per-owner energy recorded in that stretch.", facts: [])
            return chain
        }
        let share = Double(top.sum) / Double(system.sum)
        let ownerFacts = [Fact("\(owner.name) power", top.average, .watts, range: span),
                          Fact("share of system power", share, .fraction, range: span, estimated: true)]
        guard share >= s.powerShare else {
            chain.stop = ChainStop(kind: .notSupported,
                                   text: "No owner stands out: the largest, \(owner.name), drew \(ownerFacts[1].text) of system power; "
                                       + "the rest is the display, GPU, memory and other hardware outside per-process CPU energy.",
                                   facts: ownerFacts)
            return chain
        }
        chain.links.append(CauseLink(text: "\(owner.name) \(ownerFacts[0].text) (\(ownerFacts[1].text))", owner: owner, facts: ownerFacts,
                                     evidence: Evidence(range: span, series: [SeriesDescriptor.systemEnergy.key], measures: [.energy])))
        return chain
    }

    // MARK: Disk

    static func disk(_ c: RuleContext, _ s: WhySettings) async throws -> CauseChain {
        let w = window(c, s.diskWindow)
        var chain = CauseChain(question: .disk, window: w, links: [], stop: nil)
        let free = try await c.history.series(InsightSeries.diskAvailable, in: w.interval, step: 60)
        guard let first = free.points.first, let last = free.points.last, last.end.timeIntervalSince(first.start) >= 1_800 else {
            chain.stop = ChainStop(kind: .notEnoughData,
                                   text: free.points.isEmpty ? "Free disk space is not recorded."
                                       : "Less than 30 m of free disk space recorded.", facts: [])
            return chain
        }
        let span = TimeRange(start: first.start, end: min(last.end, c.now))
        let loss = first.average - last.average
        let freeFacts = [Fact("free now", last.average, .diskBytes, at: last.start), Fact("lost", loss, .diskBytes, range: span)]
        guard loss >= s.diskLossBytes else {
            chain.stop = ChainStop(kind: .noProblem,
                                   text: "Not filling: \(freeFacts[0].text) free, \(FactFormat.text(-loss, .diskBytes)) "
                                       + "in \(Format.duration(seconds: span.duration)).",
                                   facts: freeFacts)
            return chain
        }
        chain.links.append(CauseLink(text: "\(freeFacts[0].text) free, −\(FactFormat.text(loss, .diskBytes)) in \(Format.duration(seconds: span.duration))",
                                     owner: nil, facts: freeFacts, evidence: Evidence(range: span, series: [InsightSeries.diskAvailable.key])))
        let written = try await c.history.totals(.diskWrite, in: span.interval)
        guard written.sampleCount > 0, written.sum > 0 else {
            chain.stop = ChainStop(kind: .notEnoughData, text: "Disk writes were not recorded in that stretch.", facts: [])
            return chain
        }
        let writeFacts = [Fact("written", Double(written.sum), .transferBytes, range: span)]
        chain.links.append(CauseLink(text: "\(writeFacts[0].text) written", owner: nil, facts: writeFacts,
                                     evidence: Evidence(range: span, series: [SeriesDescriptor.diskWrite.key])))
        let owners = try await c.history.ownerTotals(.diskWrite, in: span.interval, limit: 3)
        guard let top = owners.owners.first, let owner = top.owner, top.sum > 0, owners.total > 0 else {
            chain.stop = ChainStop(kind: .notEnoughData, text: "No per-owner disk writes recorded in that stretch.", facts: [])
            return chain
        }
        let share = Double(top.sum) / Double(owners.total)
        let ownerFacts = [Fact("\(owner.name) wrote", Double(top.sum), .transferBytes, range: span),
                          Fact("share of writes by owners", share, .fraction, range: span)]
        guard share >= s.ownerShare else {
            chain.stop = ChainStop(kind: .notSupported,
                                   text: "Writes are spread out: the largest writer, \(owner.name), wrote \(ownerFacts[1].text) of them.",
                                   facts: ownerFacts)
            return chain
        }
        chain.links.append(CauseLink(text: "\(owner.name) wrote \(ownerFacts[0].text.replacingOccurrences(of: "≈ ", with: "")) (\(ownerFacts[1].text))",
                                     owner: owner, facts: ownerFacts,
                                     evidence: Evidence(range: span, series: [SeriesDescriptor.diskWrite.key], measures: [.diskWrite])))
        return chain
    }
}
