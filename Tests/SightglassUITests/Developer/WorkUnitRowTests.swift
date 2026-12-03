import Foundation
import SightglassDeveloper
import SightglassEngine
import Testing
@testable import SightglassUI

/// The recent list of builds, tests and installs: outcome, duration, and the comparison with
/// the run of the same command before.
@MainActor @Suite struct WorkUnitRowTests {
    private func unit(_ id: String, start: Double, seconds: Double, status: Int32 = 0, args: [String] = ["swift", "build"],
                      worktree: String = "/Users/dev/shop-wt/search") -> WorkUnit {
        DeveloperPreviewData.unit(id, .build, args, worktree: worktree, start: start, seconds: seconds, processes: 3, status: status)
    }

    @Test func rowsAreNewestFirstWithOutcomeDurationAndComparison() throws {
        let rows = WorkUnitRow.rows(DeveloperPreviewData.finished)
        #expect(rows.map(\.id) == ["u4", "u3", "u2", "u1"])
        // The second swift build took 58 s; the one before it, 74 s.
        let newest = try #require(rows.first)
        #expect(newest.label == "swift build" && newest.place == "search")
        #expect(newest.outcome == .succeeded && newest.outcomeText == "succeeded" && newest.outcomeHelp == "Succeeded: exit status 0")
        #expect(newest.duration == Shown(text: "58 s"))
        #expect(newest.comparison == Shown(text: "16 s faster"))
        #expect(newest.comparisonHelp == "The run before it took 1 m 14 s")
        // The failed test run: the status is in the tooltip; no earlier test run, so no comparison.
        let failed = try #require(rows.first { $0.id == "u3" })
        #expect(failed.outcome == .failed(status: 1) && failed.outcomeText == "failed" && failed.outcomeHelp == "Failed: exit status 1")
        #expect(failed.comparison == nil && failed.comparisonHelp.isEmpty)
        // The first build has nothing before it.
        let first = try #require(rows.first { $0.id == "u1" })
        #expect(first.duration == Shown(text: "1 m 14 s") && first.comparison == nil)
    }

    @Test func aSlowerRunSaysSoAndAnEqualOneSaysSameTime() throws {
        let slower = WorkUnitRow.rows([unit("a", start: -500, seconds: 40), unit("b", start: -100, seconds: 48)])
        #expect(try #require(slower.first).comparison == Shown(text: "8 s slower"))
        let level = WorkUnitRow.rows([unit("a", start: -500, seconds: 40.2), unit("b", start: -100, seconds: 40.4)])
        #expect(try #require(level.first).comparison == Shown(text: "same time"))
        #expect(WorkUnitRow.comparison(.measured(200), previous: .measured(74)) == Shown(text: "2 m 6 s slower"))
    }

    @Test func onlyAnEarlierRunOfTheSameCommandInTheSameWorktreeIsCompared() throws {
        // Other flags, or another worktree: not the same unit.
        let flags = WorkUnitRow.rows([unit("a", start: -500, seconds: 40), unit("b", start: -100, seconds: 48, args: ["swift", "build", "-c", "release"])])
        #expect(try #require(flags.first).comparison == nil)
        let elsewhere = WorkUnitRow.rows([unit("a", start: -500, seconds: 40, worktree: "/Users/dev/shop"), unit("b", start: -100, seconds: 48)])
        #expect(try #require(elsewhere.first).comparison == nil)
        // A run that had not ended when this one started is not "before" it.
        let overlapping = WorkUnitRow.rows([unit("a", start: -500, seconds: 450), unit("b", start: -100, seconds: 48)])
        #expect(overlapping.first { $0.id == "b" }?.comparison == nil)
        // The nearest earlier run counts, not the first one.
        let three = WorkUnitRow.rows([unit("a", start: -900, seconds: 90), unit("b", start: -500, seconds: 60), unit("c", start: -100, seconds: 50)])
        #expect(try #require(three.first).comparison == Shown(text: "10 s faster"))
    }

