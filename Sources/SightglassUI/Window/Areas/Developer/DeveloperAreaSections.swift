import SightglassDeveloper
import SightglassEngine
import SwiftUI

/// A table header row in `text3`, 11 pt (DESIGN 9).
struct TableHeader: View {
    var columns: [(String, CGFloat?, Alignment)]
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, c in
                Text(c.0).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.text3)
                    .frame(width: c.1, alignment: c.2).frame(maxWidth: c.1 == nil ? .infinity : nil, alignment: c.2)
            }
        }
        .padding(.horizontal, 10)
    }
}

/// An empty list's line: what is looked for.
struct EmptyLine: View {
    var text: String
    var body: some View { QuietNote(text: text).padding(.vertical, 6) }
}

struct WorktreesTable: View {
    var worktrees: [Worktree]
    @Binding var selection: DeveloperSelection?
    /// Running agent sessions: a worktree with one is in use and is not offered for removal.
    var agents: [AgentSession] = []
    /// Each repository's main worktree branch (`WorktreeRemoval.mainBranches`), which is never deleted.
    var mainBranches: [String: String] = [:]
    /// A clean, idle worktree whose last commit is older than this is marked stale (Settings › Developer).
    var staleAge: TimeInterval = DeveloperSettings().staleWorktreeAge
    /// Asks for an action from a row's menu (confirmed before it runs); nil leaves Remove out of the menu.
    var request: ((DeveloperAction) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: DeveloperSection.worktrees.title) { SectionCount(shown: worktrees.count, total: worktrees.count) }
            if worktrees.isEmpty { EmptyLine(text: String(localized: "No worktrees. Add a folder in Settings.")) } else {
                // DerivedData is a column only when most worktrees have it; otherwise it is in the detail.
                let derived = WorktreesTable.showsDerived(worktrees)
                TableHeader(columns: Self.columns(derived: derived))
                VStack(spacing: 0) {
                    ForEach(worktrees) { w in
                        let selected = selection == .worktree(w.path)
                        let busy = !w.activity.processes.isEmpty || agents.contains { $0.worktree == w.path }
                        let stale = DeveloperRows.isStale(w, busy: busy, now: DeveloperRows.now(), after: staleAge)
                        // A second click on the selected row closes the detail.
                        Button { selection = selected ? nil : .worktree(w.path) } label: {
                            HStack(spacing: 10) {
                                // One line: Changed and ↑ ↓ have their own columns.
                                HStack(spacing: 6) {
                                    Text(w.title).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                                        .truncationMode(.middle)
                                    if stale { Chip(text: String(localized: "stale"), style: .warn, height: 16) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                InlineValue(shown: Shown.from(w.changedFiles) { String($0) }).frame(width: 64, alignment: .trailing)
                                // An unread count is a dash that says why; level with the upstream reads "↑0 ↓0".
                                InlineValue(shown: DeveloperRows.sync(w) ?? Shown(text: aheadBehind(w)), color: Tokens.Palette.text2)
                                    .frame(width: 64, alignment: .trailing)
                                InlineValue(shown: Shown.from(w.lastCommit) { Format.duration(seconds: max(0, DeveloperRows.now().timeIntervalSince($0))) })
                                    .frame(width: 84, alignment: .trailing)
                                InlineValue(shown: .diskBytes(w.size)).frame(width: 70, alignment: .trailing)
                                if derived {
                                    InlineValue(shown: w.derivedData.isEmpty ? Shown(text: "") : .diskBytes(w.derivedDataSize)).frame(width: 70, alignment: .trailing)
                                }
                                Text(String(w.activity.processes.count)).foregroundStyle(Tokens.Palette.text2).frame(width: 44, alignment: .trailing)
                            }
                            .font(Tokens.Typography.small).monospacedDigit()
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(selected ? Tokens.Palette.accent.opacity(0.14) : .clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            WorktreeOpenButtons(path: w.path)
                            if let request {
                                let removal = WorktreeRemoval.of(w, busy: busy)
                                WorktreeRemoveButtons(path: w.path, branch: w.branch, repositoryRoot: w.repositoryRoot, removal: removal,
                                                      branchToRemove: WorktreeRemoval.branchRemoved(with: w, removal: removal, mainBranch: mainBranches[w.repositoryRoot]),
                                                      request: request)
                            }
                        }
                        Hairline()
                    }
                }
                .card(radius: 12)
            }
        }
    }

    /// True when at least half the worktrees have DerivedData.
    static func showsDerived(_ worktrees: [Worktree]) -> Bool {
        !worktrees.isEmpty && worktrees.filter { !$0.derivedData.isEmpty }.count * 2 >= worktrees.count
    }

    /// The table's columns; DerivedData has one only when enough worktrees have a folder there.
    static func columns(derived: Bool) -> [(String, CGFloat?, Alignment)] {
        var columns: [(String, CGFloat?, Alignment)] = [
            (String(localized: "WORKTREE"), nil, .leading), (String(localized: "CHANGED"), 64, .trailing), ("↑ ↓", 64, .trailing),
            (String(localized: "LAST COMMIT"), 84, .trailing), (String(localized: "SIZE"), 70, .trailing),
        ]
        if derived { columns.append((String(localized: "DERIVED"), 70, .trailing)) }
        columns.append((String(localized: "PROCS"), 44, .trailing))
        return columns
    }

    static func aheadBehind(_ w: Worktree) -> String {
        guard let a = w.ahead.value, let b = w.behind.value else { return "—" }
        return "↑\(a) ↓\(b)"
    }

    private func aheadBehind(_ w: Worktree) -> String { Self.aheadBehind(w) }
}

struct AgentCards: View {
    var agents: [AgentSession]
    /// Each session's state in words with the time in it (`DeveloperAreaRows.agentStates`).
    var states: [String: DeveloperRows.AgentState] = [:]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: String(localized: "Agent sessions")) { SectionCount(shown: agents.count, total: agents.count) }
            if agents.isEmpty { EmptyLine(text: String(localized: "No coding agents running.")) } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], spacing: 10) {
                    ForEach(agents) { a in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(a.tool).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                                Spacer()
                                if let state = a.activity.value {
                                    if states[a.id]?.needsAttention == true { AgentAttentionMark() }
                                    Chip(text: states[a.id]?.text ?? (state == .waiting ? String(localized: "waiting") : String(localized: "working")),
                                         style: state == .waiting ? .warn : .plain)
                                        .help("Inferred: \(a.activityBasis)")
                                }
                            }
                            Text(DeveloperRows.shortPath(a.worktree ?? a.workingDirectory)).font(Tokens.Typography.small)
                                .foregroundStyle(Tokens.Palette.text3).lineLimit(1).truncationMode(.head)
                            HStack(spacing: 12) {
                                Metric(label: String(localized: "CPU"), shown: Shown.from(a.cpu, unit: "%") { Format.cpuPercent($0) })
                                Metric(label: String(localized: "Memory"), shown: .bytes(.measured(a.memoryBytes)))
                                Metric(label: String(localized: "Energy"), shown: .watts(a.energyWatts))
                                Metric(label: String(localized: "Up"), shown: Shown(text: Format.duration(seconds: a.elapsedSeconds)))
                                Metric(label: String(localized: "Procs"), shown: Shown(text: String(a.processCount)))
                            }
                        }
                        .padding(12).card(radius: 12)
                    }
                }
            }
        }
    }
}

