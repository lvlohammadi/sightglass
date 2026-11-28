import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

/// Where each tier's data lives after maintenance at `newest`: tier k holds bucket starts in
/// `[spans[k].from, spans[k].to)`.
func tierSpans(_ ladder: TierLadder, newest: Int64) -> [(from: Int64, to: Int64)] {
    let tiers = ladder.tiers
    var cutoffs: [Int64] = []
    for k in 0..<(tiers.count - 1) {
        cutoffs.append(TimeMath.alignDown(newest - tiers[k].retentionMilliseconds, tiers[k + 1].widthMilliseconds))
    }
    let last = tiers[tiers.count - 1]
    cutoffs.append(TimeMath.alignDown(newest - last.retentionMilliseconds, last.widthMilliseconds))
    var spans: [(Int64, Int64)] = [(cutoffs[0], .max)]
    for k in 1..<tiers.count { spans.append((cutoffs[k], cutoffs[k - 1])) }
    return spans
}

func interval(_ from: Int64, _ to: Int64) -> DateInterval {
    DateInterval(start: TimeMath.date(from), end: TimeMath.date(min(to, 4_000_000_000_000)))
}

@Suite("Exactness: sums of buckets equal sums of raw samples at every tier")
struct ExactnessTests {
    static let series: [SeriesDescriptor] = [.cpuTotal, .systemEnergy, .networkIn, .memoryUsed, .cpuTemperature]

    /// Feeds both stores the same samples, running maintenance every simulated minute.
    static func feed(_ vitals: [VitalsSample], _ usage: [UsageSample], store: HistoryStore,
                     memory: InMemoryHistory) async {
        var merged: [(Date, Int, Int)] = vitals.indices.map { (vitals[$0].time, 0, $0) }
        merged += usage.indices.map { (usage[$0].time, 1, $0) }
        merged.sort { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }
        var lastMaintenance = merged.first?.0 ?? epoch
        for (time, kind, index) in merged {
            if kind == 0 {
                await store.record(vitals[index]); await memory.record(vitals[index])
            } else {
                await store.record(usage[index]); await memory.record(usage[index])
            }
            if time.timeIntervalSince(lastMaintenance) >= 60 {
                lastMaintenance = time
                await store.maintain(); await memory.maintain()
            }
        }
        await store.flush(); await memory.flush()
        await store.maintain(); await memory.maintain()
    }

    @Test(arguments: [UInt64(1), 2, 3])
    func vitalsSumsAreExactInEveryTier(seed: UInt64) async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        let memory = InMemoryHistory(vitalsTiers: TestTiers.vitals, ownerTiers: TestTiers.owners)
        let samples = randomVitals(seed: seed, seconds: 7_200, series: Self.series)
        await Self.feed(samples, [], store: store, memory: memory)
        let reader = try await store.makeReader()

