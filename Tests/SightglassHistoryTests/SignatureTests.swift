import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

private let utc = TimeZone(identifier: "UTC")!

/// Feeds the same samples to a store and a memory history, with maintenance every simulated hour.
private func feedBoth(_ vitals: [VitalsSample], _ usage: [UsageSample], store: HistoryStore, memory: InMemoryHistory) async {
    var events: [(Date, Int, Int)] = vitals.indices.map { (vitals[$0].time, 0, $0) } + usage.indices.map { (usage[$0].time, 1, $0) }
    events.sort { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }
    var lastMaintenance = events.first?.0 ?? epoch
    for (time, kind, index) in events {
        if kind == 0 { await store.record(vitals[index]); await memory.record(vitals[index]) }
        else { await store.record(usage[index]); await memory.record(usage[index]) }
        if time.timeIntervalSince(lastMaintenance) >= 3_600 {
            lastMaintenance = time
            await store.maintain(); await memory.maintain()
        }
    }
    await store.flush(); await memory.flush()
    await store.maintain(); await memory.maintain()
}

@Suite("Baselines, sustained runs, receipts and replay")
struct SignatureTests {
    // MARK: Baselines

    @Test func medianAndHingesAreOrderStatistics() {
        let odd = Baselines.summary([7, 1, 5, 3, 2, 6, 4])
        #expect(odd.median == 4 && odd.lower == 2 && odd.upper == 6)
        let even = Baselines.summary([8, 1, 2, 7, 3, 6, 4, 5])
        #expect(even.median == 4.5 && even.lower == 2.5 && even.upper == 6.5)
        let one = Baselines.summary([3])
        #expect(one.median == 3 && one.lower == 3 && one.upper == 3)
        // Reproducible: the order of the input never matters.
        var rng = SplitMix64(seed: 99)
        let values = (0..<29).map { _ in Double(Int.random(in: 0...1_000, using: &rng)) / 7 }
        #expect(Baselines.summary(values) == Baselines.summary(values.shuffled(using: &rng)))
    }

    @Test func comparisonGivesRatioPositionAndSpreads() {
        let band = BaselineBand(hourOfDay: 14, hours: 7, estimatedHours: 0, median: 2, lower: 1, upper: 3)
        let above = Baselines.compare(4.2, band: band)
        #expect(above.ratio == 2.1)
        #expect(above.position == .above)
        #expect(abs((above.spreads ?? 0) - 0.6) < 1e-12)
        #expect(Baselines.compare(2.5, band: band).position == .within)
        #expect(Baselines.compare(2.5, band: band).spreads == 0)
        #expect(Baselines.compare(0.5, band: band).position == .below)
        let flat = BaselineBand(hourOfDay: 0, hours: 7, estimatedHours: 0, median: 0, lower: 0, upper: 0)
        #expect(Baselines.compare(1, band: flat).ratio == nil)
        #expect(Baselines.compare(1, band: flat).spreads == nil)
    }

    private func utcHour(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.component(.hour, from: date)
    }

