import SightglassDeveloper
import SightglassEngine
import SwiftUI

/// Developer (DESIGN 7.8): agents, worktrees, containers, listening ports, a reclaim row.
struct DeveloperPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator? = nil
    @State private var vm: DeveloperViewModel
    @Environment(\.isSnapshot) private var isSnapshot

    init(model: AppModel, coordinator: PanelCoordinator? = nil, feed: (any DeveloperFeed)? = nil) {
        self.model = model
        self.coordinator = coordinator
        _vm = State(initialValue: DeveloperViewModel.make(model: model, feed: feed))
    }

    var body: some View {
        let layout = model.settings.developer.panelLayout(base: model.settings.appearance.sections(.developer))
        // Builds and tests stay where they always were, under everything else, while they are
        // the last section; moved up in Settings › Developer, they sit among the other sections.
        let trailing = layout.last == .workUnits
        VStack(alignment: .leading, spacing: 0) {
            DeveloperPanelContent(vm: vm, openArea: { area in
                // Closes the panel unless pinned, then opens the area, as the other panels' window button does.
                guard let coordinator else { return }
                if area == .developer { coordinator.openInWindow(.developer) } else {
                    if !coordinator.isPinned(.developer) { coordinator.close(.developer) }
                    coordinator.actions?.openWindow(area)
                }
            }, pin: coordinator.map { c in PanelPin(isPinned: c.isPinned(.developer), toggle: { c.setPinned(.developer, !c.isPinned(.developer)) }) },
               layout: trailing ? Array(layout.dropLast()) : layout, appModel: model)
                .onChange(of: model.settings.developer, initial: true) { _, settings in vm.settings = settings }
                .onChange(of: model.developer.state, initial: true) { _, state in
                    // A store held stale (review renders, or a source that stopped) shows as stale here too.
                    switch state {
                    case .stale(let since): vm.markStale(since: since)
                    case .unavailable(let reason): vm.markUnavailable(reason)
                    default: break
                    }
                }
            KindActivityCard(title: String(localized: "Agents and containers"), kinds: [.agentSession, .containerRuntime],
                             color: Tokens.Palette.cpu, model: model)
                .padding(.horizontal, Look.current.panelPadding)
                .padding(.bottom, 8)
            if trailing {
                DeveloperWorkUnits(vm: vm, appModel: model) { coordinator?.openInWindow(.developer) }
                    .padding([.horizontal, .bottom], Look.current.panelPadding)
            }
        }
            .onAppear {
                // A render's fixed data never updates; it is not stale for that.
                vm.watchesForStale = !isSnapshot
                vm.activate()
            }
            .onDisappear { vm.deactivate() }
            // Disk use once per opening, after the first snapshot names the runtimes.
            .task(id: vm.update?.snapshot.runtimes.map(\.endpoint.resolvedPath) ?? []) { await vm.refreshDisk() }
    }
}

extension DeveloperViewModel {
    /// A view model over `feed`, or over the app's developer store, filled with what the store already has.
    static func make(model: AppModel, feed: (any DeveloperFeed)?) -> DeveloperViewModel {
        if let feed {
            let vm = DeveloperViewModel(feed: feed)
            vm.settings = model.settings.developer
            return vm
        }
        let store = StoreDeveloperFeed(store: model.developer, ports: DemoMode.isOn ? DemoPortSource() : SystemPortSource())
        let vm = DeveloperViewModel(feed: DemoMode.isOn ? DemoDeveloperFeed(store) : store)
        vm.settings = model.settings.developer
        if let current = store.current { vm.receive(current) }
        return vm
    }
}

/// The panel's content, separate from the feed so renders and tests can drive it.
/// The pin button's state and action, as the other panels' headers have it.
struct PanelPin {
    var isPinned: Bool
    var toggle: () -> Void
}

