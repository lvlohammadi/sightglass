import Foundation
import Testing
import SightglassEngine
import SightglassHistory
@testable import SightglassInsights

@Suite struct LedgerTests {
    /// Spotify busy from minute 0 to 40, history to minute 70.
    func history() async -> InMemoryHistory {
        await cpuSynth(rate: 1.2, busy: [0...40], span: 70).build()
    }

    func evaluate(_ h: InMemoryHistory, _ minute: Double, lookback: TimeInterval = 3_600) async throws -> [Finding] {
        var t = InsightThresholds()
        t.lookback = lookback
        return try await Rules.run(.sustainedCPU, context(h, now: at(minute), thresholds: t)).findings
    }

    @Test func oneEpisodeIsOneFindingAcrossEvaluations() async throws {
        let h = await history()
        var ledger = FindingLedger()
        var ids: Set<String> = []
        for minute in stride(from: 12.0, through: 38, by: 2) {
            let current = ledger.apply(try await evaluate(h, minute), at: at(minute))
            #expect(current.count == 1)
            #expect(current.first?.status == .open(since: at(0)))
            ids.formUnion(current.map(\.id))
        }
        #expect(ids.count == 1, "the same episode keeps one identity")
        // The condition ends at minute 40: the finding resolves and is not repeated afterwards.
        for minute in stride(from: 44.0, through: 70, by: 2) {
            let current = ledger.apply(try await evaluate(h, minute), at: at(minute))
            #expect(current.count == 1)
            #expect(current.first?.status == .resolved(at: at(40)))
            #expect(current.first?.id == ids.first)
        }
    }

    @Test func slidingWindowKeepsTheIdentity() async throws {
        // A 20-minute lookback: the episode's start as read slides forward each evaluation.
        let h = await history()
        var ledger = FindingLedger()
        var ids: Set<String> = []
        for minute in stride(from: 12.0, through: 40, by: 1) {
            let found = try await evaluate(h, minute, lookback: 1_200)
            ids.formUnion(ledger.apply(found, at: at(minute)).map(\.id))
        }
        #expect(ids.count == 1)
        #expect(ledger.current.first?.episode.start == at(0))
    }

    @Test func dismissedStaysDismissedUntilANewEpisode() async throws {
        let h = await cpuSynth(rate: 1.2, busy: [0...15, 40...55], span: 60).build()
        var ledger = FindingLedger()
        let first = ledger.apply(try await evaluate(h, 12), at: at(12))
        let id = try #require(first.first?.id)
        ledger.dismiss(id, at: at(12))
        let later = ledger.apply(try await evaluate(h, 14), at: at(14))
        #expect(later.first?.status == .dismissed(at: at(12)))
        // The episode ends; it stays dismissed.
        #expect(ledger.apply(try await evaluate(h, 30), at: at(30)).first?.status == .dismissed(at: at(12)))
        // A new episode from minute 40 is a new, open finding.
        let again = ledger.apply(try await evaluate(h, 55), at: at(55))
        #expect(again.count == 2)
        let open = try #require(ledger.open.first)
        #expect(open.id != id)
        #expect(open.episode.start == at(40))
    }

    @Test func findingThatDisappearsResolvesAndOldOnesAreDropped() async throws {
        let h = await history()
        var ledger = FindingLedger(retention: 3_600)
        ledger.apply(try await evaluate(h, 30), at: at(30))
        // Nothing is produced (the owner's data is gone from the lookback); the open finding resolves.
        ledger.apply([], at: at(31))
        #expect(ledger.current.first?.status == .resolved(at: at(30)))
        ledger.apply([], at: at(200))
        #expect(ledger.current.isEmpty)
    }

    @Test func ledgerRoundTripsThroughJSON() async throws {
        let h = await history()
        var ledger = FindingLedger()
        ledger.apply(try await evaluate(h, 30), at: at(30))
        let data = try JSONEncoder().encode(ledger)
        let back = try JSONDecoder().decode(FindingLedger.self, from: data)
        #expect(back == ledger)
    }
}
