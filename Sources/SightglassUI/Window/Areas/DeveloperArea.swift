import SightglassDeveloper
import SightglassEngine
import SwiftUI

/// Developer area (DESIGN 8.2): worktrees, agent sessions, containers by Compose project with
/// the runtime's host cost, listening ports, and work units with receipts.
struct DeveloperArea: View {
    var model: AppModel
    @State private var vm: DeveloperViewModel
    @Environment(\.isSnapshot) private var isSnapshot

    init(model: AppModel, feed: (any DeveloperFeed)? = nil) {
        self.model = model
        _vm = State(initialValue: DeveloperViewModel.make(model: model, feed: feed))
    }

    var body: some View {
        // The window pads its content already.
        DeveloperAreaContent(vm: vm, appModel: model, padded: false)
            .onChange(of: model.settings.developer, initial: true) { _, settings in vm.settings = settings }
            .onAppear {
                // A render's fixed data never updates; it is not stale for that.
                vm.watchesForStale = !isSnapshot
                vm.activate()
            }
            .onDisappear { vm.deactivate() }
    }
}

/// What is selected for the detail beside the tables.
enum DeveloperSelection: Hashable {
    case worktree(String)
    case container(String)
}

struct DeveloperAreaContent: View {
    @Bindable var vm: DeveloperViewModel
    /// The app's model, for receipts with recorded figures; nil in previews and tests.
    var appModel: AppModel? = nil
    /// The margin of a view drawn on its own (a render); false inside the window, which pads its content.
    var padded = true
    @State var selection: DeveloperSelection?
    @State private var diskLoaded = false

    var body: some View {
        let rows = DeveloperAreaRows(update: vm.update, finished: vm.finishedUnits, query: vm.query, settings: vm.settings, clock: vm.agentClock)
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                SearchField(text: $vm.query).frame(maxWidth: 280)
                Spacer()
                if case .stale(let since) = vm.phase { Chip(text: String(localized: "stale since \(since.formatted(date: .omitted, time: .shortened))"), style: .warn) }
            }
            if let confirmation = vm.pendingConfirmation {
                ConfirmationCard(confirmation: confirmation, onCancel: { vm.cancelPending() }, onConfirm: { Task { await vm.confirm() } },
                                 option: vm.pendingBranchOption)
                    .frame(maxWidth: 520)
            }
            if let error = vm.lastError { ActionResultLine(text: error).frame(maxWidth: 520, alignment: .leading) }
            switch vm.phase {
            case .loading: QuietNote(text: String(localized: "Reading worktrees, agents and containers…"))
            case .unavailable(let reason): QuietNote(text: reason)
            case .ready, .stale:
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 18) {
                        WorktreesTable(worktrees: rows.worktrees, selection: $selection, agents: rows.agents, mainBranches: rows.mainBranches,
                                       staleAge: vm.settings.staleWorktreeAge) { vm.pending = $0 }
                        AgentCards(agents: rows.agents, states: rows.agentStates)
                        ContainersTable(groups: rows.groups, runtimes: rows.runtimes, selection: $selection) { c, runtime in
                            vm.pending = .restartContainer(id: c.id, name: c.name, runtime: runtime)
                        } request: { a in Task { await vm.request(a) } }
                        KubernetesSection(state: vm.kubernetes)
                        PortsTable(ports: rows.ports) { p in vm.pending = .quitProcess(pid: p.pid, name: p.processName, port: p.port) }
                        RuntimeDiskSection(rows: vm.disk, loaded: Self.diskRead(read: diskLoaded, hasSnapshot: vm.update != nil, runtimes: rows.runtimes.count), output: vm.pruneOutput, running: vm.pruneRunning) { kind, runtime, reclaimable in
                            guard let docker = RuntimeDiskSection.docker() else { return }
                            vm.pending = .prune(kind: kind, runtime: runtime, command: PruneCommand.make(kind, socketPath: runtime.socketPath, docker: docker),
                                                reclaimable: reclaimable)
                        }
                        WorkUnitsSection(running: rows.running, receipts: rows.receipts,
                                         finished: vm.finishedUnits.filter { u in rows.receipts.contains { $0.id == u.id } }, appModel: appModel,
                                         recent: vm.workUnitRows)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    // The detail opens only for a selection; until then the tables use the whole width.
                    if selection != nil { detail(rows).frame(width: 320) }
                }
                .opacity({ if case .stale = vm.phase { 0.55 } else { 1 } }())
            }
        }
        .padding(padded ? Tokens.Space.windowPad : 0)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        // A selection whose row is gone is dropped, so its detail does not come back with the row.
        .onChange(of: rows.kept(selection)) { _, kept in
            if kept != selection { selection = kept }
        }
        // Runtime disk use: once the runtimes are known, then every minute while the area is open.
        .task(id: rows.runtimes.map(\.endpoint.resolvedPath)) {
            while !Task.isCancelled {
                await vm.refreshDisk()
                await vm.refreshKubernetes()
                diskLoaded = vm.update != nil
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Whether the runtime disk section has its answer. The read above runs when the area
    /// opens, usually before the first snapshot, and again only when the runtimes change: with
    /// no runtime that never happens, so a snapshot without one is the answer by itself and the
    /// section does not wait a minute on "Reading…".
    static func diskRead(read: Bool, hasSnapshot: Bool, runtimes: Int) -> Bool {
        read || (hasSnapshot && runtimes == 0)
    }

    @ViewBuilder private func detail(_ rows: DeveloperAreaRows) -> some View {
        switch selection {
        case .worktree(let path):
            if let w = rows.worktrees.first(where: { $0.path == path }) {
                let busy = !w.activity.processes.isEmpty || rows.agents.contains { $0.worktree == w.path }
                let removal = WorktreeRemoval.of(w, busy: busy)
                let branch = WorktreeRemoval.branchRemoved(with: w, removal: removal, mainBranch: rows.mainBranches[w.repositoryRoot])
                // The action follows the decision: a worktree whose folder is gone has only git's record removed.
                WorktreeDetail(worktree: w, agents: rows.agents,
                               onRemove: { vm.pending = removal.action(path: w.path, branch: w.branch, repositoryRoot: w.repositoryRoot) },
                               onRemoveDiscardingChanges: { vm.pending = .removeWorktreeDiscardingChanges(path: w.path, branch: w.branch,
                                                                                                         changedFiles: w.changedFiles.value ?? 0) },
                               branchToRemove: branch,
                               onRemoveWithBranch: { branch in
                                   vm.pending = .removeWorktreeAndBranch(path: w.path, branch: branch, repositoryRoot: w.repositoryRoot)
                               })
            }
        case .container(let id):
            if let c = rows.groups.flatMap(\.containers).first(where: { $0.id == id }),
               let runtime = rows.runtimes.first(where: { $0.containers.contains { $0.id == id } }) {
                ContainerDetail(container: c, runtime: runtime, onStop: { vm.pending = .stopContainer(id: c.id, name: c.name, runtime: runtime.endpoint) },
                                request: { a in Task { await vm.request(a) } },
                                logs: { [feed = vm.feed] in try await feed.logTail(containerID: c.id, runtime: runtime.endpoint) },
                                processes: { [feed = vm.feed] in try await feed.containerProcesses(containerID: c.id, runtime: runtime.endpoint) })
            }
        case nil:
            EmptyView()
        }
    }
}