struct DeveloperPanelContent: View {
    @Bindable var vm: DeveloperViewModel
    var openArea: (WindowArea) -> Void
    var pin: PanelPin? = nil
    var width: CGFloat = 400
    /// The shown sections in order (Settings › Menu bar › Module panels).
    var order: [PanelSection] = PanelSection.sections(of: .developer)
    /// The shown sections in order, builds and tests among them (Settings › Developer); nil
    /// draws `order` with builds and tests last.
    var layout: [DeveloperSection]? = nil
    /// The app's model, for the receipts under builds and tests; nil in renders and tests.
    var appModel: AppModel? = nil

    var body: some View {
        let rows = vm.rows
        VStack(alignment: .leading, spacing: Look.current.sectionGap) {
            header(rows)
            SearchField(text: $vm.query)
            if let confirmation = vm.pendingConfirmation {
                ConfirmationCard(confirmation: confirmation, onCancel: { vm.cancelPending() }, onConfirm: { Task { await vm.confirm() } },
                                 option: vm.pendingBranchOption)
            }
            if let error = vm.lastError { ActionResultLine(text: error) }
            switch vm.phase {
            case .loading:
                SkeletonRows(count: 3)
                    .help(String(localized: "Reading worktrees, agents and containers…"))
            case .unavailable(let reason):
                PanelConditionLine(condition: .failed(reason: reason)) { vm.retry() }
            case .stale(let since):
                PanelConditionLine(condition: .stale(since: since)) { vm.retry() }
                sections(rows).opacity(0.55)
            case .ready:
                sections(rows)
            }
            reclaimRow
            updatesRow
        }
        .padding(Look.current.panelPadding)
        .frame(width: width, alignment: .topLeading)
    }