        let newest = try #require(samples.last.map { TimeMath.milliseconds($0.time) })
        let spans = tierSpans(TestTiers.vitals, newest: newest)
        // The last tier has dropped data, so the oldest kept bucket is the last span's start.
        for descriptor in Self.series {
            for (level, span) in spans.enumerated() {
                let expected = samples.rawSum(descriptor.key, from: span.from, to: span.to)
                let fromStore = try await reader.totals(descriptor, in: interval(span.from, span.to))
                let fromMemory = try await memory.totals(descriptor, in: interval(span.from, span.to))
                #expect(fromStore.sum == expected, "store \(descriptor.key) tier \(level)")
                #expect(fromMemory.sum == expected, "memory \(descriptor.key) tier \(level)")
                #expect(fromStore == fromMemory)
            }
            let kept = samples.rawSum(descriptor.key, from: spans[spans.count - 1].from)
            #expect(try await store.storedSum(descriptor.key) == kept)
            #expect(await memory.storedSum(descriptor.key) == kept)
        }
        // Each tier really holds its width: row counts never exceed the span divided by the width.
        let counts = try await store.rowCounts()
        for (level, span) in spans.enumerated() where level > 0 {
            let width = TestTiers.vitals.tiers[level].widthMilliseconds
            #expect(counts.vitals[level] <= Int((span.to - span.from) / width) * Self.series.count)
            #expect(counts.vitals[level] > 0)
        }
    }

    @Test(arguments: [UInt64(11), 12, 13])
    func ownerSumsAreExactAndOwnersPlusOtherEqualTotal(seed: UInt64) async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, topOwners: 6))
        let memory = InMemoryHistory(vitalsTiers: TestTiers.vitals, ownerTiers: TestTiers.owners, topOwners: 6)
        let samples = randomUsage(seed: seed, seconds: 7_200)
        await Self.feed([], samples, store: store, memory: memory)
        let reader = try await store.makeReader()

        #expect(try await store.verify().isEmpty)
        for measure in OwnerMeasure.allCases {
            for (level, intervals) in await memory.intervals(measure).enumerated() {
                for (t, slots) in intervals {
                    let parts = slots.filter { $0.key >= 0 }.values.map(\.sum).reduce(0, +)
                    #expect(parts == slots[OwnerSlot.total]?.sum, "memory \(measure) tier \(level) t \(t)")
                    #expect(slots.keys.filter { $0 > 0 }.count <= 6)
                }
            }
        }

        let newest = try #require(samples.last.map { TimeMath.milliseconds($0.time) })
        let spans = tierSpans(TestTiers.owners, newest: newest)
        for measure in [OwnerMeasure.cpuTime, .energy, .diskRead, .memory] {
            for (level, span) in spans.enumerated() {
                let expected = samples.rawTotal(measure, from: span.from, to: span.to)
                let fromStore = try await reader.ownerTotals(measure, in: interval(span.from, span.to), limit: 6)
                let fromMemory = try await memory.ownerTotals(measure, in: interval(span.from, span.to), limit: 6)
                #expect(fromStore.total == expected, "store \(measure) tier \(level)")
                #expect(fromStore == fromMemory)
                let listed = fromStore.owners.map(\.sum).reduce(0, +) + (fromStore.other?.sum ?? 0)
                #expect(listed == fromStore.total)
            }
            #expect(try await store.storedUsageTotal(measure) == samples.rawTotal(measure, from: spans[spans.count - 1].from))
        }
    }

    @Test func perOwnerSumsAreExactWhenEveryOwnerFits() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, topOwners: 50))
        let memory = InMemoryHistory(vitalsTiers: TestTiers.vitals, ownerTiers: TestTiers.owners, topOwners: 50)
        // Under an hour, so nothing is dropped by the last tier.
        let samples = randomUsage(seed: 21, seconds: 3_000)
        await Self.feed([], samples, store: store, memory: memory)
        let reader = try await store.makeReader()
        let expected = samples.rawPerOwner(.cpuTime).filter { $0.value > 0 }
        let totals = try await reader.ownerTotals(.cpuTime, in: everything, limit: 100)
        #expect(Dictionary(uniqueKeysWithValues: totals.owners.compactMap { o in o.owner.map { ($0.id.key, o.sum) } }) == expected)
        #expect(totals.other == nil)
        #expect(totals.total == samples.rawTotal(.cpuTime))
    }

    @Test func sixHundredProcessesReduceToTopNPlusOtherWithExactTotal() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, topOwners: 10))
        var rng = SplitMix64(seed: 600)
        var samples: [UsageSample] = []
        for tick in 0..<24 {
            let owners = (0..<600).map { i in
                OwnerReading(owner: owner(i), values: [.cpuTime: OwnerValue(Int64.random(in: 0...20_000_000, using: &rng)),
                                                        .memory: OwnerValue(Int64.random(in: 0...900_000_000, using: &rng))])
            }
            samples.append(UsageSample(time: epoch.addingTimeInterval(Double(tick) * 5 + 4.5), durationNanoseconds: 5_000_000_000, owners: owners))
        }
        for s in samples { await store.record(s) }
        await store.flush()
        let reader = try await store.makeReader()
        #expect(try await store.verify().isEmpty)
        let counts = try await store.rowCounts()
        // 24 intervals × 2 measures × (10 owners + other + total).
        #expect(counts.usage[0] == 24 * 2 * 12)
        let totals = try await reader.ownerTotals(.cpuTime, in: everything, limit: 10)
        #expect(totals.total == samples.rawTotal(.cpuTime))
        let ranking = try #require(try await reader.ranking(.cpuTime, at: epoch.addingTimeInterval(7), limit: 10))
        #expect(ranking.owners.count == 10)
        let sum = ranking.owners.map(\.value).reduce(0, +) + ranking.other
        #expect(abs(sum - ranking.total) < 1e-9)
    }
}

