import Foundation
import Testing
@testable import SightglassEngine

@Suite struct ClusterFrequencyTests {
    @Test func averageIsResidencyWeightedOverActiveStates() {
        // Two idle/off states, then three active states mapped onto the table.
        let hz = ClusterFrequencyCalculator.averageActiveHz(residency: [500, 100, 1, 1, 2], table: [1_000, 2_000, 3_000])
        #expect(hz == (1_000.0 + 2_000 + 6_000) / 4)
        #expect(ClusterFrequencyCalculator.averageActiveHz(residency: [900, 0, 0], table: [1_000, 2_000]) == nil)   // idle
        #expect(ClusterFrequencyCalculator.averageActiveHz(residency: [1], table: [1_000, 2_000]) == nil)          // too few states
    }

    @Test func tableDecodesFrequencyVoltagePairsAndDropsZeros() {
        var data = Data()
        for (hz, mv) in [(UInt32(0), UInt32(0)), (744_000_000, 600), (2_748_000_000, 1_000)] {
            withUnsafeBytes(of: hz.littleEndian) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: mv.littleEndian) { data.append(contentsOf: $0) }
        }
        #expect(ClusterFrequencyCalculator.frequencies(data) == [744_000_000, 2_748_000_000])
    }

    /// On a Mac with the source, a real read gives frequencies in range; on one without (a hosted
    /// virtual machine), every reading is unavailable with a reason, never zero.
    @Test func realReadGivesFrequenciesOrAReason() async throws {
        let source = SystemClusterFrequencySource()
        let first = source.readFrequencies()
        #expect(first.performance.value == nil)          // the first call starts the window
        // Keep a core busy so at least one cluster is active.
        let busy = Task.detached { var x: UInt64 = 1; let end = Date().addingTimeInterval(0.3); while Date() < end { x = x &* 6364136223846793005 &+ 1 }; return x }
        try await Task.sleep(for: .milliseconds(300))
        _ = await busy.value
        let second = source.readFrequencies()
        print("CLUSTER-FREQUENCY P \(second.performance) E \(second.efficiency)")
        for reading in [first.performance, first.efficiency, second.performance, second.efficiency] {
            switch reading {
            case .measured(let hz), .estimated(let hz): #expect(hz > 300e6 && hz < 6e9)
            case .unavailable(let reason): #expect(!reason.isEmpty)
            }
        }
    }
}

/// Counts reads so a test can check the frequency is read only while a view holds it.
final class CountingFrequency: ClusterFrequencySource, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var reads: Int { lock.withLock { count } }
    func readFrequencies() -> (performance: Reading<Double>, efficiency: Reading<Double>) {
        lock.withLock { count += 1 }
        return (.measured(3.5e9), .measured(2.4e9))
    }
}

@Suite struct FrequencyDemandTests {
    @Test func readOnlyWhileAViewHoldsIt() async {
        var sources = EngineSources(machine: testMachine)
        sources.cpu = StubCPU(ticks: Scripted([CoreTicks(user: 0, system: 0, idle: 0, nice: 0), CoreTicks(user: 0, system: 0, idle: 0, nice: 0)]))
        let frequency = CountingFrequency()
        sources.clusterFrequency = frequency
        let sampler = Sampler(sources: sources, clock: ManualClock())
        var s = await sampler.sampleOnce(feeds: [.cpu])
        #expect(frequency.reads == 0)
        #expect(s.cpu.performanceFrequencyHz.reason == "Read only while a view shows it")
        await sampler.setFrequencyActive(true)     // the CPU panel
        await sampler.setFrequencyActive(true)     // and the CPU detail
        s = await sampler.sampleOnce(feeds: [.cpu])
        #expect(s.cpu.performanceFrequencyHz == .measured(3.5e9))
        await sampler.setFrequencyActive(false)    // the panel closes; the detail still holds it
        s = await sampler.sampleOnce(feeds: [.cpu])
        #expect(s.cpu.efficiencyFrequencyHz == .measured(2.4e9))
        await sampler.setFrequencyActive(false)
        s = await sampler.sampleOnce(feeds: [.cpu])
        #expect(frequency.reads == 2)
        #expect(s.cpu.performanceFrequencyHz.value == nil)
    }
}

/// States read from IOReport on an M3 Pro with five busy performance cores (2026-11-30), with the
/// chip's DVFS tables. The kernel's cycle counters of the busy processes gave 3,576 MHz (P) and
/// 2,640 MHz (E) in the same window.
@Suite struct ClusterChannelChoiceTests {
    static let pTable: [UInt32] = [696, 1092, 1356, 1596, 1884, 2172, 2424, 2616, 2808, 2988, 3144, 3288, 3420, 3576,
                                   3624, 3708, 3780, 3864, 3960, 4056].map { $0 * 1_000_000 }
    static let eTable: [UInt32] = [744, 1044, 1476, 2004, 2268, 2448, 2640, 2748].map { $0 * 1_000_000 }

    /// One state with all the residency: `index` counts IDLE as 0.
    static func states(_ count: Int, busy index: Int) -> [Int64] {
        (0..<count).map { $0 == index ? 48_000_000 : 0 }
    }

    static let channels: [(name: String, states: [Int64])] = [
        ("ECPU", states(9, busy: 8)),    // V7P0
        ("ECPM", states(9, busy: 7)),    // V6P1
        ("PCPU", states(21, busy: 20)),  // V19P0: the top state, whatever the load
        ("PCPM", states(21, busy: 14)),  // V13P6
    ]

    @Test func theClockChannelGivesTheFrequencyTheCoresRun() throws {
        let r = ClusterFrequencyCalculator.residency(Self.channels)
        let p = try #require(ClusterFrequencyCalculator.averageActiveHz(residency: r.performance, table: Self.pTable))
        let e = try #require(ClusterFrequencyCalculator.averageActiveHz(residency: r.efficiency, table: Self.eTable))
        #expect(p == 3_576_000_000)   // the cycle counters: 3,576 MHz (summing both channels gave 3,816)
        #expect(e == 2_640_000_000)   // the cycle counters: 2,640 MHz (summing both gave 2,694)
    }

    @Test func withoutAClockChannelTheComplexChannelIsUsed() throws {
        let older = Self.channels.filter { !$0.name.contains("CPM") }
        let r = ClusterFrequencyCalculator.residency(older)
        #expect(ClusterFrequencyCalculator.averageActiveHz(residency: r.performance, table: Self.pTable) == 4_056_000_000)
    }

    @Test func clustersOfOneKindAreSummed() {
        let two: [(name: String, states: [Int64])] = [("PCPM", [0, 1, 2]), ("PCPM1", [0, 3, 4, 5])]
        #expect(ClusterFrequencyCalculator.residency(two).performance == [0, 4, 6, 5])
    }
}
