import SightglassEngine
import SightglassInsights
import SwiftUI

/// Insights (DESIGN 8.2, 15.3): the "Why" control, finding cards, and the rules with switches.
struct InsightsContent: View {
    @Bindable var vm: InsightsViewModel
    var openTimeline: (TimeRange) -> Void
    var phrasing: FindingPhrasing = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WhyControl(vm: vm, openTimeline: openTimeline)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Findings").capStyle()
                        Spacer()
                        Toggle("Show resolved", isOn: $vm.showResolved).toggleStyle(.visibleCheckbox).font(Tokens.Typography.small)
                        AreaPhaseNote(phase: vm.phase)
                    }
                    let shown = vm.shown
                    if shown.isEmpty, vm.phase == .ready || vm.evaluatedAt != nil {
                        QuietNote(text: String(localized: "No findings in the last hour."))
                    }
                    ForEach(shown) { f in
                        FindingCard(finding: f, graph: vm.graphs[f.id], worded: phrasing.generated(for: f),
                                    onDismiss: { vm.dismiss(f) }, onOpen: { openTimeline(f.evidence.range) })
                            .focusRing(radius: Tokens.Radius.md) { openTimeline(f.evidence.range) }
                            .task { await vm.loadGraph(for: f) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                RuleList(vm: vm).frame(width: 300)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Four questions, each answered by a chain of linked chips.
struct WhyControl: View {
    var vm: InsightsViewModel
    var openTimeline: (TimeRange) -> Void

    var body: some View {
        AreaSection(title: String(localized: "Why")) {
            HStack(spacing: 8) {
                ForEach(WhyQuestion.allCases, id: \.self) { q in
                    Button { Task { await vm.ask(q) } } label: {
                        Text(q.question).font(Tokens.Typography.smallSemibold)
                    }
                    .buttonStyle(.bordered)
                    .disabled(vm.asking != nil)
                }
            }
            ForEach(WhyQuestion.allCases.filter { vm.chains[$0] != nil }, id: \.self) { q in
                if let chain = vm.chains[q] { ChainRow(chain: chain, openTimeline: openTimeline) }
            }
        }
    }
}

/// A cause chain: chips left to right, effect first, each opening its stretch; then the stop.
struct ChainRow: View {
    var chain: CauseChain
    var openTimeline: (TimeRange) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(chain.question.question).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            FlowChips(links: chain.links, openTimeline: openTimeline)
            if let stop = chain.stop {
                Text(stop.text).font(Tokens.Typography.small)
                    .foregroundStyle(stop.kind == .noProblem ? Tokens.Palette.text2 : Tokens.Palette.text3)
            }
        }
        .padding(.top, 4)
    }
}

struct FlowChips: View {
    var links: [CauseLink]
    var openTimeline: (TimeRange) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(links.enumerated()), id: \.offset) { i, link in
                if i > 0 { Image(systemName: "arrow.left").font(.system(size: 10, weight: .semibold)).foregroundStyle(Tokens.Palette.text3) }
                Button { openTimeline(link.evidence.range) } label: {
                    Text(link.text).font(Tokens.Typography.chip).lineLimit(1)
                        .padding(.horizontal, 9).frame(height: 24)
                        .foregroundStyle(link.owner == nil ? Tokens.Palette.text1 : Tokens.Palette.accentText)
                        .background(Tokens.Palette.card2, in: Capsule())
                }
                .buttonStyle(.plain)
                .help(link.facts.map { "\($0.label) \($0.text)" }.joined(separator: " · "))
            }
        }
    }
}

/// The finding's sentence: the rule-based one, or the worded one marked as generated, with the
/// rule-based sentence on hover and to VoiceOver.
struct FindingSentence: View {
    var summary: String
    var worded: (text: String, model: String)?

