import SightglassAI
import SightglassEngine
import SwiftUI

/// AI (DESIGN.md 7.9): coding-tool limits, local models, provider status, agents running now.
/// Model servers and limit files are read only while this panel or the AI area is open.
struct AIPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    var feed: AIPanelModel = .shared
    @State private var now = Date()

    var body: some View {
        let snapshot = feed.displayed(model.ai.value)
        PanelFrame(module: .ai, subtitle: AIHeader(state: model.ai.state, takenAt: snapshot?.takenAt).subtitle, coordinator: coordinator,
                   condition: model.ai.state.panelCondition, retry: { Task { await model.ai.refresh() } }) {
            let models = feed.mergedModels(snapshot?.models)
            // Sections in the owner's order (Settings › Menu bar › Module panels).
            ForEach(model.settings.appearance.sections(.ai).visible(.ai), id: \.self) { section in
                switch section {
                case .tools:
                    AIToolsSection(tools: (snapshot?.usage ?? []).filter(\.installed), now: snapshot?.takenAt ?? now, loading: snapshot == nil, feed: feed)
                case .models:
                    AIModelsSection(report: models, feed: feed)
                case .servers:
                    KindActivityCard(title: String(localized: "Model servers"), kinds: [.modelServer], color: Tokens.Palette.gpu, model: model,
                                     emptyText: models.map { $0.servers.contains(where: \.reachable) } == false
                                         ? String(localized: "No model server running") : nil)
                case .agents:
                    AIAgentsSection(agents: (model.snapshot?.attribution?.owners ?? []).filter { $0.owner.id.kind == .agentSession })
                case .providers:
                    AIProvidersSection(feed: feed)
                default:
                    EmptyView()
                }
            }
        } footer: {
            HStack {
                Spacer()
                SelfCostLine(cost: model.snapshot?.selfCost)
            }
        }
        .onAppear { model.ai.activate(); feed.activate() }
        .onDisappear { model.ai.deactivate(); feed.deactivate() }
    }
}

struct AIHeader: View {
    var state: StoreState
    var takenAt: Date?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").font(.system(size: 15, weight: .semibold)).foregroundStyle(Tokens.Palette.accentText)
                .frame(width: 30, height: 30).background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text("AI").font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                Text(subtitle).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            Spacer()
        }
    }

    var subtitle: String {
        switch state {
        case .idle, .loading: takenAt.map { String(localized: "Read at \(AIRows.stamp($0, now: Date()))") } ?? String(localized: "Reading")
        case .ready: String(localized: "Live")
        case .stale(let since): String(localized: "Stale since \(AIRows.stamp(since, now: Date()))")
        case .unavailable: String(localized: "Not available")
        }
    }
}

/// One card per allowed coding tool (ring, countdown, week bar, source chip, Live limits switch),
/// after one compact row of switches for the tools whose files may not be read yet.
struct AIToolsSection: View {
    var tools: [ToolUsage]
    var now: Date
    var loading: Bool
    @Bindable var feed: AIPanelModel = .shared

