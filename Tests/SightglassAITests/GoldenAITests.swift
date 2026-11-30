import Foundation
import SightglassEngine
import Testing
@testable import SightglassAI

/// `sightglass ai` text, word for word, from fixed records, in UTC. After an intended change:
/// `SIGHTGLASS_WRITE_GOLDEN=1 swift test --filter GoldenAITests`, then read the diff.
@Suite struct GoldenAITests {
    static let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Golden")
    let now = utc("2026-11-29T12:00:00Z")
    let zone = TimeZone(identifier: "UTC")!

    func check(_ name: String, _ output: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let url = Self.golden.appendingPathComponent(name)
        if ProcessInfo.processInfo.environment["SIGHTGLASS_WRITE_GOLDEN"] == "1" { try output.write(to: url, atomically: true, encoding: .utf8) }
        let expected = try String(contentsOf: url, encoding: .utf8)
        #expect(output == expected, "\(name) differs from its golden file", sourceLocation: sourceLocation)
    }

    func tools() -> [ToolUsage] {
        let written = now.addingTimeInterval(-120)
        let fiveHour = LimitWindow(id: "five-hour", label: "5-hour", lengthSeconds: 18000,
                                   used: .judge(.measured(0.42), asOf: written, now: now, maxAge: 900),
                                   resetsAt: now.addingTimeInterval(5400), countdownSeconds: .measured(5400))
        let weekly = LimitWindow(id: "weekly", label: "Weekly", lengthSeconds: 604_800,
                                 used: .judge(.measured(0.18), asOf: written, now: now, maxAge: 900),
                                 resetsAt: now.addingTimeInterval(3 * 86_400), countdownSeconds: .measured(3 * 86_400))
        var claude = ToolUsage.notInstalled(.claudeCode, looked: [], at: now)
        claude.installed = true; claude.source = .localLimitFile; claude.limits = [fiveHour, weekly]; claude.limitsUnavailableReason = nil
        claude.estimates = [UsageEstimate(window: .today, start: now.addingTimeInterval(-43_200), end: now,
                                          totals: .estimated(TokenTotals(messages: 120, inputTokens: 18_000, outputTokens: 240_000,
                                                                         cacheReadTokens: 9_500_000, cacheWriteTokens: 610_000)),
                                          byModel: [:], newestEntry: nil)]
        let stale = LimitWindow(id: "five-hour", label: "5-hour", lengthSeconds: 18000,
                                used: .judge(.measured(0.25), asOf: now.addingTimeInterval(-7200), now: now, maxAge: 900),
                                resetsAt: now.addingTimeInterval(600), countdownSeconds: .measured(600))
        var codex = ToolUsage.notInstalled(.codex, looked: [], at: now)
        codex.installed = true; codex.source = .localLimitFile; codex.limits = [stale]; codex.limitsUnavailableReason = nil
        codex.estimatesUnavailableReason = "No session logs in the last 7 days"
        let cursor = ToolUsage.notInstalled(.cursor, looked: ["/Applications/Cursor.app"], at: now)
        let openCode = ToolUsage.notInstalled(.openCode, looked: ["opencode on PATH", "~/.opencode/bin"], at: now)
        return [claude, codex, cursor, openCode]
    }

    @Test func usage() throws { try check("ai-usage.txt", AICLI.renderUsage(tools(), now: now, timeZone: zone)) }

    @Test func modelsNoneFound() throws {
        let report = ModelServersReport(servers: [], systemGPU: .unavailable("Not measured"), systemGPUNote: "",
                                        noneFoundReason: "No model server is running (looked at ports 11434, 1234, 8080)", takenAt: now)
        try check("ai-models.txt", AICLI.renderModels(report))
    }

    @Test func status() throws {
        let known = StatusProvider.known
        let ok = ProviderStatus(provider: known[0], indicator: .judge(.measured(StatusIndicator.none), asOf: now, now: now, maxAge: 900),
                                description: "All Systems Operational", incidents: [], degradedComponents: [:], checkedAt: now)
        let minor = ProviderStatus(provider: known[1], indicator: .judge(.measured(StatusIndicator.minor), asOf: now, now: now, maxAge: 900),
                                   description: "Partially Degraded Service",
                                   incidents: [StatusIncident(id: "i1", name: "Elevated error rates", status: "investigating", impact: "minor",
                                                              url: nil, updatedAt: now)],
                                   degradedComponents: [:], checkedAt: now)
        try check("ai-status.txt", AICLI.renderStatus([ok, minor]))
    }
}
