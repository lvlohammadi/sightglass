import Foundation
import SightglassDeveloper
import SightglassEngine
import Testing
@testable import SightglassUI

/// An agent's state in words with the time in it, the attention mark and the panel's finding.
@MainActor @Suite struct AgentStateTests {
    private let now = DeveloperPreviewData.now

    /// A session whose state began `since` seconds ago by the tool's own record; nil is a state inferred from CPU.
    private func agent(_ id: String = "x", waiting: Bool = true, since: TimeInterval? = nil) -> AgentSession {
        DeveloperPreviewData.agent(id, tool: "Codex", worktree: "/Users/dev/shop", waiting: waiting, cpu: 0.01, memory: 1 << 20, since: since)
    }

    @Test func theToolsOwnRecordGivesTheTimeInTheState() throws {
        let waiting = try #require(DeveloperRows.agentState(agent(since: 720), now: now, waitingAfter: 600))
        #expect(waiting.text == "waiting 12 m" && waiting.waiting && waiting.needsAttention)
        #expect(waiting.time == AgentStateTime(seconds: 720, exact: true))
        #expect(waiting.help == "Waiting for you (inferred from the session and its CPU)\nWaiting longer than the 10 m set in Settings › Developer")
        // Exactly the threshold is not yet longer than it.
        #expect(DeveloperRows.agentState(agent(since: 600), now: now, waitingAfter: 600)?.needsAttention == false)
        // Working is never marked, however long.
        let working = try #require(DeveloperRows.agentState(agent(waiting: false, since: 7_500), now: now, waitingAfter: 600))
        #expect(working.text == "working 2 h" && !working.waiting && !working.needsAttention)
        #expect(working.help == "Working (inferred from the session and its CPU)")
        // A record dated after the snapshot is no negative time.
        #expect(DeveloperRows.agentState(agent(since: -30), now: now, waitingAfter: 600)?.text == "waiting 0 s")
    }

    @Test func anUnknownStateClaimsNeitherWord() {
        var unknown = agent(since: 720)
        unknown.activity = .unavailable("Needs two samples to see whether it is busy")
        #expect(DeveloperRows.agentState(unknown, now: now, waitingAfter: 600) == nil)
        #expect(AgentStateClock().time(of: unknown, now: now) == nil)
    }

    @Test func aStateInferredFromCPUIsTimedFromWhenItWasFirstSeen() throws {
        var clock = AgentStateClock()
        let session = agent()
        // Never recorded: the state is known, the time in it is not.
        #expect(clock.time(of: session, now: now) == nil)
        #expect(DeveloperRows.agentState(session, clock: clock, now: now, waitingAfter: 600)?.text == "waiting")
        // Already waiting at first sight: the time is a minimum, and says nothing under a minute.
        clock.record([session], at: now)
        #expect(clock.time(of: session, now: now) == AgentStateTime(seconds: 0, exact: false))
        for step in 1...45 { clock.record([session], at: now.addingTimeInterval(Double(step) * 2)) }
        let later = now.addingTimeInterval(90)
        #expect(clock.time(of: session, now: later) == AgentStateTime(seconds: 90, exact: false))
        #expect(DeveloperRows.stateText(waiting: true, time: AgentStateTime(seconds: 59, exact: false)) == "waiting")
        let state = try #require(DeveloperRows.agentState(session, clock: clock, now: later, waitingAfter: 60))
        #expect(state.text == "waiting ≥ 1 m" && state.needsAttention)
        #expect(state.help.contains("the time is a minimum"))
        // A change that was seen starts an exact time.
        var working = session
        working.activity = .estimated(.working)
        clock.record([working], at: later.addingTimeInterval(2))
        clock.record([working], at: later.addingTimeInterval(32))
        #expect(clock.time(of: working, now: later.addingTimeInterval(32)) == AgentStateTime(seconds: 30, exact: true))
        #expect(DeveloperRows.stateText(waiting: false, time: clock.time(of: working, now: later.addingTimeInterval(32))) == "working 30 s")
        // The state the clock holds is not the session's any more: no time is claimed for it.
        #expect(clock.time(of: session, now: later.addingTimeInterval(32)) == nil)
    }