/// A small label over a value.
struct Metric: View {
    var label: String
    var shown: Shown
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.text3)
            InlineValue(shown: shown).font(Tokens.Typography.smallSemibold)
        }
        .lineLimit(1).fixedSize()
    }
}

struct ContainersTable: View {
    var groups: [ContainerGroup]
    var runtimes: [RuntimeState]
    @Binding var selection: DeveloperSelection?
    var onRestart: (ContainerInfo, ContainerRuntimeEndpoint) -> Void
    var request: (DeveloperAction) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: String(localized: "Containers")) {
                HStack(spacing: 10) {
                    ForEach(runtimes, id: \.endpoint) { r in
                        if let cost = r.hostCost {
                            Text("\(r.name) on the Mac: \(Shown.from(cost.cpu, unit: "%") { Format.cpuPercent($0) }.inline) · \(Shown.bytes(.measured(cost.memoryBytes)).inline)")
                                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                        }
                    }
                }
            }
            if groups.isEmpty {
                EmptyLine(text: runtimes.isEmpty ? String(localized: "No container runtime found.") : runtimes.compactMap(\.error).first ?? String(localized: "No containers."))
            }
            ForEach(groups) { g in
                Text(g.title).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.text2).padding(.horizontal, 4).padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(g.containers) { c in
                        let runtime = runtimes.first { $0.containers.contains { $0.id == c.id } }
                        HStack(spacing: 10) {
                            Circle().fill(c.state == "running" ? Tokens.Palette.ok : Tokens.Palette.text3).frame(width: 7, height: 7)
                            // One line: the ports cell beside it keeps its width, so a long name shortens instead of wrapping.
                            Text(c.name).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1).lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            InlineValue(shown: Shown.from(c.figures?.cpuPercent ?? .unavailable(c.figuresUnavailableReason ?? ""), unit: "%") { Format.fixed($0, decimals: 1) })
                                .frame(width: 54, alignment: .trailing)
                            InlineValue(shown: .bytes(c.figures?.memoryUsedBytes ?? .unavailable(c.figuresUnavailableReason ?? ""))).frame(width: 70, alignment: .trailing)
                            Text(ContainersTable.portsText(c)).foregroundStyle(Tokens.Palette.text2).lineLimit(1).fixedSize().frame(minWidth: 110, alignment: .trailing)
                                .help(c.ports.map(\.dockerText).joined(separator: "\n"))
                            let health = ContainersTable.health(c)
                            Text(health ?? "").foregroundStyle(health == "unhealthy" ? Tokens.Palette.crit : Tokens.Palette.text3).frame(width: 64, alignment: .trailing)
                            if c.state == "running", let runtime {
                                IconButton(symbol: "arrow.clockwise", label: String(localized: "Restart \(c.name)…")) { onRestart(c, runtime.endpoint) }
                            } else { Color.clear.frame(width: 28, height: 28) }
                        }
                        .font(Tokens.Typography.small).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(selection == .container(c.id) ? Tokens.Palette.accent.opacity(0.14) : .clear)
                        .contentShape(Rectangle())
                        .onTapGesture { selection = selection == .container(c.id) ? nil : .container(c.id) }
                        // Tab reaches the row; Return or Space opens its detail, as a click does.
                        .focusRing { selection = selection == .container(c.id) ? nil : .container(c.id) }
                        .contextMenu {
                            if let runtime { ContainerActionButtons(id: c.id, name: c.name, running: c.state == "running", runtime: runtime.endpoint, request: request) }
                        }
                        Hairline()
                    }
                }
                .card(radius: 12)
            }
        }
    }
}

