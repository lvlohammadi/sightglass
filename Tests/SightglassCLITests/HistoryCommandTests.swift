import Foundation
import SightglassEngine
import SightglassHistory
@testable import SightglassCLI
import Testing

@Suite struct HistoryCommandTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func parsesRangesAndSubjects() throws {
        let last = try HistoryCLI.parse(["--last", "2h", "--count", "3"], now: now)
        #expect(last.range == DateInterval(start: now.addingTimeInterval(-7_200), end: now))
        #expect(last.count == 3)
        let explicit = try HistoryCLI.parse(["--from", "2027-01-15T07:00:00Z", "--to", "2027-01-15T08:00:00Z", "--worktree", "/w/api"], now: now)
        #expect(explicit.range.duration == 3_600)
        #expect(explicit.worktree == .some("/w/api"))
        #expect(try HistoryCLI.parse(["--owner", "Xcode", "--owner", "swift"], now: now).owners == ["Xcode", "swift"])
        #expect(throws: UsageError.self) { try HistoryCLI.parse(["--last", "soon"], now: now) }
        #expect(throws: UsageError.self) { try HistoryCLI.parse(["--from", "2027-01-15T08:00:00Z", "--to", "2027-01-15T07:00:00Z"], now: now) }
        #expect(HistoryCLI.duration("90s") == 90 && HistoryCLI.duration("7d") == 604_800)
        #expect(try Arguments.parse(["vitals", "--sample"]).sample)
    }

    @Test func helpPrintsAndSucceeds() async {
        #expect(await HistoryCLI.run(["history", "--help"]) == 0)
        #expect(await HistoryCLI.run(["receipt", "-h"]) == 0)
        #expect(await HistoryCLI.run(["receipt", "--bogus", "x"]) == 64)
    }

    /// Owner rows plus the remainder add up to the machine's core time (no 92 min under 3 h 41 min).
    @Test func ownerRowsAddUpWithTheRemainder() {
        let rows = HistoryCLI.ownerShares([(name: "Xcode", coreSeconds: 3_600), (name: "Everything else", coreSeconds: 1_920)],
                                          totalCoreSeconds: 13_260)
        #expect(rows.count == 3 && rows.last?.isRemainder == true)
        #expect(abs(rows.map(\.coreSeconds).reduce(0, +) - 13_260) < 1e-9)
        #expect(abs(rows.compactMap(\.share).reduce(0, +) - 1) < 1e-9)
        // Without a recorded total there is no remainder, and shares are of the rows.
        let noTotal = HistoryCLI.ownerShares([(name: "A", coreSeconds: 1), (name: "B", coreSeconds: 3)], totalCoreSeconds: nil)
        #expect(noTotal.count == 2 && noTotal[1].share == 0.75)
    }
}