    var body: some View {
        let waiting = tools.filter { !feed.consent.isAllowed($0.tool) }
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Coding tools")
            if tools.isEmpty {
                if loading { SkeletonRows(count: 2) } else { QuietNote(text: String(localized: "No coding tool found")) }
            }
            if !waiting.isEmpty { consentRow(waiting.map(\.tool)) }
            ForEach(tools.filter { feed.consent.isAllowed($0.tool) }) { tool in allowedCard(tool) }
        }
    }

    /// One row for every tool found whose files may not be read yet: a switch each. Nothing of a
    /// tool is read, and no card is drawn for it, until its switch is on.
    private func consentRow(_ tools: [CodingTool]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Read usage files").font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1)
                Text("On this Mac only").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                Spacer()
            }
            .help(String(localized: "Each tool's own files show its limits and token counts. Nothing is sent anywhere."))
            ForEach(tools, id: \.self) { tool in
                HStack {
                    Text(tool.displayName).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    Spacer()
                    DrawnSwitch(isOn: Binding(get: { feed.consent.isAllowed(tool) }, set: { feed.consent.set(tool, allowed: $0) }),
                                label: String(localized: "Read \(tool.displayName)'s usage files"))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 12)
        .accessibilityElement(children: .contain)
    }

    private func allowedCard(_ tool: ToolUsage) -> some View {
        let lines = AIRows.lines(tool, now: now)
        let first = lines.first
        let week = lines.first { $0.label.lowercased().hasPrefix("weekly") }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                RingGauge(value: first?.used, color: first?.isStale == true ? Tokens.Palette.text3 : Tokens.Palette.accent, lineWidth: 4) {
                    Text(first?.used.map { Format.percent($0) } ?? "—").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(tool.tool.displayName).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1)
                        if !lines.isEmpty { Chip(text: AIRows.sourceChip(tool.source), style: .outline, height: 17) }
                    }
                    if lines.isEmpty {
                        // No limit known: one short line; the full reason on hover.
                        Text(AIRows.shortReason(tool)).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                            .lineLimit(1).help(tool.limitsUnavailableReason ?? "")
                    } else {
                        Text(AIRows.mainFigure(tool, now: now))
                            .font(Tokens.Typography.mid).monospacedDigit()
                            .foregroundStyle(first?.isStale == true ? Tokens.Palette.warn : Tokens.Palette.text1)
                    }
                }
                Spacer()
            }
            if let week {
                HStack(spacing: 8) {
                    Text("Week").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    ShareBar(fraction: week.used ?? 0, color: week.isStale ? Tokens.Palette.text3 : Tokens.Palette.accent, height: 4)
                    Text(week.used.map { Format.percent($0) + "%" } ?? "—").font(Tokens.Typography.small).monospacedDigit()
                        .foregroundStyle(Tokens.Palette.text2)
                }
            }
            ForEach(lines.filter { !$0.isStale }) { line in
                Text("\(line.label): \(line.usedText) · \(line.resetText)")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    .lineLimit(1)
            }
            // Stale windows: one short line, the full detail on hover (minimal-text rule).
            let stale = lines.filter(\.isStale)
            if let first = stale.first, stale.count == lines.count {
                Text("Not current\(first.ageText.map { " · \($0)" } ?? "")")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.warn)
                    .lineLimit(1)
                    .help(stale.map { "\($0.label): \($0.usedText) · \($0.resetText)\($0.ageText.map { " · \($0)" } ?? "")" }
                        .joined(separator: "\n"))
            }
            liveSwitch(tool)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 12)
        .accessibilityElement(children: .contain)
    }
}

extension AIToolsSection {
    /// Claude Code: Sightglass's status line receives the plan's limits. Codex: ask the codex command every 5 minutes.
    @ViewBuilder
    func liveSwitch(_ tool: ToolUsage) -> some View {
        switch tool.tool {
        case .claudeCode:
            HStack {
                Text("Live limits").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                Spacer()
                if feed.claudeLiveState == .taken {
                    Text("Status line in use").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                } else {
                    DrawnSwitch(isOn: Binding(get: { feed.claudeLiveState == .on }, set: { feed.setClaudeLive($0) }),
                                label: String(localized: "Claude Code live limits"))
                        .help("Adds Sightglass as Claude Code's status line, which receives the plan's limits after each response")
                }
            }
            if let problem = feed.claudeLiveProblem {
                Text(problem).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.warn).lineLimit(2)
            }
        case .codex:
            HStack {
                Text("Live limits").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                Spacer()
                DrawnSwitch(isOn: $feed.codexCLIOn, label: String(localized: "Codex live limits"))
                    .help("Runs codex app-server every 5 minutes; Codex asks its server with its own sign-in")
            }
        case .cursor, .openCode:
            EmptyView()
        }
    }
}

/// Local model servers: state, memory held, Unload, Test speed on demand.
struct AIModelsSection: View {
    var report: ModelServersReport?
    var feed: AIPanelModel