extension ContainersTable {
    /// Health is a running container's: a stopped one keeps its last health check, which no longer applies.
    static func health(_ c: ContainerInfo) -> String? { c.state == "running" ? c.health : nil }

    /// The host ports, at most two and a count; the full list is in the cell's help.
    static func portsText(_ c: ContainerInfo) -> String {
        let ports = c.ports.map { String($0.hostPort) }
        return ports.count <= 2 ? ports.joined(separator: ", ") : ports.prefix(2).joined(separator: ", ") + " +\(ports.count - 2)"
    }
}

/// The current Kubernetes context through `kubectl`: namespaces and pods with state, and CPU and
/// memory when the metrics API answers. Absent when `kubectl` is not installed.
struct KubernetesSection: View {
    /// What `kubectl` said; nil when it is not installed or has no context.
    var state: KubernetesState?

    /// Exactly one of these is shown: the local cluster's pods, the one-line reason a context is
    /// not read, or nothing.
    enum Display: Equatable {
        case hidden
        case notRead(context: String, reason: String)
        case pods(context: String, namespaces: Int, pods: [KubernetesPod])
    }

    static func display(_ state: KubernetesState?) -> Display {
        guard let state else { return .hidden }
        if let reason = state.unreadReason { return .notRead(context: state.context, reason: reason) }
        return .pods(context: state.context, namespaces: state.namespaces.count, pods: state.pods)
    }

