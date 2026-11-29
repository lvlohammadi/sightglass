import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

/// Changing the retention setting changes the tier widths (7 days drops the 15-minute and
/// hourly tiers). The store moves rows to the new tiers instead of starting over.
@Suite("Retention changes keep history")
struct RetierTests {
    static let week = (vitals: TierLadder([Tier(widthSeconds: 1, retentionSeconds: 3_600), Tier(widthSeconds: 10, retentionSeconds: 86_400),
                                           Tier(widthSeconds: 60, retentionSeconds: 7 * 86_400)])!,
                       owners: TierLadder([Tier(widthSeconds: 5, retentionSeconds: 3_600), Tier(widthSeconds: 60, retentionSeconds: 86_400),
                                           Tier(widthSeconds: 300, retentionSeconds: 7 * 86_400)])!)

    func config(_ folder: TemporaryFolder, week: Bool) -> HistoryConfiguration {
        HistoryConfiguration(fileURL: folder.database, vitalsTiers: week ? Self.week.vitals : .vitals,
                             ownerTiers: week ? Self.week.owners : .owners, topOwners: 5)
    }

    /// Ten days of one sample every 10 minutes, maintained as it goes.
    func fill(_ store: HistoryStore) async -> (vitals: [VitalsSample], usage: [UsageSample]) {
        var vitals: [VitalsSample] = [], usage: [UsageSample] = []
        for step in 0..<(10 * 144) {
            let time = epoch.addingTimeInterval(Double(step) * 600 + 300)
            let v = VitalsSample(time: time, durationNanoseconds: 600_000_000_000, values: [SeriesValue(.cpuTotal, Int64(step % 50 + 1) * 1_000_000_000)])
            let u = UsageSample(time: time, durationNanoseconds: 600_000_000_000,
                                owners: [OwnerReading(owner: owner(step % 3), values: [.cpuTime: OwnerValue(Int64(step % 7 + 1) * 1_000_000_000)])])
            vitals.append(v); usage.append(u)
            await store.record(v); await store.record(u)
            if step % 6 == 5 { await store.maintain() }
        }
        await store.flush()
        await store.maintain()
        return (vitals, usage)
    }

    @Test func ninetyDaysToSevenAndBackKeepsWhatTheSettingKeeps() async throws {
        let folder = try TemporaryFolder()
        var store: HistoryStore? = try HistoryStore(configuration: config(folder, week: false))
        let data = await fill(try #require(store))
        let newest = TimeMath.milliseconds(try #require(data.vitals.last?.time))
        await store?.close()
        store = nil

        // To 7 days: nothing is moved aside; everything inside the week is still there, exactly.
        let week = try HistoryStore(configuration: config(folder, week: true))
        let report = await week.openReport
        #expect(report.recovered == nil && report.movedAsideTo == nil)
        let retier = try #require(report.retiered)
        #expect(retier.movedRows > 0)
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("history.damaged.sqlite").path))
        #expect(try await week.verify().isEmpty)
        let weekStart = TimeMath.alignDown(newest - 7 * 86_400_000, 60_000)
        let reader = try await week.makeReader()
        let kept = try await reader.totals(.cpuTotal, in: DateInterval(start: TimeMath.date(weekStart), end: TimeMath.date(newest + 1)))
        #expect(kept.sum == data.vitals.rawSum("cpu.total", from: weekStart))
        let keptOwners = try await reader.ownerTotals(.cpuTime, in: DateInterval(start: TimeMath.date(weekStart), end: TimeMath.date(newest + 1)), limit: 5)
        #expect(keptOwners.total == data.usage.rawTotal(.cpuTime, from: weekStart))
        await week.maintain()
        #expect(try await week.storedSum("cpu.total") == data.vitals.rawSum("cpu.total", from: weekStart))
        await week.close()

        // Back to 90 days: the widths the week kept are all in the longer ladder.
        let ninety = try HistoryStore(configuration: config(folder, week: false))
        #expect(await ninety.openReport.recovered == nil)
        #expect(await ninety.openReport.retiered?.droppedRows == 0)
        #expect(try await ninety.storedSum("cpu.total") == data.vitals.rawSum("cpu.total", from: weekStart))
        #expect(try await ninety.verify().isEmpty)
        // Opening again with the same setting does nothing.
        await ninety.close()
        let again = try HistoryStore(configuration: config(folder, week: false))
        #expect(await again.openReport.retiered == nil)
    }

    @Test func aRemovedWidthIsSummedIntoTheNextCoarserOne() async throws {
        let folder = try TemporaryFolder()
        let wide = TierLadder([Tier(widthSeconds: 1, retentionSeconds: 120), Tier(widthSeconds: 10, retentionSeconds: 600),
                               Tier(widthSeconds: 60, retentionSeconds: 3_600)])!
        let narrow = TierLadder([Tier(widthSeconds: 1, retentionSeconds: 120), Tier(widthSeconds: 60, retentionSeconds: 3_600)])!
        var samples: [VitalsSample] = []
        do {
            let store = try HistoryStore(configuration: HistoryConfiguration(fileURL: folder.database, vitalsTiers: wide, ownerTiers: TestTiers.owners))
            samples = randomVitals(seed: 4, seconds: 900, series: [.cpuTotal])
            for s in samples { await store.record(s) }
            await store.flush()
            await store.maintain()
            #expect(try await store.rowCounts().vitals[1] > 0)
            await store.close()
        }
        let store = try HistoryStore(configuration: HistoryConfiguration(fileURL: folder.database, vitalsTiers: narrow, ownerTiers: TestTiers.owners))
        #expect(await store.openReport.retiered?.droppedRows == 0)
        #expect(try await store.storedSum("cpu.total") == samples.rawSum("cpu.total"))
        let reader = try await store.makeReader()
        let points = try await reader.series(.cpuTotal, in: everything, step: 1).points
        #expect(points.allSatisfy { $0.width == 1 || $0.width == 60 })
    }
}