    var body: some View {
        let servers = report?.servers.filter(\.reachable) ?? []
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Local models")
            if report == nil {
                QuietNote(text: String(localized: "Looking"))
            } else if servers.isEmpty {
                QuietNote(text: report?.noneFoundReason ?? String(localized: "No model server running"))
            }
            ForEach(servers) { server in
                ForEach(server.models) { m in row(server, m) }
                if server.models.isEmpty {
                    QuietNote(text: String(localized: "\(server.name): no model"))
                }
            }
            if let note = feed.actionNote { QuietNote(text: note) }
        }
    }

    private func row(_ server: ModelServer, _ m: LocalModel) -> some View {
        let key = server.id + "/" + m.name
        let loaded = m.loaded.value == true
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                loadMark(ModelLoadMark.of(m.loaded))
                Text(m.name).foregroundStyle(Tokens.Palette.text1).lineLimit(1).truncationMode(.middle)
                Text(server.name).foregroundStyle(Tokens.Palette.text3)
                Spacer()
                InlineValue(shown: AIRows.memoryHeld(m)).help(AIRows.memoryHelp(m))
                if loaded, server.endpoint.kind == .ollama {
                    Button("Unload") { feed.unload(server, m) }.controlSize(.mini).disabled(feed.busy.contains(key))
                }
                Button(feed.busy.contains(key) ? "Testing…" : "Test speed") { feed.testSpeed(server, m) }
                    .controlSize(.mini).disabled(feed.busy.contains(key))
            }
            // What the server itself reports while serving (llama.cpp, vLLM), and the context loaded.
            let live = [m.tokensPerSecond.value.map { "\(Format.trimmed($0)) tok/s" },
                        m.contextInUse.value.map { String(localized: "context \(Format.percent($0))% used") },
                        m.contextLength.map { String(localized: "\(Format.grouped($0)) context") }].compactMap { $0 }
            if !live.isEmpty {
                Text(live.joined(separator: " · ")).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    .padding(.leading, 15).lineLimit(1)
            }
            if let result = feed.speed[key] {
                switch result {
                case .success(let r):
                    Text("\(Shown.from(r.tokensPerSecond, unit: "tok/s") { Format.trimmed($0) }.inline) · first token \(Shown.from(r.timeToFirstTokenSeconds, unit: "s") { Format.trimmed($0) }.inline)")
                        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).padding(.leading, 15)
                case .failure(let e):
                    Text(e.message).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.warn).padding(.leading, 15).lineLimit(2)
                }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 4)
    }

    /// The row's state mark: a green dot when loaded, a grey one when not, and a dash with
    /// the reason when the server does not say (never the "not loaded" dot).
    private func loadMark(_ mark: ModelLoadMark) -> some View {
        Group {
            switch mark {
            case .loaded: Circle().fill(Tokens.Palette.ok)
            case .notLoaded: Circle().fill(Tokens.Palette.text3)
            case .unknown(let reason): InlineValue(shown: .dash(reason)).fixedSize()
            }
        }
        .frame(width: 7, height: 7)
        .help(mark.label)
        .accessibilityElement()
        .accessibilityLabel(mark.label)
    }
}

/// What a local model's row shows for "is it loaded": yes, no, or not reported by its server.
enum ModelLoadMark: Equatable {
    case loaded, notLoaded, unknown(String)

    static func of(_ loaded: Reading<Bool>) -> ModelLoadMark {
        switch loaded {
        case .measured(let on), .estimated(let on): on ? .loaded : .notLoaded
        case .unavailable(let reason): .unknown(reason)
        }
    }

    /// The mark's tooltip and what VoiceOver says for it.
    var label: String {
        switch self {
        case .loaded: String(localized: "Loaded")
        case .notLoaded: String(localized: "Not loaded")
        case .unknown(let reason): reason.isEmpty ? String(localized: "Not known whether it is loaded") : reason
        }
    }
}

/// Agents running now, from the engine's attribution.
struct AIAgentsSection: View {
    var agents: [OwnerUsage]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Agents now")
            if agents.isEmpty { QuietNote(text: String(localized: "None running")) }
            ForEach(agents) { a in
                HStack {
                    OwnerIcon(owner: a.owner, size: 20)
                    Text(a.owner.name).foregroundStyle(Tokens.Palette.text1)
                    Text(a.sessionCount == 1 ? "1 session" : "\(a.sessionCount) sessions").foregroundStyle(Tokens.Palette.text3)
                    Spacer()
                    InlineValue(shown: Shown.from(a.cpu, unit: "%") { Format.cpuPercent($0) })
                }
                .font(.system(size: 12))
                .padding(.horizontal, 4)
            }
        }
    }
}

/// Provider status pages: off until switched on; incidents tinted.
struct AIProvidersSection: View {
    @Bindable var feed: AIPanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: String(localized: "Provider status")) {
                DrawnSwitch(isOn: $feed.providerStatusOn, label: String(localized: "Provider status"))
                    .help("Reads the providers' public status pages every 5 minutes")
            }
            if feed.providerStatusOn {
                HStack {
                    Text("Notify on incidents").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    Spacer()
                    DrawnSwitch(isOn: $feed.notifyIncidents, label: String(localized: "Notify on provider incidents"))
                }
                .padding(.horizontal, 4)
            }
            if !feed.providerStatusOn {
                QuietNote(text: String(localized: "Off"))
            } else if feed.providers.isEmpty {
                QuietNote(text: String(localized: "Reading"))
            }
            ForEach(feed.providers) { p in
                HStack {
                    Text(p.provider.name).foregroundStyle(Tokens.Palette.text1)
                    Spacer()
                    Text(p.description ?? p.indicator.current.value?.rawValue ?? (p.indicator.current.reason ?? "—"))
                        .foregroundStyle(p.needsAttention ? Tokens.Palette.warn : Tokens.Palette.text2).lineLimit(1)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(p.needsAttention ? Tokens.Palette.warn.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.xs))
            }
        }
    }
}