    var body: some View {
        switch Self.display(state) {
        case .hidden:
            EmptyView()
        case .notRead(let context, let reason):
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: String(localized: "Kubernetes")) {
                    Text(context).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
                EmptyLine(text: reason)
            }
        case .pods(let context, let namespaces, let pods):
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: String(localized: "Kubernetes")) {
                    Text("\(context) · \(namespaces) namespaces").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
                if pods.isEmpty { EmptyLine(text: String(localized: "No pods.")) } else { table(pods) }
            }
        }
    }

    static func podColumns() -> [(String, CGFloat?, Alignment)] {
        [(String(localized: "POD"), nil, .leading), (String(localized: "NAMESPACE"), 100, .leading), (String(localized: "STATE"), 130, .leading),
         (String(localized: "READY"), 50, .trailing), (String(localized: "RESTARTS"), 70, .trailing), (String(localized: "CPU"), 60, .trailing),
         (String(localized: "MEMORY"), 70, .trailing)]
    }

    private func table(_ pods: [KubernetesPod]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TableHeader(columns: Self.podColumns())
            VStack(spacing: 0) {
                ForEach(pods) { p in
                    HStack(spacing: 10) {
                        Text(p.name).font(Tokens.Typography.bodyMedium).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        Text(p.namespace).foregroundStyle(Tokens.Palette.text2).lineLimit(1).frame(width: 100, alignment: .leading)
                        Text(p.state).foregroundStyle(["Running", "Succeeded", "Completed"].contains(p.state) ? Tokens.Palette.text2 : Tokens.Palette.crit)
                            .lineLimit(1).frame(width: 130, alignment: .leading)
                        Text(p.ready).frame(width: 50, alignment: .trailing)
                        Text(String(p.restarts)).foregroundStyle(p.restarts > 0 ? Tokens.Palette.warn : Tokens.Palette.text2).frame(width: 70, alignment: .trailing)
                        InlineValue(shown: Shown.from(p.cpu, unit: "%") { Format.cpuPercent($0) }).frame(width: 60, alignment: .trailing)
                        InlineValue(shown: .bytes(p.memoryBytes)).frame(width: 70, alignment: .trailing)
                    }
                    .font(Tokens.Typography.small).monospacedDigit()
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    Hairline()
                }
            }
            .card(radius: 12)
        }
    }
}

struct PortsTable: View {
    var ports: [ListeningPort]
    var onQuit: (ListeningPort) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: DeveloperSection.ports.title) { SectionCount(shown: ports.count, total: ports.count) }
            if ports.isEmpty { EmptyLine(text: String(localized: "No listening ports visible. Other users' ports need elevated access.")) } else {
                VStack(spacing: 0) {
                    ForEach(ports) { p in
                        HStack(spacing: 10) {
                            Text(String(p.port)).font(Tokens.Typography.bodyMedium).monospacedDigit().frame(width: 56, alignment: .leading)
                            Text(p.processName).foregroundStyle(Tokens.Palette.text1).lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(p.addresses.joined(separator: ", ")).foregroundStyle(Tokens.Palette.text3).lineLimit(1).truncationMode(.middle)
                                .frame(width: 140, alignment: .trailing)
                                .help(p.addresses.joined(separator: "\n"))
                            Chip(text: p.isLocalOnly ? String(localized: "this Mac") : String(localized: "network"), style: p.isLocalOnly ? .outline : .warn)
                            IconButton(symbol: "safari", label: String(localized: "Open \(DeveloperOpener.url(for: p).absoluteString) in the browser")) { DeveloperOpener.run(.openInBrowser(port: p)) }
                            IconButton(symbol: "doc.on.doc", label: String(localized: "Copy \(DeveloperOpener.url(for: p).absoluteString)")) { DeveloperOpener.run(.copyURL(port: p)) }
                            IconButton(symbol: "xmark.circle", label: String(localized: "Quit \(p.processName)…")) { onQuit(p) }
                        }
                        .font(Tokens.Typography.small)
                        // The same height as a container row, which holds the same icon button.
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        Hairline()
                    }
                }
                .card(radius: 12)
            }
        }
    }
}

