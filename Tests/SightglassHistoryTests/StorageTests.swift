import Foundation
import SQLite3
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

private func cpuSample(_ seconds: Double, value: Int64 = 1_000_000_000, duration: Int64 = 1_000_000_000) -> VitalsSample {
    VitalsSample(time: epoch.addingTimeInterval(seconds), durationNanoseconds: duration, values: [SeriesValue(.cpuTotal, value)])
}

@Suite("Storage: retention, cap, migration, damage, crash and concurrency")
struct StorageTests {
    @Test func retentionThinsWithAgeAndDropsPastTheLastTier() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        // Two hours at one sample per second; the small tiers keep one hour in total.
        for second in 0..<7_200 { await store.record(cpuSample(Double(second) + 0.5)) }
        await store.flush()
        await store.maintain()
        let reader = try await store.makeReader()

        let newest = TimeMath.milliseconds(epoch.addingTimeInterval(7_199.5))
        let spans = tierSpans(TestTiers.vitals, newest: newest)
        let points = try await reader.series(.cpuTotal, in: everything, step: 1).points
        // Every point's width is its tier's width, by age.
        for point in points {
            let t = TimeMath.milliseconds(point.start)
            let level = try #require(spans.firstIndex { t >= $0.from && t < $0.to })
            #expect(point.width == TestTiers.vitals.tiers[level].width)
            #expect(point.average == 1.0)
        }
        let oldest = try #require(points.first)
        #expect(TimeMath.milliseconds(oldest.start) == spans[3].from)
        #expect(try await store.storedSum("cpu.total") == Int64((7_200 - Int(spans[3].from - TimeMath.milliseconds(epoch)) / 1_000)) * 1_000_000_000)
        let counts = try await store.rowCounts()
        #expect(counts.vitals[0] == Int((newest - spans[0].from) / 1_000) + 1)
    }

    @Test func storageCapRollsUpOldFineDataFirstThenDropsOldestCoarseData() async throws {
        let folder = try TemporaryFolder()
        // Default tiers: an hour of 1 s vitals for 30 series and per-owner rows is a few MB.
        let series = (0..<30).map { SeriesDescriptor.core($0) }
        let store = try HistoryStore(configuration: configuration(folder, tiers: false, cap: 400 * 1_024))
        let samples = randomVitals(seed: 77, seconds: 3_000, series: series)
        for s in samples { await store.record(s) }
        await store.flush()
        let before = try await store.rowCounts()
        let report = await store.maintain()
        let after = try await store.rowCounts()
        #expect(report.capSteps > 0)
        #expect(report.usedBytes <= 400 * 1_024)
        #expect(after.vitals[0] < before.vitals[0])
        #expect(after.vitals[1] + after.vitals[2] + after.vitals[3] > 0)
        // Rolling up conserved what was rolled; anything dropped was the oldest.
        let reader = try await store.makeReader()
        let kept = try await reader.series(.core(0), in: everything, step: 1).points
        let oldestKept = try #require(kept.first?.start)
        let expected = samples.rawSum("cpu.core.0", from: TimeMath.milliseconds(oldestKept))
        #expect(try await store.storedSum("cpu.core.0") == expected)
        // The newest data is still at the finest width when anything is left there.
        if after.vitals[0] > 0 { #expect(kept.last?.width == 1) }
    }

    @Test func migratesFromAnOlderSchemaKeepingData() async throws {
        let folder = try TemporaryFolder()
        // A file written by the first schema (no hourly table), with owners, gaps and markers.
        var v1 = configuration(folder)
        v1.migrations = Array(Schema.migrations.prefix(1))
        do {
            let store = try HistoryStore(configuration: v1)
            for second in 0..<20 { await store.record(cpuSample(Double(second))) }
            await store.record(UsageSample(time: epoch.addingTimeInterval(9), durationNanoseconds: 5_000_000_000,
                                           owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(42)])]))
            await store.recordGap(Gap(start: epoch.addingTimeInterval(30), end: epoch.addingTimeInterval(40), reason: .sleep))
            await store.close()
            let db = try Connection(path: folder.database.path)
            #expect(try db.integer("PRAGMA user_version") == 1)
            #expect(try db.integer("SELECT COUNT(*) FROM sqlite_master WHERE name = 'hourly'") == 0)
        }
        // This build's schema (version 2), plus a further step to show steps run in order.
        var current = configuration(folder)
        current.migrations = Schema.migrations + [Migration(version: Schema.current + 1) { db in
            try db.execute("ALTER TABLE markers ADD COLUMN source TEXT; INSERT INTO meta(key, value) VALUES ('next', 'yes')")
        }]
        let store = try HistoryStore(configuration: current)
        let report = await store.openReport
        #expect(report.recovered == nil)
        #expect(report.schemaVersionFound == 1)
        let reader = try await store.makeReader()
        #expect(try await reader.totals(.cpuTotal, in: everything).sum == 20 * 1_000_000_000)
        #expect(try await reader.ownerTotals(.cpuTime, in: everything, limit: 5).owners.first?.sum == 42)
        #expect(try await reader.gaps(in: everything).count == 1)
        await store.maintain()
        #expect(await store.lastError == nil)
        let db = try Connection(path: folder.database.path)
        #expect(try db.integer("PRAGMA user_version") == Int64(Schema.current + 1))
        #expect(try db.integer("SELECT COUNT(*) FROM sqlite_master WHERE name = 'hourly'") == 1)
        #expect(try db.text("SELECT value FROM meta WHERE key = 'next'") == "yes")
    }

    @Test func aFileFromANewerBuildIsMovedAsideNotDeleted() async throws {
        let folder = try TemporaryFolder()
        do {
            let store = try HistoryStore(configuration: configuration(folder))
            await store.record(cpuSample(0))
            await store.close()
            let db = try Connection(path: folder.database.path)
            try db.execute("PRAGMA user_version = 99")
        }
        let store = try HistoryStore(configuration: configuration(folder))
        let report = await store.openReport
        #expect(report.recovered == .newerSchema(found: 99, known: Schema.current))
        let moved = try #require(report.movedAsideTo)
        #expect(FileManager.default.fileExists(atPath: moved.path))
        await store.record(cpuSample(5))
        await store.flush()
        #expect(try await store.storedSum("cpu.total") == 1_000_000_000)
    }

    @Test func garbageFileIsReplacedAndTheAppKeepsRecording() async throws {
        let folder = try TemporaryFolder()
        try Data(repeating: 0x5A, count: 64 * 1_024).write(to: folder.database)
        let store = try HistoryStore(configuration: configuration(folder))
        let report = await store.openReport
        guard case .damaged = report.recovered else {
            Issue.record("expected damaged, got \(String(describing: report.recovered))")
            return
        }
        #expect(report.movedAsideTo.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        await store.record(cpuSample(1))
        await store.flush()
        #expect(try await store.storedSum("cpu.total") == 1_000_000_000)
    }

    @Test func damagedPagesAreFoundByTheIntegrityCheck() async throws {
        let folder = try TemporaryFolder()
        do {
            let store = try HistoryStore(configuration: configuration(folder))
            for s in randomVitals(seed: 3, seconds: 600, series: [.cpuTotal, .memoryUsed, .networkIn]) { await store.record(s) }
            await store.close()
        }
        // Overwrite the middle of the file, leaving the header intact.
        let handle = try FileHandle(forUpdating: folder.database)
        let size = try handle.seekToEnd()
        #expect(size > 16_384)
        try handle.seek(toOffset: size / 2)
        handle.write(Data(repeating: 0xFF, count: 8_192))
        try handle.close()

        let store = try HistoryStore(configuration: configuration(folder))
        let report = await store.openReport
        guard case .damaged(let message) = report.recovered else {
            Issue.record("expected damaged, got \(String(describing: report.recovered))")
            return
        }
        #expect(!message.isEmpty)
        await store.record(cpuSample(1))
        await store.flush()
        #expect(try await store.storedSum("cpu.total") == 1_000_000_000)
    }

    @Test func damageFoundWhileRunningStartsAFreshFileWithoutStopping() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        let first = UsageSample(time: epoch.addingTimeInterval(4), durationNanoseconds: 4_000_000_000,
                                owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(7)])])
        await store.record(first)
        for second in 0..<10 { await store.record(cpuSample(Double(second))) }
        await store.flush()
        // SQLite's page cache hides bytes changed behind its back, so the damage is reported
        // the way SQLite reports it: the next write fails with SQLITE_CORRUPT.
        await store.injectWriteError(HistoryDatabaseError(code: 11, message: "database disk image is malformed"))
        await store.record(cpuSample(20))
        await store.record(UsageSample(time: epoch.addingTimeInterval(24), durationNanoseconds: 5_000_000_000,
                                       owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(5)])]))
        await store.flush()

        #expect(await store.runtimeRecoveries == 1)
        #expect(await store.lastError == nil)
        guard case .damaged = await store.openReport.recovered else {
            Issue.record("expected damaged, got \(String(describing: await store.openReport.recovered))")
            return
        }
        let moved = try #require(await store.openReport.movedAsideTo)
        // The damaged file is kept with what it held.
        let old = try Connection(path: moved.path)
        #expect(try old.integer("SELECT COUNT(*) FROM vitals") == 10)
        // The fresh file has what was still in memory, and the owner keeps its number and name.
        #expect(try await store.storedSum("cpu.total") == 1_000_000_000)
        let reader = try await store.makeReader()
        let owners = try await reader.ownerTotals(.cpuTime, in: everything, limit: 5)
        #expect(owners.owners.first?.owner?.name == "Owner 1")
        #expect(owners.total == 5)
        #expect(try await store.verify().isEmpty)
    }

    @Test func aWriteRolledBackKeepsItsNewSeriesAndOwners() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        // The series and owner rows are written first; the vitals insert then fails, as it does on
        // a full disk, and the whole transaction is rolled back.
        try await store.execute("CREATE TRIGGER refuse BEFORE INSERT ON vitals BEGIN SELECT RAISE(ABORT, 'refused'); END")
        await store.record(cpuSample(1))
        await store.record(UsageSample(time: epoch.addingTimeInterval(4), durationNanoseconds: 4_000_000_000,
                                       owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(7)])]))
        await store.flush()
        #expect(await store.lastError != nil)
        try await store.execute("DROP TRIGGER refuse")
        await store.flush()
        #expect(await store.lastError == nil)
        // The next write brings the samples, and the rows that name them.
        #expect(try await store.orphanUsageRows() == 0)
        let reader = try await store.makeReader()
        #expect(try await reader.totals(.cpuTotal, in: everything).sum == 1_000_000_000)
        let owners = try await reader.ownerTotals(.cpuTime, in: everything, limit: 5)
        #expect(owners.owners.first?.owner?.name == "Owner 1")
        #expect(owners.total == 7)
    }

    @Test func aClockSetBackDoesNotWriteEverySampleOnItsOwn() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        for second in 0..<20 { await store.record(cpuSample(Double(second))) }
        // The clock is set back ten minutes. The first sample after it is written at once with
        // what was held; the next ones wait for the flush interval (5 s) like any others.
        for second in 0..<3 { await store.record(cpuSample(Double(second) - 600)) }
        let reader = try await store.makeReader()
        let earlier = DateInterval(start: epoch.addingTimeInterval(-600), duration: 60)
        #expect(try await reader.totals(.cpuTotal, in: earlier).sampleCount == 1)
        for second in 3..<6 { await store.record(cpuSample(Double(second) - 600)) }
        #expect(try await reader.totals(.cpuTotal, in: earlier).sampleCount == 6)
        await store.flush()
        #expect(try await reader.totals(.cpuTotal, in: everything).sampleCount == 26)
    }

    @Test func anHourValueWaitsForTheHoursLastUsageInterval() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false))
        func sweep(_ seconds: Double, _ value: Int64) -> UsageSample {
            UsageSample(time: epoch.addingTimeInterval(seconds), durationNanoseconds: 4_000_000_000,
                        owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(value)])])
        }
        await store.record(sweep(3_594, 3))
        await store.record(sweep(3_598, 4))   // its 5-second interval stays open until the next sweep
        await store.record(cpuSample(3_601))  // the vitals are already in the next hour
        await store.maintain()
        await store.record(sweep(3_602, 5))
        await store.flush()
        await store.maintain()
        let db = try Connection(path: folder.database.path)
        let hour = TimeMath.milliseconds(epoch)
        #expect(try db.integer("SELECT max(sum) FROM hourly WHERE hour = \(hour)") == 7)
    }

    @Test func aClockSetBackLeavesTheOpenUsageIntervalOpen() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        func sweep(_ seconds: Double) -> UsageSample {
            UsageSample(time: epoch.addingTimeInterval(seconds), durationNanoseconds: 1_000_000_000,
                        owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(1)])])
        }
        for second in 1...20 { await store.record(sweep(Double(second))) }
        // The clock is set back ten minutes. The flush at the sixth sweep after it writes the
        // 5-second interval that is over (four sweeps), not the one still filling (two so far).
        for second in 1...6 { await store.record(sweep(Double(second) - 600)) }
        let reader = try await store.makeReader()
        let earlier = DateInterval(start: epoch.addingTimeInterval(-600), duration: 60)
        #expect(try await reader.ownerTotals(.cpuTime, in: earlier, limit: 5).total == 4)
        await store.flush()
        #expect(try await reader.ownerTotals(.cpuTime, in: earlier, limit: 5).total == 6)
        #expect(try await reader.ownerTotals(.cpuTime, in: everything, limit: 5).total == 26)
        #expect(try await store.verify().isEmpty)
    }

    @Test func findingOwnersTakesTheTextAsWritten() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        let memory = InMemoryHistory()
        let names = ["build_tool", "buildXtool", "50% done", "plain"]
        let owners = names.enumerated().map { Owner(id: OwnerID(kind: .app, key: "k\($0.offset)"), name: $0.element) }
        let sample = UsageSample(time: epoch.addingTimeInterval(4), durationNanoseconds: 4_000_000_000,
                                 owners: owners.map { OwnerReading(owner: $0, values: [.cpuTime: OwnerValue(7)]) })
        await store.record(sample); await memory.record(sample)
        await store.flush(); await memory.flush()
        let reader = try await store.makeReader()
        // `_` and `%` are characters of the name, not wildcards.
        #expect(try await reader.findOwners(matching: "d_t").map(\.name) == ["build_tool"])
        #expect(try await reader.findOwners(matching: "%").map(\.name) == ["50% done"])
        #expect(try await reader.findOwners(matching: "0% D").map(\.name) == ["50% done"])
        #expect(try await reader.findOwners(matching: "\\").isEmpty)
        #expect(Set(try await reader.findOwners(matching: "build").map(\.name)) == ["build_tool", "buildXtool"])
        for text in ["d_t", "%", "build", "plain"] {
            #expect(Set(try await reader.findOwners(matching: text).map(\.name)) == Set(try await memory.findOwners(matching: text).map(\.name)))
        }
    }

    @Test func aCrashKeepsEverythingUpToTheLastFlush() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        for second in 0..<30 { await store.record(cpuSample(Double(second))) }
        await store.flush()
        // Held in memory, not yet written: lost in a crash.
        await store.record(cpuSample(30.5))
        // Copy the files as they are on disk while the writer is still open, as after a crash.
        let crash = try TemporaryFolder()
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: folder.database.path + suffix) {
            try FileManager.default.copyItem(atPath: folder.database.path + suffix, toPath: crash.database.path + suffix)
        }
        #expect(FileManager.default.fileExists(atPath: crash.database.path + "-wal"))
        let recovered = try HistoryStore(configuration: configuration(crash))
        #expect(await recovered.openReport.recovered == nil)
        #expect(try await recovered.storedSum("cpu.total") == 30 * 1_000_000_000)
        #expect(await recovered.newestSampleTime() == epoch.addingTimeInterval(29))
        _ = store
    }

    @Test func readsDuringWritesSeeConsistentGrowingTotals() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder))
        await store.record(cpuSample(0))
        await store.flush()
        let reader = try await store.makeReader()
        let samples = 3_000

        let writer = Task {
            for second in 1...samples {
                await store.record(cpuSample(Double(second)))
                if second % 500 == 0 { await store.maintain() }
            }
            await store.flush()
        }
        var last: Int64 = 0
        var reads = 0
        var failures: [String] = []
        while !writer.isCancelled {
            do {
                let totals = try await reader.totals(.cpuTotal, in: everything)
                if totals.sum < last { failures.append("went down from \(last) to \(totals.sum)") }
                if totals.sum % 1_000_000_000 != 0 { failures.append("partial sample \(totals.sum)") }
                last = totals.sum
                _ = try await reader.series(.cpuTotal, in: everything, step: 10)
                reads += 1
            } catch {
                failures.append(String(describing: error))
            }
            if last == Int64(samples + 1) * 1_000_000_000 { break }
            if reads > 100_000 { break }
        }
        await writer.value
        #expect(failures.isEmpty, "\(failures.prefix(3))")
        #expect(reads > 1)
        #expect(try await reader.totals(.cpuTotal, in: everything).sum == Int64(samples + 1) * 1_000_000_000)
    }

    @Test func ownersKeepTheirNumberAcrossLaunchesAndTakeNewNames() async throws {
        let folder = try TemporaryFolder()
        let first = UsageSample(time: epoch.addingTimeInterval(4), durationNanoseconds: 4_000_000_000,
                                owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(100)])])
        do {
            let store = try HistoryStore(configuration: configuration(folder))
            await store.record(first)
            await store.close()
        }
        let renamed = Owner(id: owner(1).id, name: "Renamed", bundlePath: "/Applications/Renamed.app")
        let store = try HistoryStore(configuration: configuration(folder))
        await store.record(UsageSample(time: epoch.addingTimeInterval(9), durationNanoseconds: 5_000_000_000,
                                       owners: [OwnerReading(owner: renamed, values: [.cpuTime: OwnerValue(50)])]))
        await store.flush()
        let reader = try await store.makeReader()
        let totals = try await reader.ownerTotals(.cpuTime, in: everything, limit: 5)
        #expect(totals.owners.count == 1)
        #expect(totals.owners.first?.sum == 150)
        #expect(totals.owners.first?.owner?.name == "Renamed")
        let db = try Connection(path: folder.database.path)
        #expect(try db.integer("SELECT COUNT(*) FROM owners") == 1)
    }

    @Test func ninetySimulatedDaysKeepNinetyDaysAtTheRightWidths() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false, topOwners: 5))
        let clock = FakeClock()
        var vitals: [VitalsSample] = []
        var usage: [UsageSample] = []
        let days = 100
        var lastMaintenance = clock.wallNow()
        // One vitals sample per 2 minutes and one usage sample per 10 minutes keep the run short;
        // the tiers and their cutoffs are the real ones.
        for step in 0..<(days * 720) {
            clock.advance(120)
            let now = clock.wallNow()
            let v = VitalsSample(time: now, durationNanoseconds: 120_000_000_000,
                                 values: [SeriesValue(.cpuTotal, Int64(step % 997) * 1_000_000),
                                          SeriesValue(.memoryUsed, Int64(step % 13) << 30)])
            vitals.append(v)
            await store.record(v)
            if step % 5 == 0 {
                let u = UsageSample(time: now, durationNanoseconds: 600_000_000_000, owners: (0..<8).map {
                    OwnerReading(owner: owner($0), values: [.cpuTime: OwnerValue(Int64(($0 + 1) * (step % 31 + 1)) * 1_000_000)])
                })
                usage.append(u)
                await store.record(u)
            }
            if now.timeIntervalSince(lastMaintenance) >= 3_600 {
                lastMaintenance = now
                await store.maintain()
            }
        }
        await store.flush()
        await store.maintain()
        #expect(try await store.verify().isEmpty)

        let newest = TimeMath.milliseconds(clock.wallNow())
        let vitalsSpans = tierSpans(.vitals, newest: newest)
        let ownerSpans = tierSpans(.owners, newest: newest)
        let reader = try await store.makeReader()
        let points = try await reader.series(.cpuTotal, in: everything, step: 1).points
        let oldest = try #require(points.first)
        #expect(TimeMath.milliseconds(oldest.start) >= vitalsSpans[3].from)
        #expect(clock.wallNow().timeIntervalSince(oldest.start) <= 90 * 86_400 + 900)
        #expect(clock.wallNow().timeIntervalSince(oldest.start) > 89 * 86_400)
        for point in points {
            let t = TimeMath.milliseconds(point.start)
            let level = try #require(vitalsSpans.firstIndex { t >= $0.from && t < $0.to })
            // Samples are 2 minutes apart, so the finest two tiers hold one sample per bucket.
            #expect(point.width == max(TierLadder.vitals.tiers[level].width, 0))
        }
        for (level, span) in vitalsSpans.enumerated() {
            let totals = try await reader.totals(.cpuTotal, in: interval(span.from, span.to))
            #expect(totals.sum == vitals.rawSum("cpu.total", from: span.from, to: span.to), "vitals tier \(level)")
        }
        for (level, span) in ownerSpans.enumerated() {
            let totals = try await reader.ownerTotals(.cpuTime, in: interval(span.from, span.to), limit: 5)
            #expect(totals.total == usage.rawTotal(.cpuTime, from: span.from, to: span.to), "owner tier \(level)")
        }
        let file = await store.diskBytes()
        #expect(file < 50 * 1_024 * 1_024)
    }

    @Test func storeAndMemoryGiveIdenticalAnswers() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, topOwners: 4))
        let memory = InMemoryHistory(vitalsTiers: TestTiers.vitals, ownerTiers: TestTiers.owners, topOwners: 4)
        let vitals = randomVitals(seed: 61, seconds: 2_400, series: [.cpuTotal, .memoryUsed])
        let usage = randomUsage(seed: 61, seconds: 2_400, pool: 12, owners: 9)
        await ExactnessTests.feed(vitals, usage, store: store, memory: memory)
        await store.addMarker(Marker(time: epoch.addingTimeInterval(2_000), kind: .finding, owner: owner(3), detail: "x"))
        await memory.addMarker(Marker(time: epoch.addingTimeInterval(2_000), kind: .finding, owner: owner(3), detail: "x"))
        await store.flush()
        let reader = try await store.makeReader()
        let end = epoch.addingTimeInterval(2_400)
        for (range, step) in [(DateInterval(start: end.addingTimeInterval(-120), end: end), 1.0),
                              (DateInterval(start: end.addingTimeInterval(-600), end: end), 10.0),
                              (DateInterval(start: epoch, end: end), 60.0),
                              (DateInterval(start: epoch, end: end), 300.0)] {
            for descriptor in [SeriesDescriptor.cpuTotal, .memoryUsed] {
                let a = try await reader.series(descriptor, in: range, step: step)
                let b = try await memory.series(descriptor, in: range, step: step)
                #expect(a == b)
                #expect(!a.points.isEmpty)
            }
            for measure in [OwnerMeasure.cpuTime, .memory, .energy] {
                let a = try await reader.stackedOwners(measure, in: range, step: step, top: 3)
                let b = try await memory.stackedOwners(measure, in: range, step: step, top: 3)
                #expect(a == b)
                for p in a.points { #expect(abs(p.values.reduce(0, +) + p.other - p.total) <= 1e-9 * max(1, p.total)) }
            }
        }
        for offset in stride(from: 100.0, through: 2_390, by: 210) {
            let a = try await reader.ranking(.cpuTime, at: epoch.addingTimeInterval(offset), limit: 3)
            let b = try await memory.ranking(.cpuTime, at: epoch.addingTimeInterval(offset), limit: 3)
            #expect(a == b)
        }
        #expect(try await reader.markers(in: everything, kinds: []) == memory.markers(in: everything, kinds: []))
        let compare = try await reader.previousPeriod(.cpuTotal, in: DateInterval(start: end.addingTimeInterval(-300), end: end),
                                                      step: 60, period: 600)
        let direct = try await reader.series(.cpuTotal, in: DateInterval(start: end.addingTimeInterval(-900), end: end.addingTimeInterval(-600)), step: 60)
        #expect(compare.points.map(\.average) == direct.points.map(\.average))
        #expect(compare.points.first.map { $0.start.timeIntervalSince(direct.points[0].start) } == 600)
    }

    @Test func stretchTotalsGiveCoreSecondsWattHoursBytesAndPeakTime() async throws {
        let memory = InMemoryHistory()
        for second in 0..<60 {
            let cpu: Int64 = second == 42 ? 8_000_000_000 : 2_000_000_000
            await memory.record(VitalsSample(time: epoch.addingTimeInterval(Double(second) + 0.5), durationNanoseconds: 1_000_000_000,
                                             values: [SeriesValue(.cpuTotal, cpu), SeriesValue(.systemEnergy, 20_000_000_000),
                                                      SeriesValue(.networkIn, 1_000)]))
        }
        let range = DateInterval(start: epoch, duration: 60)
        let cpu = try await memory.totals(.cpuTotal, in: range)
        #expect(cpu.coreSeconds == 126.0)
        #expect(cpu.peak == 8)
        #expect(cpu.peakAt == epoch.addingTimeInterval(42.5))
        #expect(cpu.average == 126.0 / 60.0)
        let energy = try await memory.totals(.systemEnergy, in: range)
        #expect(energy.wattHours == 1_200.0 / 3_600.0)
        #expect(energy.average == 20)
        #expect(try await memory.totals(.networkIn, in: range).bytes == 60_000)
        #expect(try await memory.previousPeriodTotals(.cpuTotal, in: range, period: 3_600).sum == 0)
    }
}

