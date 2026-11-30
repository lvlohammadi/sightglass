import Foundation
@testable import SightglassAI
import SightglassEngine
@testable import SightglassUI
import Testing

private func scratchDefaults() throws -> UserDefaults {
    let name = "sightglass.test.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor @Suite struct SharedSwitchTests {
    @Test func providerStatusIsOneValueInSettingsAndOnThePanel() throws {
        let defaults = try scratchDefaults()
        let connections = OutboundConnections(defaults: defaults)
        let model = AIPanelModel(source: FakeAISource(), defaults: defaults, connections: connections)
        #expect(!model.providerStatusOn && !connections.isOn(.providerStatus))
        connections.set(.providerStatus, true)                 // Settings › Privacy
        #expect(model.providerStatusOn)
        model.providerStatusOn = false                         // the panel
        #expect(!connections.isOn(.providerStatus))
        #expect(defaults.object(forKey: AIPanelModel.providerStatusKey) as? Bool == false)
    }

    @Test func codexLiveLimitsIsTheKeyTheModuleReads() throws {
        let defaults = try scratchDefaults()
        let connections = OutboundConnections(defaults: defaults)
        let model = AIPanelModel(source: FakeAISource(), defaults: defaults, connections: connections)
        connections.set(.codexLimits, true)
        #expect(model.codexCLIOn)
        #expect(defaults.bool(forKey: AIUsageSettings.codexCLIKey))
        model.codexCLIOn = false
        #expect(!connections.isOn(.codexLimits))
        #expect(!defaults.bool(forKey: AIUsageSettings.codexCLIKey))
    }

    @Test func aChoiceMadeInOnePlaceIsReadByANewModel() throws {
        let defaults = try scratchDefaults()
        OutboundConnections(defaults: defaults).set(.codexLimits, true)
        #expect(AIPanelModel(source: FakeAISource(), defaults: defaults).codexCLIOn)
    }
}

@MainActor @Suite struct LocalFileConsentTests {
    @Test func notAskedUntilAnsweredThenKept() throws {
        let defaults = try scratchDefaults()
        let consent = LocalFileConsent(defaults: defaults)
        #expect(CodingTool.allCases.allSatisfy { consent.answer($0) == .notAsked && !consent.isAllowed($0) })
        consent.set(.codex, allowed: true)
        consent.set(.cursor, allowed: false)
        let again = LocalFileConsent(defaults: defaults)
        #expect(again.answer(.codex) == .allowed)
        #expect(again.answer(.cursor) == .declined)
        #expect(again.answer(.claudeCode) == .notAsked)
        #expect(AIUsageSettings.localFilesAllowed(.codex, defaults: defaults))   // the module reads the same value
        #expect(!AIUsageSettings.localFilesAllowed(.cursor, defaults: defaults))
    }
}

@MainActor @Suite(.serialized) struct AIFigureTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func window(_ used: Double, readAgo: TimeInterval, resetsIn: TimeInterval) -> LimitWindow {
        let aged = Aged.judge(Reading<Double>.measured(used), asOf: now.addingTimeInterval(-readAgo), now: now, maxAge: 900)
        return LimitWindow(id: "w\(used)", label: "5-hour", lengthSeconds: 18_000, used: aged, resetsAt: now.addingTimeInterval(resetsIn),
                           countdownSeconds: .measured(resetsIn))
    }

    func snapshot(_ windows: [LimitWindow]) -> AISnapshot {
        let tool = ToolUsage(tool: .codex, installed: true, source: .toolCLI, limits: windows, limitsUnavailableReason: nil, estimates: [],
                             estimatesUnavailableReason: nil, plan: nil, agentSessionIDs: [], readAt: now, files: [], notes: [])
        return AISnapshot(takenAt: now, models: nil, usage: [tool], providers: [], agents: [])
    }

    @Test func theLimitNearestToRunningOutWins() {
        let s = snapshot([window(0.2, readAgo: 60, resetsIn: 3_600), window(0.81, readAgo: 60, resetsIn: 86_400)])
        let figure = AIFigure(ai: s, agents: AgentFigure(running: 2, waiting: 0), now: now)
        #expect(figure == .limit(0.81))
        #expect(StatusContentBuilder.aiUsage(figure).value == "81%")
        #expect(StatusContentBuilder.aiUsage(figure).tone == .warn)
        #expect(StatusContentBuilder.aiUsagePhrase(figure) == "coding-tool limit 81 percent used")
    }

    @Test func oldOrEndedLimitsFallBackToRunningAgentsThenTheGlyph() {
        let old = snapshot([window(0.5, readAgo: 3_600, resetsIn: 3_600), window(0.6, readAgo: 60, resetsIn: -10)])
        #expect(AIFigure(ai: old, agents: AgentFigure(running: 2, waiting: 1), now: now) == .agents(2))
        #expect(AIFigure(ai: old, agents: AgentFigure(running: 0, waiting: 0), now: now) == .none)
        #expect(StatusContentBuilder.aiUsage(AIFigure.none).value == "")         // the glyph alone
        #expect(StatusContentBuilder.aiUsage(nil).value == "—")                  // stores not read yet
    }

    @Test func theAIItemReadsTheFeedLikeTheDeveloperItem() {
        #expect(Module.ai.itemMetrics == [.aiUsage])
        #expect(ScreenDemand.feeds(for: .aiUsage).isEmpty)
        let previous = AIFigureFeed.current
        defer { AIFigureFeed.current = previous }
        AIFigureFeed.current = .limit(0.4)
        let content = StatusContentBuilder.item(.ai, Fixtures.typical(), cells: [Module.ai.defaultItem], health: .calm, isOpen: false)
        #expect(content.cells[0].value == "40%")
        #expect(content.cells[0].label == Module.ai.menuLabel)
    }
}

@MainActor @Suite(.serialized) struct AIIncidentBadgeTests {
    @Test func anIncidentMarksTheAICellWithoutHidingItsFigure() {
        let calm = StatusContentBuilder.aiUsage(.limit(0.4), incident: false)
        #expect(calm.value == "40%" && calm.tone == .normal)
        let marked = StatusContentBuilder.aiUsage(.limit(0.4), incident: true)
        #expect(marked.value == "40%!" && marked.tone == .warn)
        #expect(StatusContentBuilder.aiUsage(.limit(0.95), incident: true).tone == .crit)   // red stays red
        #expect(StatusContentBuilder.aiUsage(AIFigure.none, incident: true).value == "!")   // glyph plus the mark
        #expect(StatusContentBuilder.aiUsage(nil, incident: true).value == "!")
    }

    @Test func theCellReadsTheFeed() {
        let (figure, incident) = (AIFigureFeed.current, AIFigureFeed.incident)
        defer { AIFigureFeed.current = figure; AIFigureFeed.incident = incident }
        AIFigureFeed.current = .agents(2)
        AIFigureFeed.incident = true
        let content = StatusContentBuilder.item(.ai, Fixtures.typical(), cells: [Module.ai.defaultItem], health: .calm, isOpen: false)
        #expect(content.cells[0].value == "2!")
        #expect(StatusContentBuilder.phrase(.aiUsage, Fixtures.typical()) == "2 coding agents running, AI provider incident")
    }
}