    private func header(_ rows: DeveloperRows) -> some View {
        HStack(spacing: 9) {
            Image(systemName: Module.developer.symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Module.developer.color)
                .frame(width: 26, height: 26)
                .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
                // As every panel's header (`PanelHeader`): the module hue's soft glow behind the tile.
                .background(RadialGradient(colors: [Module.developer.color.opacity(0.28), Module.developer.color.opacity(0)], center: .center,
                                           startRadius: 2, endRadius: 26).frame(width: 52, height: 52))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Developer").font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                Text(subtitle(rows)).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let pin {
                IconButton(symbol: pin.isPinned ? "pin.fill" : "pin",
                           label: pin.isPinned ? String(localized: "Unpin: close this floating panel when you click elsewhere")
                                             : String(localized: "Keep this panel open as a floating window"),
                           action: pin.toggle)
            }
            IconButton(symbol: "macwindow", label: String(localized: "Open Developer in the main window")) { openArea(.developer) }
        }
    }

    /// Counts only once the first scan returned: an unknown count is never shown as zero.
    private func subtitle(_ rows: DeveloperRows) -> String {
        guard vm.update != nil else { return "—" }
        let agents = rows.agents.count, worktrees = rows.worktreeCount, containers = rows.containers.filter(\.running).count
        return [DeveloperPanelContent.agents(agents), DeveloperPanelContent.worktrees(worktrees), DeveloperPanelContent.containers(containers)].joined(separator: " · ")
    }

    // One count per phrase, singular for one: "1 agent", not "1 agents".
    static func agents(_ n: Int) -> String { n == 1 ? String(localized: "1 agent") : String(localized: "\(n) agents") }
    static func worktrees(_ n: Int) -> String { n == 1 ? String(localized: "1 worktree") : String(localized: "\(n) worktrees") }
    static func containers(_ n: Int) -> String { n == 1 ? String(localized: "1 container") : String(localized: "\(n) containers") }

    /// The sections drawn here, in order.
    private var shownSections: [DeveloperSection] {
        layout ?? (order.compactMap { DeveloperSection(panel: $0) } + [.workUnits])
    }

    @ViewBuilder private func sections(_ rows: DeveloperRows) -> some View {
        if rows.isEmpty {
            QuietNote(text: vm.query.isEmpty ? String(localized: "No agents, worktrees or containers.") : String(localized: "Nothing matches “\(vm.query)”."))
        }
        if let finding = rows.agentFinding { DeveloperFindingLine(text: finding) }
        ForEach(shownSections) { section in
            switch section {
            case .agents: agentsSection(rows)
            case .worktrees: worktreesSection(rows)
            case .containers: containersSection(rows)
            case .ports: portsSection(rows)
            case .workUnits: DeveloperWorkUnits(vm: vm, appModel: appModel) { openArea(.developer) }
            }
        }
    }

    @ViewBuilder private func agentsSection(_ rows: DeveloperRows) -> some View {
        if !rows.agents.isEmpty {
            let agents = DeveloperRows.limited(rows.agents, to: vm.settings.rowLimit(.agents))
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: DeveloperSection.agents.title) { SectionCount(shown: agents.shown.count, total: rows.agents.count) }
                ForEach(agents.shown) { AgentLine(agent: $0) }
                if agents.more > 0 { MoreLine(count: agents.more) { openArea(.developer) } }
            }
        }
    }

    @ViewBuilder private func worktreesSection(_ rows: DeveloperRows) -> some View {
        if !rows.worktrees.isEmpty || rows.gitUnavailable != nil || rows.hiddenCleanWorktrees > 0 {
            let worktrees = DeveloperRows.limited(rows.worktrees, to: vm.settings.rowLimit(.worktrees))
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: DeveloperSection.worktrees.title) {
                    HStack(spacing: 8) {
                        // Of every worktree found: the ones behind "N more" and the hidden clean ones count too.
                        SectionCount(shown: worktrees.shown.count, total: rows.worktreeCount)
                        Button("All ›") { openArea(.developer) }.buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                            .help("Open the whole list in the Developer window")
                    }
                }
                if let reason = rows.gitUnavailable { QuietNote(text: reason) }
                ForEach(worktrees.shown) { w in
                    WorktreeLine(row: w) {
                        vm.pending = w.removal.action(path: w.id, branch: w.branch, repositoryRoot: w.repositoryRoot)
                    }
                        .contextMenu {
                            WorktreeOpenButtons(path: w.id)
                            WorktreeRemoveButtons(path: w.id, branch: w.branch, repositoryRoot: w.repositoryRoot, removal: w.removal,
                                                  branchToRemove: w.branchToRemove) { vm.pending = $0 }
                        }
                }
                if worktrees.more > 0 { MoreLine(count: worktrees.more) { openArea(.developer) } }
                if rows.hiddenCleanWorktrees > 0 { QuietNote(text: DeveloperRows.hiddenCleanText(rows.hiddenCleanWorktrees)) }
            }
        }
    }

    @ViewBuilder private func containersSection(_ rows: DeveloperRows) -> some View {
        if !rows.containers.isEmpty || !rows.runtimeErrors.isEmpty {
            let containers = DeveloperRows.limited(rows.containers, to: vm.settings.rowLimit(.containers))
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: DeveloperSection.containers.title) { SectionCount(shown: containers.shown.count, total: rows.containers.count) }
                ForEach(rows.runtimeErrors, id: \.self) { QuietNote(text: $0) }
                ForEach(containers.shown) { c in
                    ContainerLine(row: c) { vm.pending = .restartContainer(id: c.id, name: c.name, runtime: c.runtime) }
                        .contextMenu {
                            ContainerActionButtons(id: c.id, name: c.name, running: c.running, runtime: c.runtime) { a in Task { await vm.request(a) } }
                        }
                }
                if containers.more > 0 { MoreLine(count: containers.more) { openArea(.developer) } }
            }
        }
    }

    @ViewBuilder private func portsSection(_ rows: DeveloperRows) -> some View {
        if !rows.ports.isEmpty {
            let limit = vm.settings.rowLimit(.ports)
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: DeveloperSection.ports.title) {
                    SectionCount(shown: limit > 0 ? min(limit, rows.ports.count) : rows.ports.count, total: rows.ports.count)
                }
                PortChips(ports: rows.ports, limit: limit > 0 ? limit : Int.max) { a in Task { await vm.request(a) } }
            }
        }
    }

    /// Shown only when app updates were found (Packages › Updates); nothing is checked from here.
    @ViewBuilder private var updatesRow: some View {
        let updates = AppUpdatesStore.shared.updates
        if !updates.isEmpty {
            Button { openArea(.packages) } label: {
                HStack {
                    Image(systemName: "arrow.down.circle").foregroundStyle(Tokens.Palette.text2)
                    Text("\(updates.count) app updates").foregroundStyle(Tokens.Palette.text1)
                    if updates.contains(where: \.isRunning) { Text("some running").foregroundStyle(Tokens.Palette.text3) }
                    Spacer()
                    Text("Packages ›").foregroundStyle(Tokens.Palette.text2)
                }
                .font(Tokens.Typography.small)
                .padding(.horizontal, 10).frame(height: 30)
                .card(radius: 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var reclaimRow: some View {
        Button { openArea(.packages) } label: {
            HStack {
                Image(systemName: "shippingbox").foregroundStyle(Tokens.Palette.text2)
                Text("Reclaim space").foregroundStyle(Tokens.Palette.text1)
                if let free = vm.reclaimableInRuntimes {
                    // What the container runtimes could free, as they report it; a dash while unknown.
                    InlineValue(shown: Shown.from(free) { Format.diskBytes($0).text }).help("Unused images, stopped containers, volumes and build cache")
                    Text("in containers").foregroundStyle(Tokens.Palette.text3)
                }
                Spacer()
                Text("Packages ›").foregroundStyle(Tokens.Palette.text2)
            }
            .font(Tokens.Typography.small)
            .padding(.horizontal, 10).frame(height: 30)
            .card(radius: 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Builds and test runs in the panel: the recent list (outcome, duration, and the comparison
/// with the run before) and, with the app's model, the receipts of the newest two.
struct DeveloperWorkUnits: View {
    var vm: DeveloperViewModel
    /// Nil in renders and tests, which have no recorded history to read receipts from.
    var appModel: AppModel? = nil
    /// Opens the Developer area, where the whole list is.
    var openArea: () -> Void = {}

    var body: some View {
        let recent = DeveloperRows.limited(vm.workUnitRows, to: vm.settings.rowLimit(.workUnits))
        if !recent.shown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: DeveloperSection.workUnits.title) {
                    SectionCount(shown: recent.shown.count, total: recent.shown.count + recent.more)
                }
                ForEach(recent.shown) { WorkUnitLine(row: $0) }
                if recent.more > 0 { MoreLine(count: recent.more, action: openArea) }
            }
        }
        if let appModel {
            // The view model keeps the units finished while the panel is open; one snapshot only
            // carries those of its own two seconds.
            RecentReceipts(model: appModel, finished: Array(vm.finishedUnits.reversed()))
        }
    }
}

/// A section's count beside its title, in the type the other panels give a title's note: "3",
/// or "6 of 14" when the list is cut at its row limit.
struct SectionCount: View {
    var shown: Int
    var total: Int
    var body: some View {
        Text(DeveloperRows.countText(shown: shown, total: total))
            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
            .fontDesign(Look.current.fontDesign)
    }
}

/// "4 more ›" under a list cut at its row limit: the whole list is in the window.
struct MoreLine: View {
    var count: Int
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text("\(count) more ›").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                .padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open the whole list in the Developer window")
    }
}

struct SearchField: View {
    @Binding var text: String
    @Environment(\.isSnapshot) private var snapshot
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Tokens.Palette.text3)
            // An AppKit text field cannot be drawn into an image; renders show the placeholder.
            if snapshot {
                Text(text.isEmpty ? String(localized: "Search") : text).foregroundStyle(text.isEmpty ? Tokens.Palette.text3 : Tokens.Palette.text1)
                Spacer()
            } else {
                TextField("Search", text: $text).textFieldStyle(.plain)
            }
        }
        .font(Tokens.Typography.small)
        .padding(.horizontal, 10).frame(height: 26)
        .background(Tokens.Palette.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Tokens.Palette.line, lineWidth: 1))
    }
}