@Suite struct OwnerIndexTests {
    /// The minute's maintenance looks up stale process instances by kind and last-seen time; with
    /// tens of thousands of instances that must be an index search, not a scan of every owner.
    @Test func staleProcessLookupUsesAnIndex() async throws {
        let folder = try TemporaryFolder()
        let config = configuration(folder, tiers: false)
        let store = try HistoryStore(configuration: config)
        await store.flush()
        let db = try Connection(path: config.fileURL.path)
        #expect(try db.text("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'owners_by_kind_seen'") == "owners_by_kind_seen")
        let plan = try db.statement("EXPLAIN QUERY PLAN SELECT id FROM owners WHERE kind = 'process-instance' AND last_seen < 5")
        var detail = ""
        while try plan.step() { detail += (plan.text(3) ?? "") + "\n" }
        #expect(detail.contains("owners_by_kind_seen"), "plan: \(detail)")
    }

    /// A file found damaged while running is replaced by a fresh one, which needs the index too.
    @Test func aFileReplacedWhileRunningHasTheIndex() async throws {
        let folder = try TemporaryFolder()
        let config = configuration(folder, tiers: false)
        let store = try HistoryStore(configuration: config)
        await store.record(VitalsSample(time: epoch, durationNanoseconds: 1_000_000_000, values: [SeriesValue(.cpuTotal, 1)]))
        await store.flush()
        await store.injectWriteError(HistoryDatabaseError(code: 11, message: "database disk image is malformed"))
        await store.record(VitalsSample(time: epoch.addingTimeInterval(1), durationNanoseconds: 1_000_000_000, values: [SeriesValue(.cpuTotal, 1)]))
        await store.flush()
        #expect(await store.runtimeRecoveries == 1)
        let db = try Connection(path: config.fileURL.path)
        #expect(try db.text("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'owners_by_kind_seen'") == "owners_by_kind_seen")
    }
}