    var body: some View {
        if let worded {
            VStack(alignment: .leading, spacing: 4) {
                Text(Format.unbreakable(worded.text)).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text2).fixedSize(horizontal: false, vertical: true)
                Label(String(localized: "Worded by \(worded.model) on this Mac"), systemImage: "sparkles")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            .help(String(localized: "Generated from the rule's sentence: \(summary)"))
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Generated. The rule's sentence: \(summary)"))
        } else {
            Text(Format.unbreakable(summary)).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One finding: title, rule chip, the sentence, the numbers, when, a small evidence graph, actions.
struct FindingCard: View {
    var finding: Finding
    var graph: EvidenceGraph?
    /// The sentence a model on this Mac worded from the rule-based one, when wording is on and it passed the check.
    var worded: (text: String, model: String)? = nil
    var onDismiss: () -> Void
    var onOpen: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                // The title is never cut: when it and the chips do not fit one line, the chips
                // move under it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        title
                        chips
                        Spacer(minLength: 6)
                        status
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        HStack(spacing: 6) { chips; Spacer(minLength: 6); status }
                    }
                }
                FindingSentence(summary: finding.summary, worded: worded)
                HStack(spacing: 18) {
                    ForEach(Array(finding.facts.prefix(4).enumerated()), id: \.offset) { _, fact in
                        FactLabel(label: fact.label, fact: fact)
                    }
                }
                HStack(spacing: 10) {
                    Text("\(finding.episode.start.areaClock)–\(finding.episode.end.areaClock)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    Spacer()
                    Button("Show in Timeline", action: onOpen).buttonStyle(.borderless).font(Tokens.Typography.smallSemibold)
                    if finding.status.isOpen { Button("Dismiss", action: onDismiss).buttonStyle(.borderless).font(Tokens.Typography.smallSemibold) }
                }
            }
            // The evidence graph once it is read; no column at all without one.
            if let graph, graph.values.contains(where: { $0 != nil }) {
                Sparkline(values: graph.values, color: color, ceiling: graph.ceiling, slots: graph.values.count, lineWidth: 1.3, showsNewest: false)
                    .frame(width: 150, height: 56)
            }
        }
        .padding(Tokens.Space.cardPadH)
        .card()
        .opacity(finding.status.isOpen ? 1 : 0.7)
    }

    private var title: some View {
        Text(FindingCard.title(finding)).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
            .lineLimit(1).fixedSize()
    }

    @ViewBuilder private var chips: some View {
        Chip(text: finding.rule.title, style: severityStyle)
        if finding.isEstimate { Chip(text: String(localized: "estimate"), style: .outline) }
    }

    private var status: some View { Chip(text: statusText, style: finding.status.isOpen ? .accent : .plain) }

    /// The owner, worktree or volume it is about; "This Mac" for system series and the machine.
    static func title(_ f: Finding) -> String {
        switch f.entity {
        case .owner, .worktree: f.entity.name
        case .volume(let mount): mount == "/" ? String(localized: "Startup disk") : mount
        case .series, .machine: String(localized: "This Mac")
        }
    }

    private var statusText: String {
        switch finding.status {
        case .open(let since): String(localized: "open since \(since.areaClock)")
        case .resolved(let at): String(localized: "resolved \(at.areaClock)")
        case .dismissed: String(localized: "dismissed")
        }
    }

    private var severityStyle: Chip.Style {
        switch finding.severity { case .critical: .crit; case .warning: .warn; case .info: .plain }
    }

    private var color: Color {
        switch finding.rule {
        case .sustainedCPU, .thermalThrottling: Tokens.Palette.cpu
        case .memoryPressure, .swapGrowth, .leakSuspect, .idleCost: Tokens.Palette.memory
        case .batteryDrain: Tokens.Palette.power
        case .diskFilling: Tokens.Palette.disk
        case .networkDominance, .connectivityDrops, .poorInternet: Tokens.Palette.network
        }
    }
}

/// Every rule with its switch, the switches in one column. Rules that could not judge are
/// grouped last under a single "No data to judge" note; each one's reason is on hover.
struct RuleList: View {
    var vm: InsightsViewModel
    @State private var notify = InsightsPreferences.notifyFindings
    var body: some View {
        let groups = RuleList.groups(FindingRule.allCases) { vm.note(for: $0) != nil }
        AreaSection(title: String(localized: "Rules")) {
            Toggle("Notify for critical findings", isOn: $notify)
                .toggleStyle(.visibleCheckbox).font(Tokens.Typography.small)
                .onChange(of: notify) { InsightsPreferences.notifyFindings = notify }
            ForEach(groups.judged, id: \.self) { row($0) }
            if !groups.waiting.isEmpty {
                // Almost no prose (DESIGN 12): said once; each rule's reason is on hover.
                Text("No data to judge").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    .padding(.top, 6)
                ForEach(groups.waiting, id: \.self) { row($0) }
            }
        }
    }

    /// Rules that judged, then rules that had no data, each in their usual order.
    static func groups(_ rules: [FindingRule], lacksData: (FindingRule) -> Bool) -> (judged: [FindingRule], waiting: [FindingRule]) {
        (rules.filter { !lacksData($0) }, rules.filter(lacksData))
    }

    private func row(_ rule: FindingRule) -> some View {
        let note = vm.note(for: rule)
        return HStack {
            Text(rule.title).font(Tokens.Typography.body).foregroundStyle(note == nil ? Tokens.Palette.text1 : Tokens.Palette.text2)
            Spacer(minLength: 12)
            Toggle(rule.title, isOn: Binding(get: { !vm.disabled.contains(rule) }, set: { vm.setRule(rule, on: $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
        .help(note ?? "")
    }
}
