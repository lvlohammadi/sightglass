import Foundation
@testable import SightglassAI
import SightglassEngine
@testable import SightglassUI
import Testing

@MainActor @Suite struct AIPanelModelTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func tool(_ windows: [LimitWindow], source: UsageSource = .localLimitFile) -> ToolUsage {
        ToolUsage(tool: .claudeCode, installed: true, source: source, limits: windows, limitsUnavailableReason: nil, estimates: [],
                  estimatesUnavailableReason: nil, plan: nil, agentSessionIDs: [], readAt: now, files: [], notes: [])
    }

    @Test func currentLimitShowsCountdownAndAge() {
        let used = Aged.judge(Reading<Double>.measured(0.38), asOf: now.addingTimeInterval(-120), now: now, maxAge: 900)
        let w = LimitWindow(id: "5h", label: "5-hour", lengthSeconds: 18_000, used: used, resetsAt: now.addingTimeInterval(7_800),
                            countdownSeconds: .measured(7_800))
        let lines = AIRows.lines(tool([w]), now: now)
        #expect(lines[0].usedText == "38% used")
        #expect(lines[0].resetText == "resets in \(AITime.duration(7_800))")
        #expect(lines[0].ageText == "written \(AITime.duration(120)) ago")
        #expect(!lines[0].isStale)
        #expect(AIRows.mainFigure(tool([w]), now: now) == AITime.duration(7_800))
    }

    @Test func staleLimitReadsAsStaleLikeTheCommandLine() {
        let written = now.addingTimeInterval(-11 * 86_400)
        let used = Aged.judge(Reading<Double>.measured(0.64), asOf: written, now: now, maxAge: 900, validUntil: now.addingTimeInterval(-10 * 86_400))
        let ended = now.addingTimeInterval(-10 * 86_400)
        let w = LimitWindow(id: "5h", label: "5-hour", lengthSeconds: 18_000, used: used, resetsAt: ended,
                            countdownSeconds: LimitArithmetic.countdown(to: ended, now: now))
        let line = AIRows.lines(tool([w]), now: now)[0]
        #expect(line.isStale)
        #expect(line.used == nil)
        #expect(line.usedText == "stale since \(AIRows.stamp(written, now: now))")
        #expect(line.resetText == "window ended \(AIRows.stamp(ended, now: now))")
        #expect(AIRows.mainFigure(tool([w]), now: now) == "—")      // never "stale" as the card's figure
        // The same text the CLI prints for that window.
        let cli = AICLI.renderUsage([tool([w])], now: now)
        #expect(cli.contains(line.usedText))
        #expect(cli.contains(line.resetText))
    }

    @Test func unknownLimitIsADashNotNoLimit() {
        let t = tool([], source: .usageLogs)
        #expect(AIRows.mainFigure(t, now: now) == "—")
        #expect(AIRows.sourceChip(.usageLogs) == "Estimate")
        #expect(AIRows.sourceChip(.localLimitFile) == "Local files")
        #expect(AIRows.sourceChip(.toolCLI) == "CLI")
        #expect(AIRows.sourceChip(.statusLine) == "Live")
    }

    @Test func providerStatusIsOffByDefault() {
        let model = AIPanelModel(source: LiveAISource())
        #expect(model.providerStatusOn == false)
        #expect(model.providers.isEmpty)
        #expect(model.modelsState == "Open to look")
    }
}

/// Fixed answers in place of the AI module.
final class FakeAISource: AIFeedSource {
    func poll() async -> AISnapshot { AISnapshot(takenAt: Date(), models: nil, usage: [], providers: [], agents: []) }
    func setProviders(_ providers: [StatusProvider]) async {}
    func providerStatuses() async -> [ProviderStatus] { [] }
    func speedTest(_ endpoint: ModelServerEndpoint, model: String) async -> Result<SightglassAI.SpeedTestResult, SourceError> { .failure(SourceError("no")) }
    func unload(_ endpoint: ModelServerEndpoint, model: String) async -> String? { nil }
    func models(_ endpoints: [ModelServerEndpoint]) async -> ModelServersReport {
        ModelServersReport(servers: endpoints.map { ModelServer(endpoint: $0, name: $0.kind.displayName, version: nil, reachable: true,
                                                                 unreachableReason: nil, models: [], process: nil, checkedAt: Date()) },
                           systemGPU: .unavailable("test"), systemGPUNote: "", noneFoundReason: nil, takenAt: Date())
    }
}

@MainActor @Suite struct AIEndpointTests {
    @Test func addRemoveRefuseRememberAndMerge() async throws {
        // A fresh suite per run: removing a domain is asynchronous and can land after the first writes.
        let suite = "sightglass.test.endpoints.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = AIPanelModel(source: FakeAISource(), defaults: defaults)
        #expect(model.endpoints.isEmpty)
        #expect(model.addEndpoint(kind: .ollama, host: "127.0.0.1", port: "11500") == nil)
        #expect(model.addEndpoint(kind: .ollama, host: "127.0.0.1", port: "11500") == "Already added")
        #expect(model.addEndpoint(kind: .lmStudio, host: "example.com", port: "1234")?.contains("not localhost") == true)
        #expect(model.addEndpoint(kind: .lmStudio, host: "localhost", port: "0") == "Port must be 1 to 65535")
        #expect(model.endpoints.map(\.id) == ["ollama@127.0.0.1:11500"])

        await model.refresh()
        let merged = try #require(model.mergedModels(nil))
        #expect(merged.servers.map(\.id) == ["ollama@127.0.0.1:11500"])

        let restored = AIPanelModel(source: FakeAISource(), defaults: defaults)
        #expect(restored.endpoints.map(\.id) == ["ollama@127.0.0.1:11500"])
        restored.removeEndpoint("ollama@127.0.0.1:11500")
        #expect(AIPanelModel(source: FakeAISource(), defaults: defaults).endpoints.isEmpty)
        defaults.removePersistentDomain(forName: suite)
    }
}