    @Test func aBreakInTheWatchStartsTheTimeAgain() {
        var clock = AgentStateClock()
        var working = agent(waiting: false)
        clock.record([working], at: now)
        working.activity = .estimated(.waiting)
        clock.record([working], at: now.addingTimeInterval(2))
        #expect(clock.time(of: working, now: now.addingTimeInterval(2)) == AgentStateTime(seconds: 0, exact: true))
        // The view was closed for ten minutes: what happened in between was not seen.
        let reopened = now.addingTimeInterval(602)
        clock.record([working], at: reopened)
        #expect(clock.time(of: working, now: reopened) == AgentStateTime(seconds: 0, exact: false))
        // A session that is gone is forgotten.
        clock.record([], at: reopened.addingTimeInterval(2))
        #expect(clock.entries.isEmpty)
    }

    @Test func aSessionThatBeginsWhileWatchedIsTimedExactly() {
        var clock = AgentStateClock()
        clock.record([], at: now)
        var fresh = agent("new")
        fresh.startedAt = now.addingTimeInterval(1)
        clock.record([fresh], at: now.addingTimeInterval(2))
        #expect(clock.time(of: fresh, now: now.addingTimeInterval(4)) == AgentStateTime(seconds: 2, exact: true))
        // One that was running before the watch began is a minimum.
        var old = agent("old")
        old.startedAt = now.addingTimeInterval(-3_600)
        clock.record([fresh, old], at: now.addingTimeInterval(4))
        #expect(clock.time(of: old, now: now.addingTimeInterval(4)) == AgentStateTime(seconds: 0, exact: false))
    }

    @Test func theFindingNamesHowManyHaveWaitedAndHowLong() {
        func state(_ seconds: TimeInterval, exact: Bool = true, late: Bool = true) -> DeveloperRows.AgentState {
            DeveloperRows.AgentState(text: "", help: "", waiting: true, time: AgentStateTime(seconds: seconds, exact: exact), needsAttention: late)
        }
        #expect(DeveloperRows.waitingFinding([]) == nil)
        #expect(DeveloperRows.waitingFinding([state(120, late: false)]) == nil)
        #expect(DeveloperRows.waitingFinding([state(720)]) == "1 agent has been waiting 12 m")
        #expect(DeveloperRows.waitingFinding([state(900, exact: false)]) == "1 agent has been waiting at least 15 m")
        #expect(DeveloperRows.waitingFinding([state(720), state(1_860), state(60, late: false)]) == "2 agents have been waiting, the longest 31 m")
        #expect(DeveloperRows.waitingFinding([state(720), state(7_300, exact: false)]) == "2 agents have been waiting, the longest at least 2 h")
    }

    @Test func rowsCarryTheStateAndTheFindingFollowsTheThresholdFromSettings() throws {
        // The preview's Claude Code session has worked for 4 m; its Codex session has waited 12 m.
        let rows = DeveloperRows(update: DeveloperPreviewData.update, query: "")
        #expect(rows.agents.map(\.state?.text) == ["working 4 m", "waiting 12 m"])
        #expect(rows.agents.map(\.state?.needsAttention) == [false, true])
        #expect(rows.agentFinding == "1 agent has been waiting 12 m")
        // The finding is about the Mac, not about what the search shows.
        let searched = DeveloperRows(update: DeveloperPreviewData.update, query: "claude")
        #expect(searched.agents.map(\.tool) == ["Claude Code"] && searched.agentFinding == "1 agent has been waiting 12 m")
        // A longer threshold in Settings › Developer: nothing needs attention.
        var settings = DeveloperSettings()
        settings.agentWaitingMinutes = 15
        let patient = DeveloperRows(update: DeveloperPreviewData.update, query: "", settings: settings)
        #expect(patient.agentFinding == nil && patient.agents.allSatisfy { $0.state?.needsAttention == false })
        // The area's cards say the same.
        let area = DeveloperAreaRows(update: DeveloperPreviewData.update, finished: [], query: "")
        #expect(area.agentStates["b"]?.text == "waiting 12 m" && area.agentStates["b"]?.needsAttention == true)
        #expect(area.agentStates["a"]?.text == "working 4 m")
    }

    @Test func theViewModelTimesInferredStatesFromTheSnapshotsItReceives() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        var update = DeveloperPreviewData.update
        update.snapshot.agents = [agent("c")]
        vm.receive(update)
        #expect(vm.rows.agents.first?.state?.text == "waiting" && vm.rows.agentFinding == nil)
        // Read every two seconds for eleven minutes, the session waiting all the while.
        for step in 1...330 {
            update.snapshot.takenAt = now.addingTimeInterval(Double(step) * 2)
            vm.receive(update)
        }
        #expect(vm.rows.agents.first?.state?.text == "waiting ≥ 11 m")
        #expect(vm.rows.agentFinding == "1 agent has been waiting at least 11 m")
        #expect(vm.finishedUnits.count == 4)
    }
}
