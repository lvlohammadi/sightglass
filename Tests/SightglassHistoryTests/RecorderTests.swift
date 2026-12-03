import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory

private struct NoBundleNames: BundleNameResolving {
    func displayName(forBundleAt path: String) -> String? { nil }
}

private struct NoFiles: FileProbing {
    func kind(atPath path: String) -> FileKind? { nil }
    func text(atPath path: String) -> String? { nil }
}

/// 25% of 11 cores for one second, in core-nanoseconds.
private let quarter: Int64 = 2_750_000_000

private func tick(_ recorder: HistoryRecorder, _ clock: FakeClock, count: Int, cpu: Double = 0.25,
                  thermal: ThermalPressure = .nominal) async {
    for _ in 0..<count {
        clock.advance(1)
        await recorder.ingest(snapshot(cpu: cpu, thermal: thermal))
    }
}

@Suite("Recorder: gaps, clock changes and markers")
struct RecorderTests {
    @Test func sleepIsRecordedAsAGapAndNeverInterpolated() async throws {
        let clock = FakeClock()
        let memory = InMemoryHistory()
        let recorder = HistoryRecorder(writer: memory, clock: clock)
        await tick(recorder, clock, count: 120)
        let beforeSleep = clock.wallNow()
        clock.sleep(3_600)
        await tick(recorder, clock, count: 61)
        await recorder.stop()

        let gaps = await memory.gaps(in: everything)
        #expect(gaps.count == 1)
        let gap = try #require(gaps.first)
        #expect(gap.reason == .sleep)
        #expect(gap.start == beforeSleep)
        #expect(gap.end == beforeSleep.addingTimeInterval(3_600))   // one second before the first sample after waking

        let range = DateInterval(start: epoch, end: clock.wallNow().addingTimeInterval(1))
        let series = try await memory.series(.cpuTotal, in: range, step: 1)
        #expect(series.gaps == gaps)
        #expect(series.points.count == 181)
        #expect(!series.points.contains { $0.start >= gap.start.addingTimeInterval(1) && $0.start < gap.end })
        // The first sample after waking covers one second, not the hour asleep.
        let afterWake = try #require(series.points.first { $0.start >= gap.end })
        #expect(afterWake.coveredSeconds == 1)
        #expect(afterWake.average == 2.75)
        let totals = try await memory.totals(.cpuTotal, in: range)
        #expect(totals.sum == 181 * quarter)
        #expect(totals.coveredSeconds == 181)
        #expect(totals.coreSeconds == 181 * 2.75)
    }

    @Test func clockSetBackwardsKeepsEverySampleAndLeavesAMarker() async throws {
        let clock = FakeClock()
        let folder = try TemporaryFolder()
        let store = try HistoryStore(configuration: configuration(folder, tiers: false))
        let recorder = HistoryRecorder(writer: store, clock: clock)
        await tick(recorder, clock, count: 600)
        clock.setWall(by: -300)
        await tick(recorder, clock, count: 600)
        await recorder.stop()
        await store.maintain()
        let reader = try await store.makeReader()

        let markers = try await reader.markers(in: everything, kinds: [.clockChange])
        #expect(markers.count == 1)
        #expect(markers.first?.value == -300)
        let totals = try await reader.totals(.cpuTotal, in: everything)
        #expect(totals.sum == 1_200 * quarter)
        #expect(totals.sampleCount == 1_200)
        #expect(totals.coveredSeconds == 1_200)
        // The overlapped five minutes hold two samples per second; the average is still exact.
        let overlap = DateInterval(start: epoch.addingTimeInterval(400), duration: 100)
        let points = try await reader.series(.cpuTotal, in: overlap, step: 1).points
        #expect(points.allSatisfy { $0.sampleCount == 2 && $0.average == 2.75 })
        #expect(try await reader.gaps(in: everything).isEmpty)
    }

    @Test func clockSetForwardLeavesAGapOfInstantsThatNeverHappened() async throws {
        let clock = FakeClock()
        let memory = InMemoryHistory()
        let recorder = HistoryRecorder(writer: memory, clock: clock)
        await tick(recorder, clock, count: 30)
        let before = clock.wallNow()
        clock.setWall(by: 600)
        await tick(recorder, clock, count: 30)
        let gaps = await memory.gaps(in: everything)
        #expect(gaps == [Gap(start: before.addingTimeInterval(1), end: before.addingTimeInterval(601), reason: .clockChange)])
        #expect(await memory.markers(in: everything, kinds: [.clockChange]).first?.value == 600)
        #expect(try await memory.totals(.cpuTotal, in: everything).sum == 60 * quarter)
    }

