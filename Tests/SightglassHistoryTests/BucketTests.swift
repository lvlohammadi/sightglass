import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

@Suite("Bucketing arithmetic")
struct BucketTests {
    @Test func alignDownHandlesNegativeTimesAndExactEdges() {
        #expect(TimeMath.alignDown(0, 1_000) == 0)
        #expect(TimeMath.alignDown(999, 1_000) == 0)
        #expect(TimeMath.alignDown(1_000, 1_000) == 1_000)
        #expect(TimeMath.alignDown(-1, 1_000) == -1_000)
        #expect(TimeMath.alignDown(-1_000, 1_000) == -1_000)
        #expect(TimeMath.alignDown(-1_001, 1_000) == -2_000)
        #expect(TimeMath.alignDown(1_800_000_123_456, 900_000) == 1_800_000_000_000 + 0)
    }

    @Test func millisecondsRoundDownAndBucketsAreUTC() {
        let date = Date(timeIntervalSince1970: 1_800_000_000.9999)
        #expect(TimeMath.milliseconds(date) == 1_800_000_000_999)
        // A 15-minute bucket starts on a UTC quarter hour, whatever the time zone.
        let inIndia = TimeZone(identifier: "Asia/Kolkata")
        #expect(inIndia?.secondsFromGMT() == 19_800)
        let t = TimeMath.milliseconds(Date(timeIntervalSince1970: 1_800_000_000 + 1_234))
        #expect(TimeMath.alignDown(t, 900_000) % 900_000 == 0)
        #expect(TimeMath.date(TimeMath.alignDown(t, 900_000)) == Date(timeIntervalSince1970: 1_800_000_900))
    }

    @Test func counterLevelIsPerSecondAndGaugeLevelIsTheValue() {
        let counter = SeriesBucket.sample(kind: .counter, value: 500_000_000, durationNanoseconds: 250_000_000,
                                          timeMilliseconds: 10, estimated: false)
        #expect(counter.maximum == 2_000_000_000)    // 0.5 s of CPU in 0.25 s is two cores busy
        let gauge = SeriesBucket.sample(kind: .gauge, value: 42, durationNanoseconds: 1, timeMilliseconds: 10, estimated: true)
        #expect(gauge.maximum == 42 && gauge.minimum == 42 && gauge.estimatedCount == 1)
    }

    @Test func mergeIsAssociativeAndCommutativeIncludingPeakTies() {
        var rng = SplitMix64(seed: 7)
        for _ in 0..<500 {
            let buckets = (0..<3).map { _ in
                SeriesBucket.sample(kind: .counter, value: Int64.random(in: 0...4, using: &rng) * 1_000,
                                    durationNanoseconds: 1_000_000_000, timeMilliseconds: Int64.random(in: 0...5, using: &rng),
                                    estimated: Bool.random(using: &rng))
            }
            let left = buckets[0].merged(buckets[1]).merged(buckets[2])
            let right = buckets[0].merged(buckets[1].merged(buckets[2]))
            let swapped = buckets[2].merged(buckets[0]).merged(buckets[1])
            #expect(left == right)
            #expect(left == swapped)
        }
    }

    @Test func averagesComeFromSumsNotFromAveragingAverages() {
        // One second at 4 cores, then three seconds at 0: the average over 4 s is 1 core,
        // not the 2 cores an average of the two averages would give.
        var b = SeriesBucket.sample(kind: .counter, value: 4_000_000_000, durationNanoseconds: 1_000_000_000,
                                    timeMilliseconds: 0, estimated: false)
        b.merge(.sample(kind: .counter, value: 0, durationNanoseconds: 3_000_000_000, timeMilliseconds: 3_000, estimated: false))
        let average = QueryEngine.average(kind: .counter, unit: .coreNanoseconds, sum: b.sum,
                                          durationNanoseconds: b.durationNanoseconds, count: b.count)
        #expect(average == 1.0)
        #expect(b.maximum / HistoryUnit.coreNanoseconds.displayDivisor == 4.0)
        #expect(b.minimum == 0)
    }

    @Test func stepIsRoundedUpToTheFinestWidth() {
        #expect(QueryEngine.step(0, base: 1_000) == 1_000)
        #expect(QueryEngine.step(10, base: 1_000) == 10_000)
        #expect(QueryEngine.step(7, base: 5_000) == 10_000)
        #expect(QueryEngine.step(.infinity, base: 5_000) == 5_000)
    }

    @Test func coarseRowsMakeWiderPointsAndNeverSplit() {
        // A 10 s row next to 1 s rows, asked at a 1 s step.
        let rows: [(t: Int64, width: Int64)] = [(0, 10_000), (10_000, 1_000), (11_000, 1_000)]
        let groups = QueryEngine.group(rows, step: 1_000)
        #expect(groups.map(\.start) == [0, 10_000, 11_000])
        #expect(groups.map { $0.end - $0.start } == [10_000, 1_000, 1_000])
        // An overlapping fine row is folded into the coarse point.
        let overlapping = QueryEngine.group([(0, 10_000), (3_000, 1_000)], step: 1_000)
        #expect(overlapping.count == 1)
        #expect(overlapping[0].members.sorted() == [0, 1])
    }

