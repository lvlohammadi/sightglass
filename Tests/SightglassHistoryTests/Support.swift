import Foundation
import Synchronization
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

/// Deterministic generator so property tests replay exactly.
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

/// A folder under the system temporary directory, removed when the test ends.
final class TemporaryFolder {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sightglass-history-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    var database: URL { url.appendingPathComponent("history.sqlite") }
}

/// Small tiers so a few simulated hours pass through every tier.
enum TestTiers {
    static let vitals = TierLadder([
        Tier(widthSeconds: 1, retentionSeconds: 120),
        Tier(widthSeconds: 10, retentionSeconds: 600),
        Tier(widthSeconds: 60, retentionSeconds: 1_800),
        Tier(widthSeconds: 300, retentionSeconds: 3_600),
    ])!
    static let owners = TierLadder([
        Tier(widthSeconds: 5, retentionSeconds: 120),
        Tier(widthSeconds: 60, retentionSeconds: 600),
        Tier(widthSeconds: 300, retentionSeconds: 1_800),
        Tier(widthSeconds: 900, retentionSeconds: 3_600),
    ])!
}

func configuration(_ folder: TemporaryFolder, tiers small: Bool = true, topOwners: Int = 10,
                   cap: Int64 = 200 * 1_024 * 1_024) -> HistoryConfiguration {
    HistoryConfiguration(fileURL: folder.database,
                         vitalsTiers: small ? TestTiers.vitals : .vitals,
                         ownerTiers: small ? TestTiers.owners : .owners,
                         topOwners: topOwners, storageCapBytes: cap)
}

/// A fixed starting instant, aligned to an hour, so expected buckets are easy to state.
let epoch = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00:00 UTC

func owner(_ index: Int, kind: OwnerKind = .app) -> Owner {
    Owner(id: OwnerID(kind: kind, key: "owner.\(index)"), name: "Owner \(index)")
}

/// A clock the test moves by hand.
final class FakeClock: HistoryClock {
    private struct State { var wall: Date; var continuous: UInt64; var awake: UInt64 }
    private let state: Mutex<State>
    init(wall: Date = epoch) { state = Mutex(State(wall: wall, continuous: 1_000_000_000_000, awake: 1_000_000_000_000)) }
    func wallNow() -> Date { state.withLock { $0.wall } }
    func continuousNanoseconds() -> UInt64 { state.withLock { $0.continuous } }
    func awakeNanoseconds() -> UInt64 { state.withLock { $0.awake } }
    /// Time passes with the Mac awake.
    func advance(_ seconds: Double) {
        state.withLock {
            $0.wall = $0.wall.addingTimeInterval(seconds)
            $0.continuous += UInt64(seconds * 1e9)
            $0.awake += UInt64(seconds * 1e9)
        }
    }
    /// The Mac sleeps: wall and continuous time pass, awake time does not.
    func sleep(_ seconds: Double) {
        state.withLock {
            $0.wall = $0.wall.addingTimeInterval(seconds)
            $0.continuous += UInt64(seconds * 1e9)
        }
    }
    /// Someone changes the wall clock; no time passes.
    func setWall(by seconds: Double) {
        state.withLock { $0.wall = $0.wall.addingTimeInterval(seconds) }
    }
}

/// A snapshot with the given CPU share and nothing else available.
func snapshot(cpu: Double, attribution: Attribution? = nil, sequence: UInt64 = 0, thermal: ThermalPressure = .nominal) -> Snapshot {
    let machine = MachineInfo(modelIdentifier: "Mac15,6", modelName: "MacBook Pro", chip: "Apple M3 Pro", osVersion: "27.2.1",
                              memoryBytes: 18 << 30, performanceCores: 5, efficiencyCores: 6, bootTime: nil)
    var cpuVitals = CPUVitals.unavailable("test")
    cpuVitals.total = .measured(cpu)
    var thermalVitals = ThermalVitals.unavailable("test")
    thermalVitals.pressure = .measured(thermal)
    return Snapshot(sequence: 0, timestamp: Date(), machine: machine, cpu: cpuVitals,
                    memory: .unavailable("test", totalBytes: 18 << 30), network: .unavailable("test"),
                    gpu: .unavailable("test"), disk: .unavailable("test"), battery: .unavailable("test"),
                    thermal: thermalVitals, attribution: attribution, attributionSequence: sequence, selfCost: .unknown)
}