    @Test func stallPauseAndNotRunningAreGaps() async throws {
        let clock = FakeClock()
        let memory = InMemoryHistory()
        let recorder = HistoryRecorder(writer: memory, clock: clock)
        await tick(recorder, clock, count: 10)
        clock.advance(30)   // awake, but no samples for 30 s
        await tick(recorder, clock, count: 10)
        await recorder.pause()
        let pausedAt = clock.wallNow()
        await tick(recorder, clock, count: 20)   // ignored while paused
        await recorder.resume()
        await tick(recorder, clock, count: 10)
        await recorder.stop()

        // A second launch an hour later.
        clock.advance(3_600)
        let relaunch = HistoryRecorder(writer: memory, clock: clock)
        let newest = try #require(await memory.newestSampleTime())
        await tick(relaunch, clock, count: 5)

        let gaps = await memory.gaps(in: everything)
        #expect(gaps.map(\.reason) == [.stalled, .paused, .notRunning])
        #expect(gaps[1].start == pausedAt)
        #expect(gaps[2].start == newest)
        #expect(try await memory.totals(.cpuTotal, in: everything).sampleCount == 35)
    }

    @Test func pausingBeforeTheFirstSnapshotPauses() async throws {
        let clock = FakeClock()
        let memory = InMemoryHistory()
        let recorder = HistoryRecorder(writer: memory, clock: clock)
        await recorder.pause()
        let pausedAt = clock.wallNow()
        await tick(recorder, clock, count: 20)   // ignored while paused
        #expect(try await memory.totals(.cpuTotal, in: everything).sampleCount == 0)
        #expect(await memory.gaps(in: everything).isEmpty)
        await recorder.resume()
        // Paused again before a snapshot arrived: still one pause, from the first instant.
        await recorder.pause()
        await tick(recorder, clock, count: 5)
        await recorder.resume()
        await tick(recorder, clock, count: 10)
        await recorder.stop()

        let gaps = await memory.gaps(in: everything)
        #expect(gaps.map(\.reason) == [.paused])
        #expect(gaps.first?.start == pausedAt)
        #expect(try await memory.totals(.cpuTotal, in: everything).sampleCount == 10)
    }

    @Test func theQuietCadenceOfTenSecondsIsNotAStall() async throws {
        // Efficient mode with nothing on screen: one snapshot every 10 s, up to 12.5 s with the
        // timer's tolerance. Every second of it is recorded and nothing is a gap.
        let clock = FakeClock()
        let memory = InMemoryHistory()
        let recorder = HistoryRecorder(writer: memory, clock: clock)
        for index in 0..<30 {
            clock.advance(index % 2 == 0 ? 10 : 12.5)
            await recorder.ingest(snapshot(cpu: 0.25))
        }
        await recorder.stop()
        #expect(await memory.gaps(in: everything).isEmpty)
        let totals = try await memory.totals(.cpuTotal, in: everything)
        #expect(totals.sampleCount == 30)
        // The first sample has no window to measure (one nominal second); the other 29 cover
        // 14 windows of 10 s and 15 of 12.5 s.
        let expectedSeconds: Double = 1 + 14 * 10 + 15 * 12.5
        #expect(totals.coveredSeconds == expectedSeconds)
        #expect(totals.average == 2.75)
    }

    @Test func thermalLaunchAndSpikeMarkers() async throws {
        let clock = FakeClock()
        let memory = InMemoryHistory()
        let recorder = HistoryRecorder(writer: memory, clock: clock)
        await tick(recorder, clock, count: 20, cpu: 0.1)
        await tick(recorder, clock, count: 1, cpu: 0.95)
        await tick(recorder, clock, count: 5, cpu: 0.1, thermal: .serious)

        func attribution(_ names: [Int]) -> Attribution {
            var owners: [OwnerUsage] = []
            for index in names {
                var usage = OwnerUsage.empty(owner: owner(index))
                usage.cpu = .measured(0.5)
                owners.append(usage)
            }
            return Attribution(owners: owners, worktrees: [], totalProcessCount: names.count, unreadableProcessCount: 0,
                               threadCount: 0, attributedCPUFraction: .measured(1), elapsedSeconds: 2)
        }
        clock.advance(1)
        await recorder.ingest(snapshot(cpu: 0.1, attribution: attribution([1, 2]), thermal: .serious))
        clock.advance(1)
        await recorder.ingest(snapshot(cpu: 0.1, attribution: attribution([1, 2, 3]), thermal: .serious))

        let markers = await memory.markers(in: everything, kinds: [])
        #expect(markers.map(\.kind) == [.spike, .thermalChange, .launch])
        #expect(markers[0].value == 0.95)
        #expect(markers[1].value == 2)
        #expect(markers[2].owner?.id == owner(3).id)
    }