struct WorkUnitsSection: View {
    var running: [WorkUnit]
    var receipts: [Receipt]
    /// The finished units behind `receipts`, newest first; with an app model their receipts show the
    /// figures recorded in history (core time, memory, energy, bytes), as the panel's Recent work does.
    var finished: [WorkUnit] = []
    var appModel: AppModel? = nil
    /// The finished units as the recent list shows them, newest first: outcome, duration, and
    /// the comparison with the run of the same command before.
    var recent: [WorkUnitRow] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(String(localized: "Builds, tests and installs"))
            ForEach(running) { u in
                HStack {
                    PulseDot(color: Tokens.Palette.accent)
                    Text(u.label).font(Tokens.Typography.bodyMedium).lineLimit(1).truncationMode(.middle)
                    Text(DeveloperRows.folderName(u.worktree ?? u.workingDirectory)).foregroundStyle(Tokens.Palette.text3).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(Format.duration(seconds: u.duration())).monospacedDigit().foregroundStyle(Tokens.Palette.text2)
                }
                .font(Tokens.Typography.small).padding(.horizontal, 10)
            }
            if running.isEmpty && receipts.isEmpty { EmptyLine(text: String(localized: "No builds, tests or installs since this view opened.")) }
            if !recent.isEmpty {
                VStack(spacing: 0) {
                    ForEach(recent) { WorkUnitLine(row: $0).padding(.horizontal, 6) }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 10)], spacing: 10) {
                if let appModel {
                    ForEach(recordedUnits) { RecordedReceiptCard(unit: $0, model: appModel) }
                } else {
                    ForEach(receipts) { ReceiptCard(receipt: $0) }
                }
            }
        }
    }
}

extension WorkUnitsSection {
    /// Each finished unit with the previous similar run (same kind, worktree and command shape, or tool).
    var recordedUnits: [ReceiptUnit] {
        finished.compactMap { unit in
            ReceiptUnit(unit, previous: WorkUnitHistory.previous(similarTo: unit, in: finished)?.unit)
        }
    }
}

/// A receipt read from recorded history; its model is kept for the card's life.
struct RecordedReceiptCard: View {
    let unit: ReceiptUnit
    @State private var receipt: ReceiptModel
    init(unit: ReceiptUnit, model: AppModel) {
        self.unit = unit
        _receipt = State(initialValue: ReceiptModel.recorded(unit, model: model))
    }
    var body: some View { ReceiptView(unit: unit, model: receipt, style: .card) }
}

struct ReceiptCard: View {
    var receipt: Receipt
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(receipt.label).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                if receipt.failed { Chip(text: String(localized: "failed"), style: .crit) }
                Spacer()
                Text(receipt.place).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                GridRow { Text("").gridColumnAlignment(.leading); Text("This run"); Text("Previous") }
                    .font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.text3)
                row(String(localized: "Duration"), receipt.duration, receipt.previousDuration)
                row(String(localized: "Core-time"), receipt.coreTime, nil)
                row(String(localized: "Peak memory"), receipt.peakMemory, nil)
                row(String(localized: "Energy"), receipt.energy, nil)
                row(String(localized: "Written"), receipt.bytes, nil)
                row(String(localized: "Processes"), Shown(text: String(receipt.processes)), nil)
            }
            .font(Tokens.Typography.small)
        }
        .padding(12).card(radius: 12)
    }

    private func row(_ label: String, _ now: Shown, _ before: Shown?) -> some View {
        GridRow {
            Text(label).foregroundStyle(Tokens.Palette.text2)
            InlineValue(shown: now)
            InlineValue(shown: before ?? .dash(receipt.previousDuration == nil ? String(localized: "No earlier similar run") : Receipt.needsHistory), color: Tokens.Palette.text2)
        }
    }
}

