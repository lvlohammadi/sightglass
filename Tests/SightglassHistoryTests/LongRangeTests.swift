import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

@Suite("Owner history at long ranges and stretch summaries")
struct LongRangeTests {
    /// Eight days, one sample every 5 minutes: Builder busy 09:00–17:00 UTC each day, Mail always a little,
    /// with a two-hour gap on day 6.
    func fill(_ store: some HistoryWriting) async -> [UsageSample] {
        var usage: [UsageSample] = []
        for minute in stride(from: 0, to: 8 * 1_440, by: 5) {
            let time = epoch.addingTimeInterval(Double(minute) * 60 + 150)
            if minute >= 6 * 1_440 + 120, minute < 6 * 1_440 + 240 { continue }
            let hour = (8 + minute / 60) % 24          // epoch is 08:00 UTC
            let busy = hour >= 9 && hour < 17
            let u = UsageSample(time: time, durationNanoseconds: 300_000_000_000, owners: [
                OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(busy ? 600_000_000_000 : 0), .memory: OwnerValue(2 << 30)]),
                OwnerReading(owner: owner(2), values: [.cpuTime: OwnerValue(30_000_000_000), .memory: OwnerValue(1 << 30)]),
            ])
            usage.append(u)
            await store.record(u)
            await store.record(VitalsSample(time: time, durationNanoseconds: 300_000_000_000, values: [
                SeriesValue(.cpuTotal, busy ? 630_000_000_000 : 30_000_000_000), SeriesValue(.systemEnergy, busy ? 9_000_000_000_000 : 3_000_000_000_000),
            ]))
            if minute % 60 == 55 {
                if let s = store as? HistoryStore { await s.maintain() } else if let m = store as? InMemoryHistory { await m.maintain() }
            }
        }
        await store.flush()
        if let s = store as? HistoryStore { await s.maintain() } else if let m = store as? InMemoryHistory { await m.maintain() }
        return usage
    }

    @Test func ownersPerStepAtSixHoursADayAndAWeekWithBandAndGaps() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false, topOwners: 5))
        let memory = InMemoryHistory(topOwners: 5)
        await store.recordGap(Gap(start: epoch.addingTimeInterval(6 * 86_400 + 7_200), end: epoch.addingTimeInterval(6 * 86_400 + 14_400), reason: .sleep))
        await memory.recordGap(Gap(start: epoch.addingTimeInterval(6 * 86_400 + 7_200), end: epoch.addingTimeInterval(6 * 86_400 + 14_400), reason: .sleep))
        let usage = await fill(store)
        _ = await fill(memory)
        let reader = try await store.makeReader()
        let end = epoch.addingTimeInterval(8 * 86_400)
        for (length, step) in [(6.0 * 3_600, 60.0), (86_400.0, 300.0), (7 * 86_400.0, 1_800.0)] {
            let range = DateInterval(start: end.addingTimeInterval(-length), end: end)
            let timeline = try await reader.ownerTimeline(.cpuTime, in: range, step: step, top: 3)
            #expect(timeline == (try await memory.ownerTimeline(.cpuTime, in: range, step: step, top: 3)))
            // The last 6 h (02:00–08:00 UTC) hold no busy hours, so Mail leads there; Builder over a day or a week.
            #expect(timeline.owners.first?.id == (length < 86_400 ? owner(2).id : owner(1).id))
            #expect(!timeline.points.isEmpty)
            for p in timeline.points {
                #expect(abs(p.values.reduce(0, +) + p.other - p.total) < 1e-9)
                if let low = p.lowest, let high = p.highest { #expect(low <= p.total + 1e-9 && p.total <= high + 1e-9) }
            }
            // Exact: the timeline's CPU time adds up to the raw samples' over the summed steps.
            let summed = timeline.points.reduce(0.0) { $0 + $1.total * $1.coveredSeconds }
            let start = TimeMath.milliseconds(timeline.points[0].start)
            let raw = usage.filter { TimeMath.milliseconds($0.time) >= start && $0.time < end }
                .flatMap(\.owners).reduce(Int64(0)) { $0 + ($1.values[.cpuTime]?.value ?? 0) }
            #expect(abs(summed - Double(raw) / 1e9) < 1e-3 * max(1, Double(raw) / 1e9))
        }
        // A week at 30 minutes shows the busy day as a band: 8 h steps at 2 cores, others at 0.1.
        let week = try await reader.ownerTimeline(.cpuTime, in: DateInterval(start: end.addingTimeInterval(-7 * 86_400), end: end), step: 1_800, top: 3)
        #expect(week.gaps.count == 1)
        #expect(!week.points.contains { $0.start >= week.gaps[0].start && $0.start < week.gaps[0].end })
        let network = try await reader.ownerTimeline(.networkIn, in: DateInterval(start: end.addingTimeInterval(-86_400), end: end), step: 300, top: 3)
        #expect(network.points.isEmpty && network.unavailableReason != nil)
    }

    @Test func summaryOfAStretch() async throws {
        let memory = InMemoryHistory(topOwners: 5)
        _ = await fill(memory)
        // One working day: 09:00–17:00 UTC on day 1 is minutes 1 440 + 60 … + 540.
        let start = epoch.addingTimeInterval(86_400 + 3_600)
        let range = DateInterval(start: start, duration: 8 * 3_600)
        let s = try await memory.summary(of: range, cores: 11)
        #expect(s.averageCores == 2.1)
        #expect(s.peakCores == 2.1)
        #expect(s.coreMinutes == 480 * 2.1)
        #expect(abs((s.wattHours ?? 0) - 480 * 30 / 60.0) < 1e-9)    // 30 W for 8 h
        #expect(s.leadingOwner?.id == owner(1).id)
        #expect(s.owners.owners.first.map { abs($0.share - 2.0 / 2.1) < 1e-12 } == true)
        #expect(abs((s.averageShare ?? 0) - 2.1 / 11) < 1e-12)
        let empty = try await memory.summary(of: DateInterval(start: epoch.addingTimeInterval(-86_400), duration: 3_600), cores: 11)
        #expect(empty.averageCores == nil && empty.coreMinutes == nil && empty.leadingOwner == nil)
    }
}
