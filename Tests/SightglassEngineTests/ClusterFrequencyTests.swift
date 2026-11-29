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