/// Container images, volumes and build caches per runtime, as the runtime reports them (`/system/df`).
struct RuntimeDiskSection: View {
    var rows: [RuntimeDiskRow]
    var loaded: Bool
    /// The last prune's command and output.
    var output: [String] = []
    var running = false
    /// Asks for a prune (it is confirmed first); nil offers none.
    var prune: ((PruneKind, ContainerRuntimeEndpoint, String?) -> Void)? = nil

    /// The table's columns; the last one holds the Clean buttons when a prune is offered.
    static func columns(offered: Bool) -> [(String, CGFloat?, Alignment)] {
        var columns: [(String, CGFloat?, Alignment)] = [
            ("", nil, .leading), (String(localized: "ITEMS"), 60, .trailing), (String(localized: "IN USE"), 60, .trailing),
            (String(localized: "SIZE"), 90, .trailing), (String(localized: "RECLAIMABLE"), 100, .trailing),
        ]
        if offered { columns.append(("", 64, .trailing)) }
        return columns
    }

    /// The docker command line, when installed; prunes run through it.
    static func docker(exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        DeveloperOpener.dockerPaths.first(where: exists)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(String(localized: "Runtime disk"))
            if !loaded && rows.isEmpty { EmptyLine(text: String(localized: "Reading images, volumes and build cache…")) }
            else if rows.isEmpty { EmptyLine(text: String(localized: "No container runtime found.")) }
            ForEach(rows) { row in
                Text(row.runtime.kind.displayName).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.text2).padding(.horizontal, 4)
                if let disk = row.disk.value {
                    let offered = prune != nil && row.runtime.kind != .appleContainer
                    TableHeader(columns: Self.columns(offered: offered))
                    VStack(spacing: 0) {
                        ForEach(disk.categories, id: \.name) { c in
                            HStack(spacing: 10) {
                                Text(c.name).frame(maxWidth: .infinity, alignment: .leading)
                                Text(String(c.count)).frame(width: 60, alignment: .trailing)
                                Text(String(c.active)).foregroundStyle(Tokens.Palette.text2).frame(width: 60, alignment: .trailing)
                                InlineValue(shown: Shown.from(c.size) { Format.diskBytes($0).text }).frame(width: 90, alignment: .trailing)
                                InlineValue(shown: Shown.from(c.reclaimable) { Format.diskBytes($0).text }).frame(width: 100, alignment: .trailing)
                                if offered {
                                    let kind = PruneKind.allCases.first { $0.title == c.name }
                                    let free = c.reclaimable.value ?? 0
                                    Button("Clean…") { if let kind { prune?(kind, row.runtime, Format.diskBytes(free).text) } }
                                        .buttonStyle(.plain).foregroundStyle(Tokens.Palette.accentText)
                                        .disabled(kind == nil || free == 0 || running || Self.docker() == nil)
                                        .opacity(kind == nil || free == 0 ? 0.35 : 1)
                                        .help(Self.docker() == nil ? String(localized: "The docker command line is not installed") : String(localized: "Shows the exact prune command first"))
                                        .frame(width: 64, alignment: .trailing)
                                }
                            }
                            .font(Tokens.Typography.small).monospacedDigit().padding(.horizontal, 10).padding(.vertical, 4)
                            Hairline()
                        }
                        HStack {
                            Text("Reclaimable").font(Tokens.Typography.smallSemibold)
                            Spacer()
                            InlineValue(shown: Shown.from(disk.reclaimable) { Format.diskBytes($0).text }).font(Tokens.Typography.smallSemibold)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                    }
                    .card(radius: 12)
                } else {
                    InlineValue(shown: .dash(row.disk.reason ?? "")).padding(.horizontal, 4)
                }
            }
            if !output.isEmpty {
                // The prune's own output, line by line as it runs: nothing happens out of sight.
                Text(output.suffix(60).joined(separator: "\n"))
                    .font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8).background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
            }
        }
    }
}