    @Test func anOwnerWithoutANameRowCountsInOther() {
        // Three owners in one interval; the busiest has no name row, so two are asked for and one is listed.
        func bucket(_ sum: Int64, peak: Double, at t: Int64) -> UsageBucket {
            UsageBucket(sum: sum, durationNanoseconds: 5_000_000_000, count: 1, estimatedCount: 0, maximum: peak, maximumAtMilliseconds: t)
        }
        let rows = [UsageRow(t: 0, width: 5_000, slot: OwnerSlot.total, bucket: bucket(60, peak: 12, at: 4_000)),
                    UsageRow(t: 0, width: 5_000, slot: 1, bucket: bucket(30, peak: 9, at: 1_000)),
                    UsageRow(t: 0, width: 5_000, slot: 2, bucket: bucket(20, peak: 5, at: 2_000)),
                    UsageRow(t: 0, width: 5_000, slot: 3, bucket: bucket(10, peak: 1, at: 3_000))]
        let totals = QueryEngine.ownerTotals(rows, measure: .cpuTime, range: DateInterval(start: epoch, duration: 5), limit: 2,
                                             owner: { $0 == 1 ? nil : owner(Int($0)) })
        #expect(totals.owners.map(\.owner?.name) == ["Owner 2"])
        #expect(totals.other?.sum == 40)
        // The peak of "other" is the unnamed owner's, not the listed owner's.
        #expect(totals.other?.peak == 9 / OwnerMeasure.cpuTime.unit.displayDivisor)
        #expect(totals.other?.peakAt == TimeMath.date(1_000))
    }

    @Test func tierLaddersMustNest() {
        #expect(TierLadder([Tier(widthSeconds: 2, retentionSeconds: 60), Tier(widthSeconds: 7, retentionSeconds: 600)]) == nil)
        #expect(TierLadder([Tier(widthSeconds: 10, retentionSeconds: 60), Tier(widthSeconds: 5, retentionSeconds: 600)]) == nil)
        #expect(TierLadder([Tier(widthSeconds: 1, retentionSeconds: 600), Tier(widthSeconds: 10, retentionSeconds: 60)]) == nil)
        #expect(TierLadder.vitals.tiers.map(\.width) == [1, 10, 60, 900])
        #expect(TierLadder.vitals.tiers.map(\.retention) == [3_600, 86_400, 604_800, 7_776_000])
        #expect(TierLadder.owners.tiers.map(\.width) == [5, 60, 300, 3_600])
        #expect(TierLadder.owners.tiers.map(\.retention) == [3_600, 86_400, 604_800, 7_776_000])
    }

    @Test func closingAnIntervalKeepsTopOwnersAndOtherEqualsTheRest() throws {
        // Three samples in one 5 s interval, 8 owners, keep 3.
        var samples: [ResolvedUsageSample] = []
        for i in 0..<3 {
            samples.append(ResolvedUsageSample(
                timeMilliseconds: Int64(1_000 + i * 1_500), durationNanoseconds: 1_500_000_000,
                owners: (1...8).map { slot in (slot: Int64(slot), values: [.cpuTime: OwnerValue(Int64(slot * 100 + i))]) }))
        }
        let rows = try #require(Rollup.close(samples, key: .owners(.cpuTime), topN: 3))
        let total = try #require(rows[OwnerSlot.total])
        let expected = samples.flatMap(\.owners).compactMap { $0.values[.cpuTime]?.value }.reduce(0, +)
        #expect(total.sum == expected)
        #expect(Set(rows.keys.filter { $0 > 0 }) == [6, 7, 8])
        let parts = rows.filter { $0.key >= 0 }.values.map(\.sum).reduce(0, +)
        #expect(parts == total.sum)
        // "Other" peak is exact here: the largest per-sample sum of owners 1 to 5.
        let other = try #require(rows[OwnerSlot.other])
        var perSample: [Double] = []
        for i in 0..<3 {
            var sum = 0
            for slot in 1...5 { sum += slot * 100 + i }
            perSample.append(Double(sum) * 1e9 / 1.5e9)
        }
        #expect(other.maximum == perSample.max())
        #expect(total.count == 3)
    }

    @Test func missingMeasureMarksTotalPartialAndNegativeCountersAreDropped() throws {
        let sample = UsageSample(time: epoch, durationNanoseconds: 1_000_000_000, owners: [
            OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(10), .energy: OwnerValue(5)]),
            OwnerReading(owner: owner(2), values: [.cpuTime: OwnerValue(-3)]),
            OwnerReading(owner: owner(3), values: [.cpuTime: OwnerValue(7)]),
        ])
        var slots: [OwnerID: Int64] = [:]
        let resolved = try #require(Rollup.resolve(sample) { o in
            if let s = slots[o.id] { return s }
            slots[o.id] = Int64(slots.count + 1)
            return Int64(slots.count)
        })
        let cpu = try #require(Rollup.close([resolved], key: .owners(.cpuTime), topN: 5))
        #expect(cpu[OwnerSlot.total]?.sum == 17)            // the negative delta is dropped, not subtracted
        let energy = try #require(Rollup.close([resolved], key: .owners(.energy), topN: 5))
        #expect(energy[OwnerSlot.total]?.sum == 5)
        #expect(energy[OwnerSlot.total]?.estimatedCount == 1)   // owner 3 was read but had no energy: partial
        #expect(Rollup.close([resolved], key: .owners(.networkIn), topN: 5) == nil)
        #expect(Rollup.resolve(UsageSample(time: epoch, durationNanoseconds: 0, owners: [])) { _ in 1 } == nil)
    }
}