    /// Ten days of 10-minute samples: one owner busy in the 14:00 UTC hour, and three times as
    /// busy every third day.
    private func busyAfternoons(days: Int) -> [UsageSample] {
        var samples: [UsageSample] = []
        for step in 0..<(days * 144) {
            let time = epoch.addingTimeInterval(Double(step) * 600 + 300)
            let day = step / 144
            let base: Int64 = utcHour(time) == 14 ? 300_000_000_000 : 60_000_000_000
            let value = base * Int64(1 + day % 3)
            samples.append(UsageSample(time: time, durationNanoseconds: 600_000_000_000, owners: [
                OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(value), .memory: OwnerValue(value / 1_000)]),
                OwnerReading(owner: owner(2), values: [.cpuTime: OwnerValue(1_000_000)]),
            ]))
        }
        return samples
    }

    @Test func baselineIsExactReproducibleAndTheSameFromBothStores() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false, topOwners: 5))
        let memory = InMemoryHistory(topOwners: 5)
        let samples = busyAfternoons(days: 10)
        await feedBoth([], samples, store: store, memory: memory)
        let reader = try await store.makeReader()
        let asOf = try #require(samples.last?.time)
        let subject = BaselineSubject.owner(owner(1).id, .cpuTime)

        let fromStore = try await reader.baseline(subject, window: .week, asOf: asOf, timeZone: utc)
        let fromMemory = try await memory.baseline(subject, window: .week, asOf: asOf, timeZone: utc)
        #expect(fromStore == fromMemory)
        #expect(try await reader.baseline(subject, window: .week, asOf: asOf, timeZone: utc) == fromStore)

        // Expected, straight from the samples: per UTC hour, the owner's sum over the covered time.
        let to = TimeMath.alignDown(TimeMath.milliseconds(asOf), 3_600_000)
        let from = to - 7 * 86_400_000
        var sums: [Int64: (sum: Int64, covered: Int64)] = [:]
        for sample in samples {
            let hour = TimeMath.alignDown(TimeMath.milliseconds(sample.time), 3_600_000)
            let value = sample.owners[0].values[.cpuTime]?.value ?? 0
            let entry = sums[hour] ?? (0, 0)
            sums[hour] = (entry.sum + value, entry.covered + sample.durationNanoseconds)
        }
        let levels = sums.filter { $0.key >= from && $0.key < to && utcHour(TimeMath.date($0.key)) == 14 }
            .map { Double($0.value.sum) / Double($0.value.covered) * (1e9 / 1e9) }
        let expected = Baselines.summary(levels)
        let band = try #require(fromStore.bands[14])
        #expect(levels.count == 7)
        #expect(band.hours == levels.count)
        #expect(band.median == expected.median && band.lower == expected.lower && band.upper == expected.upper)
        #expect(band.median > 0.4)   // the busy hour, not a quiet one
        #expect(band.estimatedHours == 0)
        // A value twice the median at 14:xx reads as "2× its usual".
        let afternoon = try #require(samples.last { utcHour($0.time) == 14 }?.time)
        let comparison = try #require(fromStore.compare(band.median * 2, at: afternoon))
        #expect(comparison.ratio == 2)
        #expect(comparison.position == .above)
        // The hour of day follows the time zone.
        let shifted = try await reader.baseline(subject, window: .week, asOf: asOf, timeZone: TimeZone(secondsFromGMT: 3_600)!)
        #expect(shifted.bands[15]?.median == band.median)
        // A month needs 12 hours at that hour of day; ten days are not enough.
        let month = try await reader.baseline(subject, window: .month, asOf: asOf, timeZone: utc)
        #expect(month.status(at: afternoon) == .notEnoughHistory(have: 10, need: 12))
        // The band behind a line.
        let points = try await reader.baselineBand(subject, window: .week, in: DateInterval(start: asOf.addingTimeInterval(-7_200), end: asOf),
                                                   step: 600, timeZone: utc)
        #expect(points.count == 12)
        // Stored hour values were used (the table is filled during maintenance).
        let db = try Connection(path: folder.database.path)
        #expect(try db.integer("SELECT COUNT(*) FROM hourly") ?? 0 > 200)
    }

    @Test func baselineForAVitalsSeries() async throws {
        let memory = InMemoryHistory()
        for minute in 0..<(8 * 1_440) {
            let time = epoch.addingTimeInterval(Double(minute) * 60 + 30)
            await memory.record(VitalsSample(time: time, durationNanoseconds: 60_000_000_000,
                                             values: [SeriesValue(.memoryUsed, Int64(utcHour(time)) << 30)]))
            if minute % 60 == 59 { await memory.maintain() }
        }
        let base = try await memory.baseline(.series(.memoryUsed), window: .week, asOf: epoch.addingTimeInterval(8 * 86_400), timeZone: utc)
        #expect(base.bands.count == 24)
        #expect(base.bands[9]?.median == Double(9 << 30))
        #expect(base.bands[9]?.lower == Double(9 << 30))
        #expect(base.bands[9]?.hours == 7)
    }

    // MARK: Sustained runs

    @Test func sustainedRunsAndFirstTime() async throws {
        let memory = InMemoryHistory()
        // 20 min at 0.5 cores, 12 min at 3, 20 min at 0.5, 15 min at 3, 5 min at 0.5.
        let plan: [(Int, Int64)] = [(1_200, 500_000_000), (720, 3_000_000_000), (1_200, 500_000_000), (900, 3_000_000_000), (300, 500_000_000)]
        var second = 0
        for (length, value) in plan {
            for _ in 0..<length {
                second += 1
                await memory.record(VitalsSample(time: epoch.addingTimeInterval(Double(second) - 0.5), durationNanoseconds: 1_000_000_000,
                                                 values: [SeriesValue(.cpuTotal, value)]))
            }
        }
        let all = DateInterval(start: epoch, duration: Double(second))
        let latest = try #require(try await memory.sustained(.series(.cpuTotal), above: 2, minutes: 10, in: all))
        #expect(latest.start == epoch.addingTimeInterval(3_120))
        #expect(latest.duration == 900)
        #expect(latest.peak == 3)
        #expect(!latest.isFirst)
        let early = DateInterval(start: epoch, duration: 2_000)
        #expect(try await memory.sustained(.series(.cpuTotal), above: 2, minutes: 10, in: early)?.isFirst == true)
        #expect(try await memory.sustained(.series(.cpuTotal), above: 2, minutes: 13, in: early) == nil)
        let longer = try #require(try await memory.sustained(.series(.cpuTotal), above: 2, minutes: 13, in: all))
        #expect(longer.isFirst)
        #expect(longer.coarsestWidthChecked == 1)
    }

    @Test func sustainedRunForAnOwner() async throws {
        let memory = InMemoryHistory()
        for tick in 0..<480 {   // 40 minutes of 5 s sweeps
            let busy = tick >= 240 && tick < 400
            await memory.record(UsageSample(time: epoch.addingTimeInterval(Double(tick) * 5 + 4.5), durationNanoseconds: 5_000_000_000,
                                            owners: [OwnerReading(owner: owner(7), values: [.cpuTime: OwnerValue(busy ? 9_000_000_000 : 1_000_000_000)])]))
        }
        await memory.flush()
        let run = try #require(try await memory.sustained(.owner(owner(7).id, .cpuTime), above: 1.5, minutes: 10,
                                                          in: DateInterval(start: epoch, duration: 2_400)))
        #expect(run.start == epoch.addingTimeInterval(1_200))
        #expect(run.duration == 800)
        #expect(run.peak == 1.8)
        #expect(run.isFirst)
    }

    // MARK: Receipts

    @Test func receiptsComeFromIntegerSumsAndMatchRawSamples() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, topOwners: 50))
        let memory = InMemoryHistory(vitalsTiers: TestTiers.vitals, ownerTiers: TestTiers.owners, topOwners: 50)
        var samples = randomUsage(seed: 71, seconds: 1_800, pool: 12, owners: 9)
        for i in samples.indices {
            samples[i].worktrees = [WorktreeReading(path: "/w/api", repository: "api", branch: "main",
                                                    values: [.cpuTime: OwnerValue(Int64(i) * 1_000), .memory: OwnerValue(Int64(i % 17) << 20)]),
                                    WorktreeReading(path: nil, values: [.cpuTime: OwnerValue(5)])]
        }
        await feedBoth([], samples, store: store, memory: memory)
        let reader = try await store.makeReader()
        let range = DateInterval(start: epoch.addingTimeInterval(600), duration: 600)
        let (a, b) = (TimeMath.milliseconds(range.start), TimeMath.milliseconds(range.end))
        let ids: Set<OwnerID> = [owner(1).id, owner(2).id, owner(3).id]
        let inRange = samples.filter { s in
            let start = TimeMath.alignDown(TimeMath.milliseconds(s.time), 5_000)
            return start >= a && start < b
        }
        func raw(_ measure: OwnerMeasure, _ keys: Set<OwnerID>, _ list: [UsageSample]) -> Int64 {
            list.flatMap(\.owners).filter { keys.contains($0.owner.id) }.reduce(0) { $0 + ($1.values[measure]?.value ?? 0) }
        }

        let comparison = try await reader.receiptComparison(.owners(ids), in: range)
        let receipt = comparison.current
        #expect(receipt == (try await memory.receipt(.owners(ids), in: range)))
        #expect(receipt.cpuTime.sum == raw(.cpuTime, ids, inRange))
        #expect(receipt.cpuTime.possiblyInOther == 0)
        #expect(receipt.energy.sum == raw(.energy, ids, inRange))
        #expect(receipt.diskRead.sum == raw(.diskRead, ids, inRange))
        #expect(receipt.networkIn.available == false)
        #expect(receipt.coreSeconds == Double(receipt.cpuTime.sum) / 1e9)
        #expect(receipt.peakMemoryExact == false)
        // The set's true peak is the largest per-sample sum; the receipt's is a lower bound.
        let truePeak = inRange.map { s in s.owners.filter { ids.contains($0.owner.id) }.reduce(Int64(0)) { $0 + ($1.values[.memory]?.value ?? 0) } }.max() ?? 0
        #expect((receipt.peakMemoryBytes ?? 0) <= Double(truePeak))
        // A single owner's peak is exact.
        let one = try await reader.receipt(.owners([owner(1).id]), in: range)
        let onePeak = inRange.flatMap(\.owners).filter { $0.owner.id == owner(1).id }.compactMap { $0.values[.memory]?.value }.max() ?? 0
        #expect(one.peakMemoryExact)
        #expect(one.peakMemoryBytes == Double(onePeak))
        // The previous comparable span.
        let previousRange = DateInterval(start: range.start.addingTimeInterval(-600), duration: 600)
        let before = samples.filter { s in
            let start = TimeMath.alignDown(TimeMath.milliseconds(s.time), 5_000)
            return start >= TimeMath.milliseconds(previousRange.start) && start < a
        }
        #expect(comparison.previous.cpuTime.sum == raw(.cpuTime, ids, before))
        // A worktree.
        let worktree = try await reader.receipt(.worktree("/w/api"), in: range)
        #expect(worktree.cpuTime.sum == inRange.compactMap { $0.worktrees.first?.values[.cpuTime]?.value }.reduce(0, +))
        #expect(worktree.peakMemoryBytes == Double(inRange.compactMap { $0.worktrees.first?.values[.memory]?.value }.max() ?? 0))
        #expect(try await reader.receipt(.worktree(nil), in: range).cpuTime.sum == Int64(inRange.count) * 5)
        #expect(try await store.verify().isEmpty)
    }

    @Test func aSetOfOwnersHoldingSteadyMemoryPeaksAtTheFirstInterval() async throws {
        // Two owners whose memory never changes: every interval ties for the peak, and the
        // receipt names the earliest, whatever order the intervals are visited in.
        let memory = InMemoryHistory()
        for index in 0..<40 {
            await memory.record(UsageSample(time: epoch.addingTimeInterval(Double(index) * 5 + 4), durationNanoseconds: 5_000_000_000,
                                            owners: [OwnerReading(owner: owner(1), values: [.memory: OwnerValue(300 << 20)]),
                                                     OwnerReading(owner: owner(2), values: [.memory: OwnerValue(200 << 20)])]))
        }
        await memory.flush()
        let ids: Set<OwnerID> = [owner(1).id, owner(2).id]
        let receipt = try await memory.receipt(.owners(ids), in: everything)
        #expect(receipt.peakMemoryBytes == Double(500 << 20))
        #expect(receipt.peakMemoryAt == epoch)
        // CPU time was not recorded, memory was: the span still counts as recorded.
        #expect(receipt.cpuTime.available == false)
        #expect(receipt.coveredSeconds == 200)
    }

    @Test func receiptBoundsWhenOwnersWereFoldedIntoOther() async throws {
        let memory = InMemoryHistory(topOwners: 2)
        let samples = randomUsage(seed: 72, seconds: 900, pool: 12, owners: 9)
        for s in samples { await memory.record(s) }
        await memory.flush()
        let ids: Set<OwnerID> = [owner(5).id, owner(9).id]
        let receipt = try await memory.receipt(.owners(ids), in: everything)
        let raw = samples.flatMap(\.owners).filter { ids.contains($0.owner.id) }.reduce(Int64(0)) { $0 + ($1.values[.cpuTime]?.value ?? 0) }
        #expect(receipt.cpuTime.sum <= raw)
        #expect(raw <= receipt.cpuTime.sum + receipt.cpuTime.possiblyInOther)
        #expect(receipt.cpuTime.possiblyInOther > 0)
    }

    @Test func engineWorktreesBridgeIntoSamples() throws {
        let slice = WorktreeUsage(path: "/w/api", repository: "api", branch: "feat", processCount: 3, cpu: .measured(0.25),
                                  memoryBytes: 1 << 30, energyWatts: .estimated(2), ownerNames: ["Xcode"])
        let attribution = Attribution(owners: [], worktrees: [slice], totalProcessCount: 3, unreadableProcessCount: 0,
                                      threadCount: 0, attributedCPUFraction: .measured(1), elapsedSeconds: 4)
        let sample = try #require(SnapshotBridge.usage(attribution, time: epoch))
        let reading = try #require(sample.worktrees.first)
        #expect(reading.path == "/w/api" && reading.title == "api / feat")
        #expect(reading.values[.cpuTime] == OwnerValue(1_000_000_000))
        #expect(reading.values[.energy] == OwnerValue(8_000_000_000, estimated: true))
        #expect(reading.values[.memory] == OwnerValue(1 << 30))
    }

    // MARK: Replay

    @Test func replayStreamsEveryBucketInOrderWithRankings() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false, topOwners: 5))
        let memory = InMemoryHistory(topOwners: 5)
        let series: [SeriesDescriptor] = [.cpuTotal, .memoryUsed, .networkIn]
        let vitals = randomVitals(seed: 81, seconds: 3_600, series: series)
        let usage = randomUsage(seed: 81, seconds: 3_600, pool: 12, owners: 9)
        await feedBoth(vitals, usage, store: store, memory: memory)
        let reader = try await store.makeReader()
        let range = DateInterval(start: epoch.addingTimeInterval(1_800), duration: 1_200)

        var cursor = ReplayCursor(source: reader, range: range, series: series, measures: [.cpuTime, .memory], top: 3, pageSeconds: 300)
        var frames: [ReplayFrame] = []
        var pages = 0
        while let page = try await cursor.next() { frames += page; pages += 1 }
        #expect(pages == 4)
        #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.start < $1.start })
        // Every bucket of every series appears once, equal to a direct query.
        for descriptor in series {
            let direct = try await reader.series(descriptor, in: range, step: 1).points.filter { $0.start >= range.start }
            let replayed = frames.compactMap { $0.values[descriptor.key] }
            #expect(replayed == direct)
        }
        // Rankings equal the ranking query at the same moment.
        for frame in frames.prefix(400) where frame.start.timeIntervalSince(range.start).truncatingRemainder(dividingBy: 37) < 1 {
            let direct = try await reader.ranking(.cpuTime, at: frame.start, limit: 3)
            #expect(frame.rankings[.cpuTime]?.owners == direct?.owners)
            #expect(frame.rankings[.cpuTime]?.total == direct?.total)
        }
        // Both stores replay the same frames.
        var memoryCursor = ReplayCursor(source: memory, range: range, series: series, measures: [.cpuTime, .memory], top: 3, pageSeconds: 300)
        var memoryFrames: [ReplayFrame] = []
        while let page = try await memoryCursor.next() { memoryFrames += page }
        #expect(memoryFrames == frames)
    }
}