    @Test func anUnobservedExitIsNeitherSuccessNorFailure() throws {
        var gone = unit("a", start: -100, seconds: 30)
        gone.exitStatus = nil
        let row = try #require(WorkUnitRow.rows([gone]).first)
        #expect(row.outcome == .unknown && row.outcomeText == "—" && row.outcomeHelp == "The exit status was not observed")
        #expect(WorkUnitRow.outcome(unit("b", start: -100, seconds: 30, status: 137)) == .failed(status: 137))
    }

    @Test func aDurationThatIsNotMeasuredIsMarkedOrLeftOut() throws {
        // An end only noticed in a sweep is an estimate, and so is a comparison made with it.
        var swept = unit("b", start: -100, seconds: 48)
        swept.endExact = false
        let row = try #require(WorkUnitRow.rows([unit("a", start: -500, seconds: 40), swept]).first)
        #expect(row.duration == Shown(text: "48 s", state: .estimated))
        #expect(row.comparison == Shown(text: "8 s slower", state: .estimated))
        // Still running: no duration, and no row in the finished list.
        var running = unit("c", start: -20, seconds: 5)
        running.endedAt = nil
        #expect(WorkUnitRow.seconds(running) == .unavailable("Still running"))
        #expect(WorkUnitRow.rows([running]).isEmpty)
        // An end before the start is no duration, and nothing is compared with it.
        #expect(WorkUnitRow.seconds(unit("d", start: -20, seconds: -5)) == .unavailable("Its end was recorded before its start"))
        #expect(WorkUnitRow.comparison(.measured(10), previous: .unavailable("Its end was recorded before its start")) == nil)
        #expect(WorkUnitRow.comparison(.unavailable("Still running"), previous: .measured(10)) == nil)
    }

    @Test func aSpanKeepsItsSecondsUnderAnHour() {
        #expect(WorkUnitRow.span(0) == "0 s" && WorkUnitRow.span(59.4) == "59 s" && WorkUnitRow.span(59.6) == "1 m 0 s")
        #expect(WorkUnitRow.span(74) == "1 m 14 s" && WorkUnitRow.span(3_599) == "59 m 59 s")
        #expect(WorkUnitRow.span(3_600) == "1 h 0 m" && WorkUnitRow.span(8_040) == "2 h 14 m")
        #expect(WorkUnitRow.span(-1) == "—" && WorkUnitRow.span(.nan) == "—" && WorkUnitRow.span(.infinity) == "—")
    }

    @Test func aUnitNamedTwiceHasOneRowAndTheSearchKeepsTheComparison() throws {
        let finished = DeveloperPreviewData.finished
        #expect(WorkUnitRow.rows(finished + finished).map(\.id) == ["u4", "u3", "u2", "u1"])
        #expect(WorkUnitRow.rows(finished, query: "npm").map(\.id) == ["u2"])
        // The search leaves rows out of the list, not out of the history a row is compared with.
        let builds = WorkUnitRow.rows(finished, query: " Swift Build ")
        #expect(builds.map(\.id) == ["u4", "u1"])
        #expect(try #require(builds.first).comparison == Shown(text: "16 s faster"))
        #expect(WorkUnitRow.rows(finished, query: "shop-wt").map(\.id) == ["u4", "u3", "u1"])
    }

    @Test func theViewModelListsWhatItHoldsUnderTheSearch() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        #expect(vm.workUnitRows.isEmpty)
        vm.receive(DeveloperPreviewData.update)
        #expect(vm.workUnitRows.map(\.id) == ["u4", "u3", "u2", "u1"])
        vm.query = "test"
        #expect(vm.workUnitRows.map(\.id) == ["u3"])
        // The panel's row limit for builds and tests: five by default, the rest behind "N more".
        vm.query = ""
        var settings = DeveloperSettings()
        settings.setRowLimit(.workUnits, 3)
        vm.settings = settings
        let limited = DeveloperRows.limited(vm.workUnitRows, to: vm.settings.rowLimit(.workUnits))
        #expect(limited.shown.map(\.id) == ["u4", "u3", "u2"] && limited.more == 1)
    }
}
