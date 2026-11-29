import Foundation
import SightglassDeveloper
import SightglassEngine
import Testing
@testable import SightglassUI

@MainActor
@Suite(.serialized) struct AgentFigureTests {
    private func session(_ id: String, _ activity: AgentActivity) -> AgentSession {
        AgentSession(id: id, tool: "Claude Code", toolKey: "claude-code", pid: 100, startedAt: Date(), elapsedSeconds: 60,
                     pids: [100], cpu: .measured(0), memoryBytes: 0, energyWatts: .measured(0), cpuTimeSeconds: 0,
                     activity: .estimated(activity), activityBasis: "test")
    }

    @Test func countsRunningAndWaitingSessions() {
        let figure = AgentFigure([session("a", .working), session("b", .waiting), session("c", .waiting)])
        #expect(figure == AgentFigure(running: 3, waiting: 2))
    }

    @Test func developerItemShowsAgentsNotCPU() {
        #expect(Module.developer.itemMetrics == [.agents])
        #expect(Module.developer.defaultItem.metric == .agents)
    }

    @Test func cellIsMarkedWhenOneWaits() {
        #expect(StatusContentBuilder.agents(nil).tone == .unavailable)
        #expect(StatusContentBuilder.agents(nil).value == "—")
        let calm = StatusContentBuilder.agents(AgentFigure(running: 2, waiting: 0))
        #expect(calm.value == "2" && calm.tone == .normal)
        let waiting = StatusContentBuilder.agents(AgentFigure(running: 2, waiting: 1))
        #expect(waiting.value == "2!" && waiting.tone == .warn)
        #expect(StatusContentBuilder.agentsPhrase(AgentFigure(running: 1, waiting: 0)) == "1 agent running")
        #expect(StatusContentBuilder.agentsPhrase(AgentFigure(running: 3, waiting: 1)) == "3 agents running, 1 waiting for you")
    }

    @Test func developerItemReadsTheFeed() {
        let previous = AgentFigureFeed.current
        defer { AgentFigureFeed.current = previous }
        AgentFigureFeed.current = AgentFigure(running: 4, waiting: 0)
        let content = StatusContentBuilder.item(.developer, Fixtures.typical(), cells: [Module.developer.defaultItem], health: .calm, isOpen: false)
        #expect(content.cells[0].value == "4")
        #expect(content.cells[0].label == Module.developer.menuLabel)
    }
}
