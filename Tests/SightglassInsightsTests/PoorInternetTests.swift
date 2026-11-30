import Foundation
import SightglassHistory
@testable import SightglassInsights
import Testing

@Suite struct PoorInternetTests {
    /// Probe rounds every 15 s for 30 minutes; minutes 10–25 lose a third of the probes and
    /// answer in 220 ms, the rest answer in 20 ms.
    func synth(poorFrom: Int = 600, poorTo: Int = 1_500) -> Synth {
        var s = Synth()
        s.gauge(.internetLoss, from: epoch, seconds: 1_800, every: 15) { i in (i >= poorFrom && i < poorTo && (i / 15) % 3 == 0) ? 1 : 0 }
        s.gauge(.internetLatency, from: epoch, seconds: 1_800, every: 15) { i in (i >= poorFrom && i < poorTo) ? 220 : 20 }
        return s
    }

    @Test func aSustainedPoorStretchIsAFinding() async throws {
        let f = try #require(try await run(.poorInternet, synth(), now: at(30)).findings.first)
        #expect(f.rule == .poorInternet)
        #expect(f.facts.first { $0.label == "poor for" }?.value == 900)
        #expect(f.facts.first { $0.label == "highest round trip" }?.value == 220)
        #expect(f.summary.contains("poor for 15 m"))
    }

    @Test func aShortDipIsNotAndMissingDataIsANote() async throws {
        #expect(try await run(.poorInternet, synth(poorFrom: 600, poorTo: 840), now: at(30)).findings.isEmpty)   // 4 minutes
        let none = try await run(.poorInternet, Synth(), now: at(30))
        #expect(none.findings.isEmpty && !none.notes.isEmpty)
    }
}