struct AgentLine: View {
    var agent: DeveloperRows.Agent
    var body: some View {
        HStack(spacing: 8) {
            AgentIcon(tool: agent.tool, size: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(agent.tool).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                Text(agent.place).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).lineLimit(1).truncationMode(.head)
            }
            // The name keeps its width; the place line gives way first.
            .layoutPriority(1)
            Spacer(minLength: 6)
            if agent.stateKnown {
                if agent.state?.needsAttention == true { AgentAttentionMark() }
                // A status, not a figure: no ≈. The help says it is inferred.
                Chip(text: agent.state?.text ?? (agent.waiting ? String(localized: "waiting") : String(localized: "working")),
                     style: agent.waiting ? .warn : .plain).fixedSize()
                    .help(agent.state?.help ?? "")
            }
            InlineValue(shown: agent.cpu).frame(width: 52, alignment: .trailing)
            InlineValue(shown: agent.memory).frame(width: 60, alignment: .trailing)
        }
        .font(Tokens.Typography.small)
        // As tall as the rows of the other lists, which hold an icon button.
        .frame(minHeight: 28)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Beside an agent that has waited longer than the time set in Settings › Developer.
struct AgentAttentionMark: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(Tokens.Palette.warn)
            .help("Waiting longer than the time set in Settings › Developer")
            .accessibilityLabel(String(localized: "Needs attention"))
    }
}

