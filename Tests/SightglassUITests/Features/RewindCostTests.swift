import Darwin
import Foundation
import SightglassEngine
import SightglassHistory
@testable import SightglassUI
import Testing

/// Measures Rewind at ×120 over an hour of real SQLite history (35 series at 1 s, 600 owners
/// every 5 s). Runs only with SIGHTGLASS_MEASURE=1; prints the cost.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SIGHTGLASS_MEASURE"] == "1"))
struct RewindCostTests {
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    @Test func replayAtX120() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rewind-cost-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = HistoryConfiguration(fileURL: folder.appendingPathComponent("h.sqlite"))
        let store = try HistoryStore(configuration: configuration)
        let end = Date()
        let start = end.addingTimeInterval(-3_600)
        let series: [SeriesDescriptor] = [.cpuTotal, .cpuUser, .cpuSystem, .memoryUsed, .memoryApp, .memoryWired, .memoryCompressed,
                                          .memoryCached, .swapUsed, .networkIn, .networkOut, .diskRead, .diskWrite, .gpuUtilization,
                                          .gpuMemory, .systemEnergy, .cpuTemperature, .gpuTemperature, .thermalPressure, .batteryCharge,
                                          .selfCPU, .selfMemory, .selfEnergy, .memoryPressure] + (0..<11).map { SeriesDescriptor.core($0) }
        let owners = (0..<600).map { Owner(id: OwnerID(kind: .process, key: "p\($0)"), name: "Process \($0)") }
        for second in 0..<3_600 {
            let time = start.addingTimeInterval(Double(second) + 0.5)
            await store.record(VitalsSample(time: time, durationNanoseconds: 1_000_000_000,
                                            values: series.map { SeriesValue($0, Int64(second % 97) * 10_000_000) }))
            if second % 5 == 4 {
                await store.record(UsageSample(time: time, durationNanoseconds: 5_000_000_000, owners: owners.enumerated().map { i, o in
                    OwnerReading(owner: o, values: [.cpuTime: OwnerValue(Int64(600 - i) * 10_000)])
                }))
            }
        }
        await store.close()
        let reader = try HistoryReader(configuration: configuration)
        let model = RewindModel(source: HistoryRewindSource(reader: reader, cores: 11), playhead: RewindPlayhead(), now: { end })
        await model.prepare()
        model.speed = .x120

        // Frame time: one tick's work (move 12 s of history, read pages as needed, publish).
        var ticks: [Double] = []
        let cpu0 = Self.cpuSeconds()
        let wall0 = ContinuousClock.now
        for _ in 0..<300 {   // 300 ticks × 12 s = the whole hour, as ×120 plays it in 30 s
            let t0 = ContinuousClock.now
            await model.advance(by: 12)
            let d = ContinuousClock.now - t0
            ticks.append(Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1e3)
        }
        let work = Self.cpuSeconds() - cpu0
        let wall = ContinuousClock.now - wall0
        ticks.sort()
        print(String(format: "REWIND-COST x120 whole hour: model CPU %.3f s for 30 s of playback = %.2f%% of one core; tick median %.3f ms, p95 %.3f ms, max %.3f ms; pages read %d; work wall %@",
                     work, work / 30 * 100, ticks[ticks.count / 2], ticks[Int(Double(ticks.count) * 0.95)], ticks.last ?? 0,
                     model.pagesRead, "\(wall)"))

        // Real playback with the 10 Hz task for 5 s.
        await model.seek(to: 0)
        let cpu1 = Self.cpuSeconds()
        model.play()
        try await Task.sleep(for: .seconds(5))
        model.pause()
        let played = Self.cpuSeconds() - cpu1
        print(String(format: "REWIND-COST x120 real 5 s playback with the 10 Hz task: %.3f s CPU = %.2f%% of one core; position %.0f s into the hour",
                     played, played / 5 * 100, model.position?.timeIntervalSince(start) ?? -1))
        #expect(model.position.map { $0.timeIntervalSince(start) > 500 } == true)
    }
}
