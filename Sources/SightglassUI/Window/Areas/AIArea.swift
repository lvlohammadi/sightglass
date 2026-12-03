import SightglassAI
import SightglassEngine
import SwiftUI

/// AI area (DESIGN.md 8.2): the panel's sections at window width, plus each tool's local estimates.
struct AIArea: View {
    var model: AppModel
    var feed: AIPanelModel = .shared

    var body: some View {
        let snapshot = feed.displayed(model.ai.value)
        let now = snapshot?.takenAt ?? Date()
        let tools = (snapshot?.usage ?? []).filter(\.installed)
        VStack(alignment: .leading, spacing: 16) {
            // The toolbar already says "AI"; only a stale or failed read gets a line here.
            PanelConditionLine(condition: model.ai.state.panelCondition) { Task { await model.ai.refresh() } }
            // Tokens only for tools whose files may be read; nothing is drawn for the others.
            let allowed = tools.filter { feed.consent.isAllowed($0.tool) }
            let agents = AIAgentsSection(agents: (model.snapshot?.attribution?.owners ?? []).filter { $0.owner.id.kind == .agentSession })
            // Two columns of about the same height whether or not usage files may be read: the
            // coding tools beside the local models and services. "Agents now" sits under the
            // tools while they are only switches, and moves right once their limit cards show.
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 16) {
                    AIToolsSection(tools: tools, now: now, loading: snapshot == nil, feed: feed)
                    if allowed.isEmpty { agents }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 16) {
                    AIModelsSection(report: feed.mergedModels(snapshot?.models), feed: feed)
                    AIEndpointsCard(feed: feed)
                    if !allowed.isEmpty { agents }
                    AIProvidersSection(feed: feed)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            if !allowed.isEmpty { AIEstimatesSection(tools: allowed, now: now) }
            // Across the page under both columns: what the model servers and agents did lately.
            KindActivityCard(title: String(localized: "Model servers and agents"), kinds: [.modelServer, .agentSession],
                             color: Tokens.Palette.accent, model: model, graphHeight: 150)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear { model.ai.activate(); feed.activate() }
        .onDisappear { model.ai.deactivate(); feed.deactivate() }
    }
}

/// Tokens: the vendor's own daily count where the tool's command gives it (measured), and the
/// counts from this Mac's logs as estimates, each kind separately (never one summed "tokens used").
struct AIEstimatesSection: View {
    var tools: [ToolUsage]
    var now: Date

    /// "2026-11-30" as "Today", "Yesterday" or "28 Nov".
    static func dayLabel(_ iso: String, now: Date, calendar: Calendar = .current) -> String {
        let parser = DateFormatter()
        parser.calendar = calendar
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let day = parser.date(from: iso) else { return iso }
        if calendar.isDate(day, inSameDayAs: now) { return String(localized: "Today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return String(localized: "Yesterday")
        }
        return day.formatted(.dateTime.day().month(.abbreviated))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(String(localized: "Tokens"))
            ForEach(tools) { tool in
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.tool.displayName).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1)
                    if let day = tool.vendorDailyTokens.last {
                        HStack {
                            // The vendor's day as a word ("Today"), not its ISO date.
                            Text(Self.dayLabel(day.date, now: now) == String(localized: "Today")
                                 ? String(localized: "Counted by \(tool.tool.displayName)")
                                 : String(localized: "\(tool.tool.displayName), \(Self.dayLabel(day.date, now: now))"))
                                .foregroundStyle(Tokens.Palette.text2).lineLimit(1).frame(width: 150, alignment: .leading)
                            Text("\(Format.grouped(day.tokens)) tokens").monospacedDigit()
                            Chip(text: String(localized: "CLI"), style: .outline, height: 17)
                            Spacer()
                        }
                        .font(.system(size: 12))
                        .help("As \(tool.tool.displayName) counts them, for the day it last saw use")
                    }
                    if tool.estimates.isEmpty {
                        QuietNote(text: tool.estimatesUnavailableReason ?? "—")
                    }
                    ForEach(tool.estimates, id: \.window) { e in
                        HStack(spacing: 10) {
                            Text(Self.label(e)).foregroundStyle(Tokens.Palette.text2).frame(width: 120, alignment: .leading)
                            if let t = e.totals.value {
                                Text("\(e.totals.isEstimated ? "≈ " : "")\(Format.grouped(t.messages)) msgs").monospacedDigit()
                                Text("in \(Format.grouped(t.inputTokens))").monospacedDigit().foregroundStyle(Tokens.Palette.text2)
                                Text("out \(Format.grouped(t.outputTokens))").monospacedDigit().foregroundStyle(Tokens.Palette.text2)
                                Text("cache write \(Format.grouped(t.cacheWriteTokens))").monospacedDigit().foregroundStyle(Tokens.Palette.text3)
                                Text("cache read \(Format.grouped(t.cacheReadTokens))").monospacedDigit().foregroundStyle(Tokens.Palette.text3)
                            } else if let requests = e.codeRequests?.value {
                                Text("≈ \(Format.grouped(requests)) requests that wrote code").monospacedDigit()
                            } else {
                                Text("— \(e.totals.reason ?? "")").foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                            }
                            Spacer()
                        }
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .help(e.totals.isEstimated ? String(localized: "Counted from this Mac's logs; the plan also counts other devices")
                              : String(localized: "As \(tool.tool.displayName) itself counts them"))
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
        case .currentBlock: String(localized: "5-hour block")
        case .today: String(localized: "Today")
        default: String(localized: "Last 7 days")
        }
    }
}

/// Model server endpoints the user added: kind, host (loopback only) and port; remove per row.
struct AIEndpointsCard: View {
    var feed: AIPanelModel
    @State private var kind: ModelServerKind = .ollama
    @State private var host = "127.0.0.1"
    @State private var port = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(String(localized: "Model server endpoints"))
            ForEach(feed.endpoints) { e in
                HStack {
                    Text(e.kind.displayName).foregroundStyle(Tokens.Palette.text1)
                    Text("\(e.host):\(String(e.port))").monospacedDigit().foregroundStyle(Tokens.Palette.text2)
                    Spacer()
                    Button("Remove") { feed.removeEndpoint(e.id) }.controlSize(.mini)
                }
                .font(.system(size: 12))
            }
            if feed.endpoints.isEmpty { QuietNote(text: String(localized: "Default ports only")) }
            HStack(spacing: 6) {
                Picker("", selection: $kind) {
                    ForEach(ModelServerKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden().frame(width: 150)
                TextField("Host", text: $host).frame(width: 90)
                TextField("Port", text: $port).frame(width: 60)
                Button("Add") { problem = feed.addEndpoint(kind: kind, host: host, port: port); if problem == nil { port = "" } }
            }
            .textFieldStyle(.roundedBorder).controlSize(.small)
            if let problem { Text(problem).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.warn) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 12)
    }
}