    @Test func everyNewSweepIsRecordedOnceEvenWhenItsNumbersRepeat() async throws {
        let clock = FakeClock()
        let memory = InMemoryHistory()
        let recorder = HistoryRecorder(writer: memory, clock: clock)
        var usage = OwnerUsage.empty(owner: owner(1))
        usage.cpu = .measured(0.5)
        let same = Attribution(owners: [usage], worktrees: [], totalProcessCount: 1, unreadableProcessCount: 0,
                               threadCount: 0, attributedCPUFraction: .measured(1), elapsedSeconds: 2)
        // Sweeps 2, 2 (carried over), 3 and 4, all with identical figures; 1 s apart.
        for sequence in [UInt64(2), 2, 3, 4] {
            clock.advance(1)
            await recorder.ingest(snapshot(cpu: 0.1, attribution: same, sequence: sequence))
        }
        await recorder.stop()
        // Three sweeps of one core-second each (0.5 cores × 2 s).
        #expect(try await memory.ownerTotals(.cpuTime, in: everything, limit: 5).total == 3_000_000_000)
    }

    @Test(arguments: [UInt64(51), 52, 53])
    func engineAttributionBridgesToExactIntegerDeltas(seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        var aggregator = OwnerAggregator(classifier: OwnerClassifier(bundleNames: NoBundleNames()),
                                         worktrees: WorktreeResolver(files: NoFiles()))
        let apps = (0..<40).map { "/Applications/App\($0).app/Contents/MacOS/App\($0)" }
        var processes: [ProcessCounters] = []
        for pid in 1_000..<1_300 {
            let app = apps[Int.random(in: 0..<apps.count, using: &rng)]
            processes.append(ProcessCounters(
                pid: Int32(pid), parentPid: 1, responsiblePid: nil, uid: 501, startTimeMicroseconds: 1_000, name: "p\(pid)",
                executablePath: app, arguments: nil, workingDirectory: nil,
                cpuTimeNanoseconds: UInt64.random(in: 0...900_000_000_000, using: &rng), footprintBytes: 1_000,
                diskBytesRead: UInt64.random(in: 0...1 << 40, using: &rng), diskBytesWritten: 0,
                energyNanojoules: UInt64.random(in: 0...1 << 44, using: &rng), wakeups: 0, threadCount: 1))
        }
        let t0 = MonotonicTime(nanoseconds: 50_000_000_000)
        _ = aggregator.aggregate(sweep: ProcessSweep(processes: processes, totalCount: 300, unreadableCount: 0, takenAtMicroseconds: 5_000_000),
                                 at: t0, systemBusyCores: .unavailable(""))
        var later = processes
        var deltas: [Int32: (cpu: Int64, energy: Int64, read: Int64)] = [:]
        for i in later.indices {
            let cpu = UInt64.random(in: 0...20_000_000_000, using: &rng)
            let energy = UInt64.random(in: 0...90_000_000_000, using: &rng)
            let read = UInt64.random(in: 0...3_000_000_000, using: &rng)
            later[i].cpuTimeNanoseconds += cpu
            later[i].energyNanojoules += energy
            later[i].diskBytesRead += read
            deltas[later[i].pid] = (Int64(cpu), Int64(energy), Int64(read))
        }
        // The same classification the aggregator uses, to know each process's owner.
        var classifier = OwnerClassifier(bundleNames: NoBundleNames())
        let classification = classifier.classify(later)
        var expected: [OwnerID: (cpu: Int64, energy: Int64, read: Int64)] = [:]
        for (pid, delta) in deltas {
            let id = try #require(classification.owners[pid]?.id)
            let sum = expected[id] ?? (0, 0, 0)
            expected[id] = (sum.cpu + delta.cpu, sum.energy + delta.energy, sum.read + delta.read)
        }
        let elapsed = UInt64.random(in: 1_700_000_000...5_300_000_000, using: &rng)
        let aggregated = aggregator.aggregate(
            sweep: ProcessSweep(processes: later, totalCount: 300, unreadableCount: 0, takenAtMicroseconds: 7_000_000),
            at: MonotonicTime(nanoseconds: t0.nanoseconds + elapsed), systemBusyCores: .unavailable(""))
        let attribution = try #require(aggregated)
        let usage = try #require(SnapshotBridge.usage(attribution, time: epoch))
        #expect(usage.durationNanoseconds == Int64(elapsed))
        #expect(usage.owners.count == expected.count)
        for reading in usage.owners {
            let want = try #require(expected[reading.owner.id])
            #expect(reading.values[.cpuTime]?.value == want.cpu, "cpu \(reading.owner.name)")
            #expect(reading.values[.energy]?.value == want.energy, "energy \(reading.owner.name)")
            #expect(reading.values[.diskRead]?.value == want.read, "read \(reading.owner.name)")
        }
    }

