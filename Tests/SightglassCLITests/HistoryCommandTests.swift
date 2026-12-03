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

    /// `--last` ends now, so it cannot be given with a start or an end; `--to` alone is the hour before it.
    @Test func lastIsNotCombinedWithFromOrToAndToAloneIsTheHourBefore() async throws {
        #expect(throws: UsageError.self) { try HistoryCLI.parse(["--last", "2h", "--to", "2027-01-15T08:00:00Z"], now: now) }
        #expect(throws: UsageError.self) { try HistoryCLI.parse(["--from", "2027-01-15T07:00:00Z", "--last", "2h"], now: now) }
        let end = Date(timeIntervalSince1970: 1_700_000_000)
        let to = try HistoryCLI.parse(["--to", "2023-11-14T22:13:20Z"], now: now)
        #expect(to.range == DateInterval(start: end.addingTimeInterval(-3_600), end: end))
        let from = try HistoryCLI.parse(["--from", "2023-11-14T22:13:20Z"], now: now)
        #expect(from.range == DateInterval(start: end, end: now))
        #expect(await HistoryCLI.run(["history", "--last", "2h", "--to", "2027-01-15T08:00:00Z"]) == 64)
    }

    /// An average or a peak that was not recorded is a dash, never "0%" or "0 °C".
    @Test func anUnrecordedAverageIsADash() {
        let degrees: (Double) -> String = { "\(Int($0.rounded())) °C" }
        #expect(HistoryCLI.recorded(nil, degrees) == "—")
        #expect(HistoryCLI.recorded(41.6, degrees) == "42 °C")
        #expect(HistoryCLI.recorded(0, degrees) == "0 °C")
    }

    /// Every receipt cell whose amount may be partly in "other" carries the ≈, Transferred too.
    @Test func aReceiptCellThatMayMissSomeIsMarked() {
        #expect(HistoryCLI.marked("1.2 GB", possiblyInOther: 4_096) == "≈ 1.2 GB")
        #expect(HistoryCLI.marked("1.2 GB", possiblyInOther: 0) == "1.2 GB")
    }

    /// `--db` naming a folder is a bad value: one line and exit 64, not a database error.
    @Test func aFolderAsTheDatabaseIsRefused() async {
        #expect(throws: UsageError.self) { try HistoryCLI.open(URL(fileURLWithPath: NSTemporaryDirectory())) }
        #expect(await HistoryCLI.run(["history", "--db", NSTemporaryDirectory()]) == 64)
    }

    /// A bare number is seconds at any length, and a length without end is refused.
    @Test func lastTakesBareSecondsAndRefusesInfinity() throws {
        #expect(HistoryCLI.duration("5") == 5 && HistoryCLI.duration("90") == 90 && HistoryCLI.duration("2h") == 7_200)
        #expect(try HistoryCLI.parse(["--last", "90"], now: now).range.duration == 90)
        #expect(throws: UsageError.self) { try HistoryCLI.parse(["--last", "inf"], now: now) }
        #expect(throws: UsageError.self) { try HistoryCLI.parse(["--last", "infd"], now: now) }
    }

    @Test func helpPrintsAndSucceeds() async {
        #expect(await HistoryCLI.run(["history", "--help"]) == 0)
        #expect(await HistoryCLI.run(["receipt", "-h"]) == 0)
        #expect(await HistoryCLI.run(["receipt", "--bogus", "x"]) == 64)
    }

    /// An option the other command takes is refused with exit 64, never accepted and ignored.
    @Test func optionsOfTheOtherCommandAreRefused() async throws {
        #expect(try HistoryCLI.problem(for: "history", HistoryCLI.parse(["--owner", "Xcode"], now: now)) == "--owner does not apply to history")
        #expect(try HistoryCLI.problem(for: "history", HistoryCLI.parse(["--no-worktree"], now: now)) != nil)
        #expect(try HistoryCLI.problem(for: "receipt", HistoryCLI.parse(["--worktree", "/w/api", "--step", "30"], now: now)) == "--step does not apply to receipt")
        #expect(try HistoryCLI.problem(for: "receipt", HistoryCLI.parse(["--worktree", "/w/api", "--owner", "Xcode"], now: now)) != nil)
        #expect(try HistoryCLI.problem(for: "history", HistoryCLI.parse(["--last", "2h", "--step", "30", "--count", "3"], now: now)) == nil)
        #expect(try HistoryCLI.problem(for: "receipt", HistoryCLI.parse(["--owner", "Xcode", "--owner", "swift", "--json"], now: now)) == nil)
        #expect(await HistoryCLI.run(["history", "--owner", "Xcode"]) == 64)
        #expect(await HistoryCLI.run(["receipt", "--owner", "Xcode", "--count", "3"]) == 64)
    }

    /// `receipt --worktree .` and `--worktree api/` name the folder as history recorded it.
    @Test func worktreeIsNamedByItsRealPath() {
        let here = FileManager.default.currentDirectoryPath
        #expect(HistoryCLI.canonical(".") == HistoryCLI.canonical(here))
        #expect(HistoryCLI.canonical(here + "/") == HistoryCLI.canonical(here))
        #expect(HistoryCLI.canonical(".").hasPrefix("/") && !HistoryCLI.canonical(here + "/").hasSuffix("/"))
        #expect(HistoryCLI.canonical("/nonexistent-folder/x") == "/nonexistent-folder/x")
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