@Suite("Downsampling is idempotent and composes")
struct DownsamplingTests {
    @Test func maintainingTwiceEqualsMaintainingOnce() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        for s in randomVitals(seed: 5, seconds: 5_000, series: [.cpuTotal, .memoryUsed]) { await store.record(s) }
        for s in randomUsage(seed: 5, seconds: 5_000) { await store.record(s) }
        await store.flush()
        let first = await store.maintain()
        #expect(first.rolledUpRows > 0)
        let once = try await store.dumpRows()
        let second = await store.maintain()
        #expect(second.rolledUpRows == 0 && second.droppedRows == 0)
        #expect(try await store.dumpRows() == once)
    }

    @Test(arguments: [UInt64(31), 32, 33])
    func seriesRollupThroughTiersEqualsDirectRollup(seed: UInt64) {
        var rng = SplitMix64(seed: seed)
        let rows: [(t: Int64, bucket: SeriesBucket)] = (0..<5_000).map { i in
            let t = Int64(i) * 1_000
            let value = Int64.random(in: 0...1_000_000_000, using: &rng)
            return (t, SeriesBucket.sample(kind: .counter, value: value, durationNanoseconds: Int64.random(in: 1...2_000_000_000, using: &rng),
                                           timeMilliseconds: t + Int64.random(in: 0...999, using: &rng), estimated: Bool.random(using: &rng)))
        }
        let viaTen = Rollup.series(Rollup.series(rows, to: 10_000).map { (t: $0.key, bucket: $0.value) }, to: 60_000)
        let direct = Rollup.series(rows, to: 60_000)
        #expect(viaTen == direct)
        let again = Rollup.series(direct.map { (t: $0.key, bucket: $0.value) }, to: 60_000)
        #expect(again == direct)
        #expect(direct.values.map(\.sum).reduce(0, +) == rows.map(\.bucket.sum).reduce(0, +))
    }

    @Test(arguments: [UInt64(41), 42])
    func usageRollupConservesTotalsAndIsExactWhenOwnersFit(seed: UInt64) {
        var rng = SplitMix64(seed: seed)
        var rows: [(t: Int64, slots: UsageSlots)] = []
        for i in 0..<720 {
            let t = Int64(i) * 5_000
            var slots: UsageSlots = [:]
            var total: UsageBucket?
            for slot in Int64(1)...Int64(30) where Bool.random(using: &rng) {
                let b = UsageBucket.sample(kind: .counter, value: Int64.random(in: 0...100_000, using: &rng) * (31 - slot),
                                           durationNanoseconds: 5_000_000_000, timeMilliseconds: t + 4_000, estimated: false)
                slots[slot] = b
                total.merge(b)
            }
            if let total { slots[OwnerSlot.total] = total }
            rows.append((t, Rollup.trim(slots, topN: 40)))
        }
        // Owners fit: through tiers equals directly, slot for slot.
        let viaMinute = Rollup.usage(Rollup.usage(rows, to: 60_000, topN: 40).map { (t: $0.key, slots: $0.value) }, to: 300_000, topN: 40)
        let direct = Rollup.usage(rows, to: 300_000, topN: 40)
        #expect(viaMinute.mapValues { $0.mapValues(\.sum) } == direct.mapValues { $0.mapValues(\.sum) })
        // Owners trimmed: the per-owner split may differ, the totals and owners + other may not.
        let trimmedVia = Rollup.usage(Rollup.usage(rows, to: 60_000, topN: 5).map { (t: $0.key, slots: $0.value) }, to: 300_000, topN: 5)
        let trimmedDirect = Rollup.usage(rows, to: 300_000, topN: 5)
        for (t, slots) in trimmedVia {
            #expect(slots[OwnerSlot.total]?.sum == trimmedDirect[t]?[OwnerSlot.total]?.sum)
            #expect(slots.filter { $0.key >= 0 }.values.map(\.sum).reduce(0, +) == slots[OwnerSlot.total]?.sum)
            #expect(slots.keys.filter { $0 > 0 }.count <= 5)
        }
        // Trimming an already trimmed interval changes nothing.
        for (_, slots) in trimmedDirect { #expect(Rollup.trim(slots, topN: 5) == slots) }
    }
}