/// The panel's one sentence (DESIGN 12): what needs the owner's attention.
struct DeveloperFindingLine: View {
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Palette.warn).accessibilityHidden(true)
            Text(Format.unbreakable(text)).foregroundStyle(Tokens.Palette.text2).fixedSize(horizontal: false, vertical: true)
        }
        .font(Tokens.Typography.small)
        .padding(.horizontal, 4)
    }
}

struct WorktreeLine: View {
    var row: DeveloperRows.WorktreeRow
    var onRemove: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            StateDot(state: row.state)
            // The name is never cut: the status goes beside it when both fit, else under it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    WorktreeTitle(title: row.title, whole: true)
                    Spacer(minLength: 6)
                    status.fixedSize()
                }
                VStack(alignment: .leading, spacing: 1) {
                    WorktreeTitle(title: row.title)
                    status
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            InlineValue(shown: row.memory).font(Tokens.Typography.small).frame(width: 60, alignment: .trailing)
            // A fixed slot keeps the columns aligned whether or not Remove is offered.
            // An icon, so the slot every row keeps is narrow and the names get the room.
            Group {
                // Offered for every worktree that can be removed; what it needs is listed before anything happens.
                if row.removal.blockedReason == nil {
                    IconButton(symbol: "trash", label: String(localized: "Remove \(row.title)…"), action: onRemove)
                } else {
                    Color.clear
                }
            }
            .frame(width: 28, alignment: .trailing)
        }
        // Every row as tall as the one with the icon.
        .frame(minHeight: 28)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    /// The state in words, ahead and behind, the last commit's age, and the stale mark.
    private var status: some View {
        HStack(spacing: 5) {
            Text(row.changes).foregroundStyle(Tokens.Palette.text2)
            if let sync = row.sync {
                separator
                InlineValue(shown: sync, color: Tokens.Palette.text2)
            }
            if row.state != .missing {
                separator
                InlineValue(shown: row.age, color: Tokens.Palette.text2)
            }
            if row.stale {
                Chip(text: String(localized: "stale"), style: .warn, height: 16)
                    .help("Clean and idle, and its last commit is older than the age set in Settings › Developer")
            }
        }
        .font(Tokens.Typography.small).lineLimit(1)
    }

    private var separator: some View {
        Text(verbatim: "·").foregroundStyle(Tokens.Palette.text3).accessibilityHidden(true)
    }
}