    @Test func snapshotBridgeConvertsUnitsAndLeavesUnavailableOut() {
        var s = snapshot(cpu: 0.5)
        s.cpu.cores = [CoreUsage(index: 6, kind: .performance, usage: .measured(1)),
                       CoreUsage(index: 0, kind: .efficiency, usage: .unavailable("x"))]
        s.battery = .unavailable("x")
        s.battery.systemPowerWatts = .estimated(12.5)
        s.thermal.cpuTemperatureCelsius = .measured(48.25)
        s.memory.usedBytes = .measured(9 << 30)
        let sample = SnapshotBridge.vitals(s, time: epoch, durationNanoseconds: 2_000_000_000)
        let values = Dictionary(uniqueKeysWithValues: sample.values.map { ($0.descriptor.key, $0) })
        #expect(values["cpu.total"]?.value == 2_000_000_000)          // 0.5 × 2 cores × 2 s
        #expect(values["cpu.core.6"]?.value == 2_000_000_000)
        #expect(values["cpu.core.0"] == nil)
        #expect(values["power.system"]?.value == 25_000_000_000)     // 12.5 W × 2 s = 25 J
        #expect(values["power.system"]?.estimated == true)
        #expect(values["thermal.cpu"]?.value == 48_250)
        #expect(values["memory.used"]?.value == 9 << 30)
        #expect(values["thermal.pressure"]?.value == 0)
        #expect(values["network.in"] == nil && values["battery.charge"] == nil)
    }

    /// The series the insights rules read: free disk, fastest fan, connected, on battery.
    @Test func snapshotBridgeRecordsWhatTheInsightsRulesRead() {
        var s = snapshot(cpu: 0.2)
        s.disk.volumes = [VolumeSpace(name: "Macintosh HD", mountPoint: "/", totalBytes: 494_000_000_000,
                                      availableBytes: 64_000_000_000, purgeableBytes: .unavailable("x"), isBoot: true)]
        s.thermal.fans = .measured([Fan(index: 0, rpm: 1_200, minimumRPM: nil, maximumRPM: nil),
                                    Fan(index: 1, rpm: 2_450.4, minimumRPM: nil, maximumRPM: nil)])
        s.network.primaryName = "en0"
        s.windows[.network] = FeedWindow(start: nil, end: epoch)
        s.battery.isPresent = true
        s.battery.isOnACPower = .measured(false)
        let values = Dictionary(uniqueKeysWithValues: SnapshotBridge.vitals(s, time: epoch, durationNanoseconds: 1_000_000_000)
            .values.map { ($0.descriptor.key, $0.value) })
        #expect(values["disk.available"] == 64_000_000_000)
        #expect(values["disk.capacity"] == 494_000_000_000)
        #expect(values["thermal.fan"] == 2_450)
        #expect(values["network.connected"] == 1)
        #expect(values["power.onBattery"] == 1)
        s.network.primaryName = nil
        s.battery.isOnACPower = .measured(true)
        let off = Dictionary(uniqueKeysWithValues: SnapshotBridge.vitals(s, time: epoch, durationNanoseconds: 1_000_000_000)
            .values.map { ($0.descriptor.key, $0.value) })
        #expect(off["network.connected"] == 0)
        #expect(off["power.onBattery"] == 0)
    }

    @Test func aFanSpeedThatIsNotANumberIsNotRecorded() {
        func fan(_ speeds: [Double]) -> Int64? {
            var s = snapshot(cpu: 0.1)
            s.thermal.fans = .measured(speeds.enumerated().map { Fan(index: $0.offset, rpm: $0.element, minimumRPM: nil, maximumRPM: nil) })
            return SnapshotBridge.vitals(s, time: epoch, durationNanoseconds: 1_000_000_000).values
                .first { $0.descriptor.key == "thermal.fan" }?.value
        }
        #expect(fan([.nan]) == nil)
        #expect(fan([.infinity]) == nil)
        #expect(fan([.nan, 1_800.4]) == 1_800)
        #expect(fan([1_200, 2_450.6]) == 2_451)
    }
}
