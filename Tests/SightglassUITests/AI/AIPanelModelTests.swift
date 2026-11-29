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
        #expect(AIRows.mainFigure(tool([w]), now: now) == "stale")
        // The same text the CLI prints for that window.
        let cli = AICLI.renderUsage([tool([w])], now: now)
        #expect(cli.contains(line.usedText))
        #expect(cli.contains(line.resetText))
    }

    @Test func estimatesOnlyHaveNoCountdown() {
        let t = tool([], source: .usageLogs)
        #expect(AIRows.mainFigure(t, now: now) == "no limit")
        #expect(AIRows.sourceChip(.usageLogs) == "estimate")
        #expect(AIRows.sourceChip(.localLimitFile) == "local files")
    }

    @Test func providerStatusIsOffByDefault() {
        let model = AIPanelModel(source: LiveAISource())
        #expect(model.providerStatusOn == false)
        #expect(model.providers.isEmpty)
        #expect(model.modelsState == "Open to look")
    }
}