/// "repository / branch": the repository name stays whole; the branch is shortened from the
/// middle only when the row is out of room.
struct WorktreeTitle: View {
    var title: String
    /// Drawn whole (for a layout that only uses it when it fits).
    var whole = false
    var body: some View {
        let parts = title.components(separatedBy: " / ")
        let branch = parts.count > 1 ? parts.dropFirst().joined(separator: " / ") : title
        HStack(spacing: 0) {
            if parts.count > 1 {
                Text(parts[0]).foregroundStyle(Tokens.Palette.text2).lineLimit(1).fixedSize()
                Text(" / ").foregroundStyle(Tokens.Palette.text3).fixedSize()
            }
            if whole {
                Text(branch).foregroundStyle(Tokens.Palette.text1).lineLimit(1).fixedSize()
            } else {
                Text(branch).foregroundStyle(Tokens.Palette.text1).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(Tokens.Typography.bodyMedium)
        .help(title)
    }
}

/// 7 pt state dot (DESIGN 9): filled when busy or changed, hollow when idle.
struct StateDot: View {
    var state: DeveloperRows.WorktreeRow.State
    var body: some View {
        let color: Color = switch state {
        case .active: Tokens.Palette.ok
        case .changed: Tokens.Palette.warn
        case .missing: Tokens.Palette.crit
        case .clean, .merged, .unknown: Tokens.Palette.text3
        }
        Group {
            if state == .clean || state == .merged || state == .unknown { Circle().strokeBorder(color, lineWidth: 1.5) } else { Circle().fill(color) }
        }
        .frame(width: 7, height: 7)
        .accessibilityLabel(Self.label(state))
    }

    /// The state in words, for VoiceOver: the dot alone is colour and shape.
    static func label(_ state: DeveloperRows.WorktreeRow.State) -> String {
        switch state {
        case .active: String(localized: "active")
        case .changed: String(localized: "changed")
        case .clean: String(localized: "clean")
        case .merged: String(localized: "merged")
        case .missing: String(localized: "missing")
        case .unknown: String(localized: "not read yet")
        }
    }
}

struct ContainerLine: View {
    var row: DeveloperRows.ContainerRow
    var onRestart: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(row.running ? Tokens.Palette.ok : Tokens.Palette.text3).frame(width: 7, height: 7)
            Text(row.name).font(Tokens.Typography.bodyMedium).foregroundStyle(row.running ? Tokens.Palette.text1 : Tokens.Palette.text2).lineLimit(1)
            Spacer(minLength: 6)
            if row.running {
                // One line, like every other row: the bar sits beside the figures, not under them.
                UsageBar(fraction: row.fraction ?? 0, color: Tokens.Palette.memory, height: 3).frame(width: 36)
                HStack(spacing: 3) {
                    InlineValue(shown: row.memory)
                    Text("/").foregroundStyle(Tokens.Palette.text3)
                    InlineValue(shown: row.limit, color: Tokens.Palette.text2)
                }
                .lineLimit(1).fixedSize()
                InlineValue(shown: row.cpu).frame(width: 46, alignment: .trailing)
                IconButton(symbol: "arrow.clockwise", label: String(localized: "Restart \(row.name)…"), action: onRestart)
            } else {
                Text("stopped").foregroundStyle(Tokens.Palette.text3)
                // The restart button's slot, so every row has the same height.
                Color.clear.frame(width: 28, height: 28)
            }
        }
        .font(Tokens.Typography.small)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Ports as chips; one reachable from the network is marked in `warn`.
struct PortChips: View {
    var ports: [DeveloperRows.PortChip]
    var limit = 12
    var request: ((DeveloperAction) -> Void)? = nil
    var body: some View {
        // Network-reachable ports first; at most `limit`, the rest counted.
        let ordered = ports.sorted { ($0.reachable ? 0 : 1, $0.port) < ($1.reachable ? 0 : 1, $1.port) }
        FlowRows(spacing: 6) {
            ForEach(ordered.prefix(limit)) { p in
                Chip(text: "\(p.port) \(p.process)", style: p.reachable ? .warn : .outline)
                    .help(p.reachable ? String(localized: "Reachable from the network") : String(localized: "This Mac only"))
                    .contextMenu { if let port = p.source { PortActionButtons(port: port, request: request) } }
            }
            if ordered.count > limit {
                Chip(text: "+\(ordered.count - limit)", style: .plain).help("The other ports are listed in the Developer window")
            }
        }
    }
}

/// Wraps children onto new lines.
struct FlowRows: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing; line = max(line, size.height)
        }
        return CGSize(width: width, height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += line + spacing; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; line = max(line, size.height)
        }
    }
}
