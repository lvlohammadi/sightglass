import SightglassAI
import SightglassEngine
import SwiftUI

/// AI area (DESIGN.md 8.2): the panel's sections at window width, plus each tool's local estimates.
struct AIArea: View {
    var model: AppModel
    var feed: AIPanelModel = .shared

    var body: some View {
        let snapshot = model.ai.value ?? feed.snapshot
        let now = snapshot?.takenAt ?? Date()
        let tools = (snapshot?.usage ?? []).filter(\.installed)
        VStack(alignment: .leading, spacing: 16) {
            AIHeader(state: model.ai.state, takenAt: snapshot?.takenAt)
            HStack(alignment: .top, spacing: 12) {
                AIToolsSection(tools: tools, now: now, loading: snapshot == nil).frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 16) {
                    AIModelsSection(report: snapshot?.models, feed: feed)
                    AIAgentsSection(agents: (model.snapshot?.attribution?.owners ?? []).filter { $0.owner.id.kind == .agentSession })
                    AIProvidersSection(feed: feed)
                }
                .frame(maxWidth: .infinity)
            }
            AIEstimatesSection(tools: tools, now: now)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear { model.ai.activate() }
        .onDisappear { model.ai.deactivate() }
    }
}

/// Usage counted from local logs: estimates, this Mac only, no limit and no countdown.
struct AIEstimatesSection: View {
    var tools: [ToolUsage]
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("≈ Counted from local logs")
            ForEach(tools) { tool in
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.tool.displayName).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1)
                    if tool.estimates.isEmpty {
                        QuietNote(text: tool.estimatesUnavailableReason ?? "None")
                    }
                    ForEach(tool.estimates, id: \.window) { e in
                        HStack {
                            Text(Self.label(e)).foregroundStyle(Tokens.Palette.text2).frame(width: 120, alignment: .leading)
                            if let totals = e.totals.value {
                                Text("≈ \(Format.grouped(totals.messages)) msgs").monospacedDigit()
                                Text("\(Format.grouped(totals.totalTokens)) tokens").monospacedDigit().foregroundStyle(Tokens.Palette.text2)
                            } else if let requests = e.codeRequests?.value {
                                Text("≈ \(Format.grouped(requests)) requests that wrote code").monospacedDigit()
                            } else {
                                Text("— \(e.totals.reason ?? "")").foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                            }
                            Spacer()
                        }
                        .font(.system(size: 12))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(radius: 12)
            }
        }
    }

    static func label(_ e: UsageEstimate) -> String {
        switch e.window {
        case .currentBlock: "5-hour block"
        case .today: "Today"
        default: "Last 7 days"
        }
    }
}
