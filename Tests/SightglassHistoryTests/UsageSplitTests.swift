import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

/// A process busy on one core, swept every 10 s while the finest owner buckets are 5 s wide: the
/// app's idle sweep. Unsplit, each sweep's 10 core-seconds went into the bucket of its end, so a
/// range that is not a whole number of sweeps was charged for up to one sweep before its start.
/// The recorder now cuts samples at bucket boundaries.
@Suite("Usage samples cut at bucket boundaries")
struct UsageSplitTests {
    let busy = OwnerID(kind: .process, key: "busy")

    func sweeps(_ count: Int, every seconds: Double, offset: Double = 0) -> [UsageSample] {
        (1...count).map { i in
            let cpu = Int64(seconds * 1e9)   // one core for the whole window
            return UsageSample(time: epoch.addingTimeInterval(offset + Double(i) * seconds), durationNanoseconds: cpu,
                               owners: [OwnerReading(owner: owner(1), values: [.cpuTime: OwnerValue(cpu), .memory: OwnerValue(64 << 20)])],
                               processes: [ProcessReading(pid: 4_242, name: "busy", owner: busy,
                                                          values: [.cpuTime: OwnerValue(cpu), .memory: OwnerValue(64 << 20)])])
        }
    }

    @Test func aRangeHoldsOnlyTheUsageInsideIt() async throws {
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false, topOwners: 10))
        let memory = InMemoryHistory(topOwners: 10)
        let width = TierLadder.owners.baseWidthMilliseconds
        for s in sweeps(12, every: 10, offset: 2.3) {
            for part in s.split(atBucketsOf: width) { await store.record(part); await memory.record(part) }
        }
        await store.flush(); await memory.flush()
        #expect(try await store.verify().isEmpty)
        let reader = try await store.makeReader()
        // 40 s, starting 7.7 s after a sweep: the process used exactly 40 core-seconds in it.
        let range = DateInterval(start: epoch.addingTimeInterval(30), duration: 40)
        let totals = try await reader.processTotals(.cpuTime, in: range, limit: 5)
        #expect(totals.processes.first?.sum == 40_000_000_000)
        #expect(totals == (try await memory.processTotals(.cpuTime, in: range, limit: 5)))
        let owners = try await reader.ownerTotals(.cpuTime, in: range, limit: 5)
        #expect(owners.total == 40_000_000_000)
        // Nothing is lost or made up over the whole recording.
        let all = try await reader.processTotals(.cpuTime, in: DateInterval(start: epoch, duration: 200), limit: 5)
        #expect(all.processes.first?.sum == 120_000_000_000)
    }

    @Test func twoRecordersOfOneDatabaseDoubleTheUsage() async throws {
        // The cause of the verifier's failure, as a fixture: the same sweeps written by two recorders.
        let memory = InMemoryHistory(topOwners: 10)
        for s in sweeps(12, every: 10, offset: 2.3) { await memory.record(s); await memory.record(s) }
        await memory.flush()
        let totals = try await memory.processTotals(.cpuTime, in: DateInterval(start: epoch.addingTimeInterval(30), duration: 40), limit: 5)
        #expect(totals.processes.first?.sum == 80_000_000_000)   // twice what one core can do in 40 s
    }

    @Test func unsplitSweepsChargeARangeForUsageBeforeIt() async throws {
        // Without the split, the edge error is up to one sweep window when a range is not a whole
        // number of sweeps: a 45-second range holds 4 or 5 sweeps of 10 s.
        let unsplit = InMemoryHistory(topOwners: 10), split = InMemoryHistory(topOwners: 10)
        for s in sweeps(12, every: 10, offset: 2.3) {
            await unsplit.record(s)
            for part in s.split(atBucketsOf: TierLadder.owners.baseWidthMilliseconds) { await split.record(part) }
        }
        await unsplit.flush(); await split.flush()
        let range = DateInterval(start: epoch.addingTimeInterval(30), duration: 45)
        #expect(try await unsplit.processTotals(.cpuTime, in: range, limit: 5).processes.first?.sum == 50_000_000_000)
        #expect(try await split.processTotals(.cpuTime, in: range, limit: 5).processes.first?.sum == 45_000_000_000)
    }

    @Test func splitConservesCountersAndKeepsGaugesWhole() {
        let sample = UsageSample(time: epoch.addingTimeInterval(12.345), durationNanoseconds: 10_000_000_000,
                                 owners: [OwnerReading(owner: owner(7), values: [.cpuTime: OwnerValue(1_000_000_007), .memory: OwnerValue(99)])])
        let parts = sample.split(atBucketsOf: 5_000)
        #expect(parts.count == 3)
        let cpu = parts.compactMap { $0.owners.first?.values[.cpuTime]?.value }
        #expect(cpu.reduce(0, +) == 1_000_000_007)                                     // exact
        // Window (2.345 s, 12.345 s]: 2.655 s, 5 s and 2.345 s of it fall in the three buckets.
        #expect(zip(cpu, [0.2655, 0.5, 0.2345]).allSatisfy { abs(Double($0) / 1_000_000_007 - $1) < 1e-6 })
        #expect(parts.compactMap { $0.owners.first?.values[.memory] }.count == 1)       // memory once, at the end
        #expect(parts.last?.owners.first?.values[.memory]?.value == 99)
        #expect(parts.map(\.durationNanoseconds).reduce(0, +) == 10_000_000_000)
        #expect(parts.last?.time == sample.time)
        #expect(zip(parts, [0, 5_000, 10_000]).allSatisfy { TimeMath.alignDown(TimeMath.milliseconds($0.time) - TimeMath.milliseconds(epoch), 5_000) == $1 })
    }

    @Test func aWindowEndingOnABoundaryStaysOutOfTheNextBucket() {
        // Window (0 s, 10 s]: all of it lies in the buckets of 0 s and 5 s, none in the one that starts at 10 s.
        let sample = UsageSample(time: epoch.addingTimeInterval(10), durationNanoseconds: 10_000_000_000,
                                 owners: [OwnerReading(owner: owner(7), values: [.cpuTime: OwnerValue(1_000_000_007), .memory: OwnerValue(99)])])
        let parts = sample.split(atBucketsOf: 5_000)
        #expect(parts.count == 2)
        #expect(parts.compactMap { $0.owners.first?.values[.cpuTime]?.value } == [500_000_003, 500_000_004])
        #expect(parts.last?.owners.first?.values[.memory]?.value == 99)
        #expect(parts.map(\.durationNanoseconds).reduce(0, +) == 10_000_000_000)
        #expect(parts.map { TimeMath.alignDown(TimeMath.milliseconds($0.time) - TimeMath.milliseconds(epoch), 5_000) } == [0, 5_000])
        // A window inside one bucket that ends on its far edge is placed in that bucket too.
        let short = UsageSample(time: epoch.addingTimeInterval(10), durationNanoseconds: 4_000_000_000, owners: [])
        let placed = short.split(atBucketsOf: 5_000)
        #expect(placed.count == 1)
        #expect(placed.first.map { TimeMath.alignDown(TimeMath.milliseconds($0.time) - TimeMath.milliseconds(epoch), 5_000) } == 5_000)
        #expect(placed.first?.durationNanoseconds == 4_000_000_000)
    }

    @Test func windowsInsideOneBucketOrLongerThanAMinuteAreUnchanged() {
        let inside = UsageSample(time: epoch.addingTimeInterval(4.5), durationNanoseconds: 4_000_000_000, owners: [])
        #expect(inside.split(atBucketsOf: 5_000) == [inside])
        let stalled = UsageSample(time: epoch.addingTimeInterval(400), durationNanoseconds: 300_000_000_000, owners: [])
        #expect(stalled.split(atBucketsOf: 5_000) == [stalled])
    }
}

/// On 2026-11-30 three copies of the app (release, development, measurement builds, each with its
/// own bundle identifier and so its own single-instance lock) recorded one database at once: the
/// machine-total rows of 5-second buckets held 8 to 11 samples covering 30 to 56 seconds of windows.
@Suite("One recorder per database")
struct RecorderLockTests {
    @Test func aSecondRecorderOfTheSameDatabaseIsRefused() throws {
        let folder = try TemporaryFolder()
        let database = folder.url.appendingPathComponent("history.sqlite")
        var first = RecorderLock.claim(database: database)
        #expect(first != nil)
        #expect(RecorderLock.claim(database: database) == nil)               // a second copy only reads
        #expect(RecorderLock.holder(database: database) == getpid())
        let other = folder.url.appendingPathComponent("other.sqlite")
        #expect(RecorderLock.claim(database: other) != nil)                  // another database is independent
        first = nil                                                          // the first copy quits
        #expect(RecorderLock.claim(database: database) != nil)
    }
}
