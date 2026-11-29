import Foundation
import Testing
import SightglassEngine
import SightglassHistory
@testable import SightglassInsights

/// 2027-01-15 08:00:00 UTC, aligned to an hour so steps are easy to state.
let epoch = Date(timeIntervalSince1970: 1_800_000_000)
let utc = TimeZone(identifier: "UTC") ?? .gmt
let gib = 1_073_741_824.0
let mib = 1_048_576.0

func minutes(_ m: Double) -> TimeInterval { m * 60 }
func at(_ m: Double) -> Date { epoch.addingTimeInterval(m * 60) }

func app(_ name: String, kind: OwnerKind = .app) -> Owner {
    Owner(id: OwnerID(kind: kind, key: "test.\(name.lowercased())"), name: name)
}

/// Deterministic generator so shuffles replay exactly.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Builds synthetic histories. Values are in the store's integer units; each sample's time
/// is just before the end of its window, so it lands in the window's own bucket.
struct Synth {
    var vitals: [VitalsSample] = []
    var usage: [UsageSample] = []
    var gaps: [Gap] = []
    var markers: [Marker] = []

    /// A gauge level, in display units converted to the descriptor's unit.
    static func gauge(_ d: SeriesDescriptor, _ display: Double) -> SeriesValue {
        SeriesValue(d, Int64((display * d.unit.displayDivisor).rounded()))
    }

    /// A counter amount for a window of `seconds`, from a rate in display units (cores, watts, bytes/s).
    static func counter(_ d: SeriesDescriptor, rate: Double, seconds: Double) -> SeriesValue {
        SeriesValue(d, Int64((rate * d.unit.displayDivisor * seconds).rounded()))
    }

    /// Vitals every `every` seconds over `[start, start + seconds)`.
    mutating func series(from start: Date, seconds: Int, every: Int = 1, _ values: (Int) -> [SeriesValue]) {
        var i = 0
        while i < seconds {
            let v = values(i)
            if !v.isEmpty {
                vitals.append(VitalsSample(time: start.addingTimeInterval(Double(i + every) - 0.25),
                                           durationNanoseconds: Int64(every) * 1_000_000_000, values: v))
            }
            i += every
        }
    }

    /// One gauge at a level given per second offset (display units).
    mutating func gauge(_ d: SeriesDescriptor, from start: Date, seconds: Int, every: Int = 1, _ level: (Int) -> Double?) {
        series(from: start, seconds: seconds, every: every) { i in level(i).map { [Synth.gauge(d, $0)] } ?? [] }
    }

    /// Owner usage every `every` seconds. `rates` gives each owner's rates in display units:
    /// cores for CPU, watts for energy, bytes per second for traffic, bytes for memory.
    mutating func owners(from start: Date, seconds: Int, every: Int = 5,
                         worktrees: (Int) -> [WorktreeReading] = { _ in [] },
                         _ rates: (Int) -> [(Owner, [OwnerMeasure: Double])]) {
        var i = 0
        while i < seconds {
            let built = rates(i).map { owner, measures -> OwnerReading in
                var values: [OwnerMeasure: OwnerValue] = [:]
                for (measure, value) in measures {
                    let scaled = measure == .memory ? value : value * Double(every) * (measure.unit == .bytes ? 1 : 1e9)
                    values[measure] = OwnerValue(Int64(scaled.rounded()))
                }
                return OwnerReading(owner: owner, values: values)
            }
            if built.isEmpty { i += every; continue }
            usage.append(UsageSample(time: start.addingTimeInterval(Double(i + every) - 0.25),
                                     durationNanoseconds: Int64(every) * 1_000_000_000, owners: built, worktrees: worktrees(i)))
            i += every
        }
    }

    mutating func gap(_ start: Date, _ end: Date, _ reason: GapReason = .sleep) { gaps.append(Gap(start: start, end: end, reason: reason)) }

    /// Writes everything into a fresh in-memory store, optionally in a shuffled order.
    func build(shuffleSeed: UInt64? = nil) async -> InMemoryHistory {
        let history = InMemoryHistory()
        var v = vitals, u = usage
        if let seed = shuffleSeed {
            var rng = SplitMix64(seed: seed)
            v.shuffle(using: &rng)
            u.shuffle(using: &rng)
        }
        for sample in v { await history.record(sample) }
        for sample in u { await history.record(sample) }
        for gap in gaps { await history.recordGap(gap) }
        for marker in markers { await history.addMarker(marker) }
        await history.flush()
        return history
    }
}

func context(_ history: any HistoryQuerying, now: Date, thresholds: InsightThresholds = InsightThresholds(),
             holdings: [DiskHolding] = []) -> RuleContext {
    RuleContext(history: history, now: now, thresholds: thresholds, timeZone: utc, coreCount: 11, diskHoldings: holdings)
}

func run(_ rule: FindingRule, _ synth: Synth, now: Date, thresholds: InsightThresholds = InsightThresholds(),
         holdings: [DiskHolding] = []) async throws -> RuleResult {
    let history = await synth.build()
    return try await Rules.run(rule, context(history, now: now, thresholds: thresholds, holdings: holdings))
}

extension Finding {
    func fact(_ label: String) -> Fact? { facts.first { $0.label == label } }
}
