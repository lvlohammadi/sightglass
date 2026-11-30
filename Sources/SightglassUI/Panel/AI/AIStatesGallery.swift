import Foundation
import SightglassAI
import SightglassEngine
import SwiftUI

/// Every state of the AI view's coding-tool part, from fixture data, in the panel and at window
/// width: not yet allowed, allowed with limits known and unknown (Cursor not installed), and
/// Live limits on. Nothing here reads this Mac.
final class AIStatesGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        AIGalleryState.allCases.flatMap { state in
            [GalleryEntry("ai-tools-\(state.rawValue)") { _ in
                let demo = state.demo()
                AIToolsSection(tools: demo.tools, now: AIGalleryState.now, loading: false, feed: demo.feed)
                    .padding(16).frame(width: 380)
            },
             GalleryEntry("ai-area-tools-\(state.rawValue)") { _ in
                let demo = state.demo()
                let allowed = demo.tools.filter { demo.feed.consent.isAllowed($0.tool) }
                VStack(alignment: .leading, spacing: 16) {
                    AIToolsSection(tools: demo.tools, now: AIGalleryState.now, loading: false, feed: demo.feed)
                    if !allowed.isEmpty { AIEstimatesSection(tools: allowed, now: AIGalleryState.now) }
                }
                .padding(22).frame(width: 920)
            }]
        }
    }
}

/// The fixture states.
enum AIGalleryState: String, CaseIterable {
    case notAllowed = "not-allowed"
    case allowed
    case liveOn = "live-on"

    static let now = Date(timeIntervalSince1970: 1_796_000_000)

    @MainActor
    func demo() -> (tools: [ToolUsage], feed: AIPanelModel) {
        let suite = "sightglass.gallery.ai.\(rawValue)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let feed = AIPanelModel(source: GalleryAISource(), defaults: defaults)
        let now = Self.now
        switch self {
        case .notAllowed:
            return ([.notAllowed(.claudeCode, installed: true, at: now), .notAllowed(.codex, installed: true, at: now),
                     .notAllowed(.cursor, installed: true, at: now)], feed)
        case .allowed:
            for tool in [CodingTool.claudeCode, .codex] { feed.consent.set(tool, allowed: true) }
            return ([Self.claudeUnknown(), Self.codex(), .notInstalled(.cursor, looked: ["/Applications/Cursor.app"], at: now)]
                        .filter(\.installed), feed)
        case .liveOn:
            for tool in [CodingTool.claudeCode, .codex] { feed.consent.set(tool, allowed: true) }
            feed.codexCLIOn = true
            feed.claudeLiveState = .on
            return ([Self.claudeLive(), Self.codex()], feed)
        }
    }

    static func window(_ id: String, _ label: String, used: Double, resetsIn: TimeInterval, length: Double) -> LimitWindow {
        LimitWindow(id: id, label: label, lengthSeconds: length,
                    used: Aged.judge(.measured(used), asOf: now.addingTimeInterval(-90), now: now, maxAge: 900),
                    resetsAt: now.addingTimeInterval(resetsIn), countdownSeconds: .measured(resetsIn))
    }

    /// Each tool's own day: Codex never repeats Claude Code's figures.
    static func estimates(_ tool: CodingTool) -> [UsageEstimate] {
        let totals = tool == .codex
            ? TokenTotals(messages: 74, inputTokens: 1_820_000, outputTokens: 96_000, cacheReadTokens: 1_310_000, cacheWriteTokens: 0)
            : TokenTotals(messages: 214, inputTokens: 38_410, outputTokens: 92_870, cacheReadTokens: 4_812_300, cacheWriteTokens: 311_400)
        return [UsageEstimate(window: .today, start: now.addingTimeInterval(-8 * 3600), end: now, totals: .estimated(totals))]
    }

    static func usage(_ tool: CodingTool, source: UsageSource, limits: [LimitWindow], reason: String?, plan: String?) -> ToolUsage {
        ToolUsage(tool: tool, installed: true, source: source, limits: limits, limitsUnavailableReason: reason, estimates: estimates(tool),
                  estimatesUnavailableReason: nil, plan: plan, agentSessionIDs: [], readAt: now, files: [], notes: [])
    }

    static func codex() -> ToolUsage {
        var u = usage(.codex, source: .toolCLI, limits: [window("five-hour", "5-hour", used: 0.37, resetsIn: 7_800, length: 18_000),
                                                       window("weekly", "Weekly", used: 0.12, resetsIn: 4 * 86_400, length: 604_800)],
                      reason: nil, plan: "plus")
        u.vendorDailyTokens = [.init(date: "2026-11-30", tokens: 3_590_879)]
        u.vendorDailyTokensReadAt = now
        return u
    }

    static func claudeUnknown() -> ToolUsage {
        usage(.claudeCode, source: .usageLogs, limits: [],
              reason: "Claude Code reports its limits only to a status line; turn on Live limits", plan: "max")
    }

    static func claudeLive() -> ToolUsage {
        usage(.claudeCode, source: .statusLine, limits: [window("session", "5-hour", used: 0.24, resetsIn: 3_000, length: 18_000),
                                                        window("weekly_all", "Weekly", used: 0.41, resetsIn: 3 * 86_400, length: 604_800)],
              reason: nil, plan: "max")
    }
}

/// Fixed answers in place of the AI module, for the gallery.
final class GalleryAISource: AIFeedSource {
    func poll() async -> AISnapshot { AISnapshot(takenAt: AIGalleryState.now, models: nil, usage: [], providers: [], agents: []) }
    func setProviders(_ providers: [StatusProvider]) async {}
    func providerStatuses() async -> [ProviderStatus] { [] }
    func speedTest(_ endpoint: ModelServerEndpoint, model: String) async -> Result<SightglassAI.SpeedTestResult, SourceError> {
        .failure(SourceError("gallery"))
    }
    func unload(_ endpoint: ModelServerEndpoint, model: String) async -> String? { nil }
    func models(_ endpoints: [ModelServerEndpoint]) async -> ModelServersReport {
        ModelServersReport(servers: [], systemGPU: .unavailable("gallery"), systemGPUNote: "", noneFoundReason: nil, takenAt: AIGalleryState.now)
    }
}
