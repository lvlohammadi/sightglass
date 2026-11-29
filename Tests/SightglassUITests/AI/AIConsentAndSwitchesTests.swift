import Foundation
@testable import SightglassAI
import SightglassDeveloper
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

@MainActor @Suite struct AIMenuFigureTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func window(_ used: Double, readAgo: TimeInterval, resetsIn: TimeInterval) -> LimitWindow {
        let aged = Aged.judge(Reading<Double>.measured(used), asOf: now.addingTimeInterval(-readAgo), now: now, maxAge: 900)
        return LimitWindow(id: "w\(used)", label: "5-hour", lengthSeconds: 18_000, used: aged, resetsAt: now.addingTimeInterval(resetsIn),
                           countdownSeconds: .measured(resetsIn))
    }

    func snapshot(_ windows: [LimitWindow], agents: Int = 0, takenAgo: TimeInterval = 0) -> AISnapshot {
        let tool = ToolUsage(tool: .codex, installed: true, source: .toolCLI, limits: windows, limitsUnavailableReason: nil, estimates: [],
                             estimatesUnavailableReason: nil, plan: nil, agentSessionIDs: [], readAt: now, files: [], notes: [])
        let links = (0..<agents).map { i in
            AgentLink(AgentSession(id: "a\(i)", tool: "Codex", toolKey: "codex", pid: Int32(100 + i), startedAt: now, elapsedSeconds: 1,
                                   pids: [], cpu: .measured(0), memoryBytes: 0, energyWatts: .measured(0), cpuTimeSeconds: 0,
                                   activity: .unavailable("test"), activityBasis: ""))
        }
        return AISnapshot(takenAt: now.addingTimeInterval(-takenAgo), models: nil, usage: [tool], providers: [], agents: links)
    }

    @Test func theLimitNearestToRunningOutWins() {
        let s = snapshot([window(0.2, readAgo: 60, resetsIn: 3_600), window(0.81, readAgo: 60, resetsIn: 86_400)])
        let figure = AIMenuFigure.make(ai: s, agents: nil, agentsReadAt: nil, now: now)
        #expect(figure == .limit(0.81))
        #expect(figure.cell(label: "AI").value == "81%")
        #expect(figure.cell(label: "AI").tone == .warn)
    }

    @Test func oldOrEndedLimitsFallBackToRunningAgentsThenTheGlyph() {
        let old = snapshot([window(0.5, readAgo: 3_600, resetsIn: 3_600), window(0.6, readAgo: 60, resetsIn: -10)], agents: 2)
        #expect(AIMenuFigure.make(ai: old, agents: nil, agentsReadAt: nil, now: now) == .agents(2))
        let quiet = snapshot([], agents: 0, takenAgo: 600)
        #expect(AIMenuFigure.make(ai: quiet, agents: 3, agentsReadAt: now.addingTimeInterval(-5), now: now) == .agents(3))
        #expect(AIMenuFigure.make(ai: quiet, agents: 3, agentsReadAt: now.addingTimeInterval(-600), now: now) == .none)
        #expect(AIMenuFigure.make(ai: nil, agents: nil, agentsReadAt: nil, now: now).cell(label: "AI").value == "")
    }

    @Test func theAIItemHasItsOwnMetric() {
        #expect(Module.ai.itemMetrics == [.aiUsage])
        #expect(Module.ai.defaultItem.metric == .aiUsage)
        #expect(ScreenDemand.feeds(for: .aiUsage).isEmpty)       // no engine feed is demanded for it
    }
}