/// Random vitals samples about one second apart with jitter, for `seconds` of time.
func randomVitals(seed: UInt64, start: Date = epoch, seconds: Int, series: [SeriesDescriptor]) -> [VitalsSample] {
    var rng = SplitMix64(seed: seed)
    var samples: [VitalsSample] = []
    var t = 0.0
    while t < Double(seconds) {
        let step = Double.random(in: 0.7...1.3, using: &rng)
        t += step
        let values = series.compactMap { d -> SeriesValue? in
            // About 3% of values are unavailable and left out.
            guard Int.random(in: 0..<100, using: &rng) >= 3 else { return nil }
            switch d.kind {
            case .counter: return SeriesValue(d, Int64.random(in: 0...11_000_000_000, using: &rng), estimated: Bool.random(using: &rng) && Bool.random(using: &rng))
            case .gauge: return SeriesValue(d, Int64.random(in: 0...18_000_000_000, using: &rng))
            }
        }
        samples.append(VitalsSample(time: start.addingTimeInterval(t), durationNanoseconds: Int64(step * 1e9), values: values))
    }
    return samples
}

/// Random usage samples 2 to 5 seconds apart, each with `owners` owners drawn from a larger pool.
func randomUsage(seed: UInt64, start: Date = epoch, seconds: Int, pool: Int = 40, owners: Int = 25) -> [UsageSample] {
    var rng = SplitMix64(seed: seed)
    var samples: [UsageSample] = []
    var t = 0.0
    while t < Double(seconds) {
        let step = Double.random(in: 2...5, using: &rng)
        t += step
        var chosen = Set<Int>()
        while chosen.count < min(owners, pool) { chosen.insert(Int.random(in: 0..<pool, using: &rng)) }
        let readings = chosen.sorted().map { index -> OwnerReading in
            // Skewed: low indices are busier, so the top owners are mostly stable.
            let weight = Int64(pool - index)
            var values: [OwnerMeasure: OwnerValue] = [
                .cpuTime: OwnerValue(weight * Int64.random(in: 0...50_000_000, using: &rng)),
                .diskRead: OwnerValue(Int64.random(in: 0...1_000_000, using: &rng)),
                .memory: OwnerValue(weight * Int64.random(in: 1_000_000...50_000_000, using: &rng)),
            ]
            if Int.random(in: 0..<10, using: &rng) > 0 {
                values[.energy] = OwnerValue(weight * Int64.random(in: 0...3_000_000_000, using: &rng), estimated: index % 7 == 0)
            }
            return OwnerReading(owner: owner(index), values: values)
        }
        samples.append(UsageSample(time: start.addingTimeInterval(t), durationNanoseconds: Int64(step * 1e9), owners: readings))
    }
    return samples
}

extension Array where Element == VitalsSample {
    /// Exact raw sum of one series over samples whose finest bucket starts in `[from, to)`.
    func rawSum(_ key: SeriesKey, bucketWidth: Int64 = 1_000, from: Int64 = .min, to: Int64 = .max) -> Int64 {
        var total: Int64 = 0
        for sample in self {
            let start = TimeMath.alignDown(TimeMath.milliseconds(sample.time), bucketWidth)
            guard start >= from, start < to else { continue }
            for value in sample.values where value.descriptor.key == key { total += value.value }
        }
        return total
    }
}

extension Array where Element == UsageSample {
    /// Exact raw sum of one measure over every owner in samples whose finest bucket starts in `[from, to)`.
    func rawTotal(_ measure: OwnerMeasure, bucketWidth: Int64 = 5_000, from: Int64 = .min, to: Int64 = .max) -> Int64 {
        var total: Int64 = 0
        for sample in self {
            let start = TimeMath.alignDown(TimeMath.milliseconds(sample.time), bucketWidth)
            guard start >= from, start < to else { continue }
            for reading in sample.owners { total += reading.values[measure]?.value ?? 0 }
        }
        return total
    }

    /// Exact raw sum per owner key.
    func rawPerOwner(_ measure: OwnerMeasure) -> [String: Int64] {
        var sums: [String: Int64] = [:]
        for sample in self {
            for reading in sample.owners { sums[reading.owner.id.key, default: 0] += reading.values[measure]?.value ?? 0 }
        }
        return sums
    }
}

/// A range wide enough to hold everything in a test.
let everything = DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 4_000_000_000))
