import SightglassDeveloper
import SightglassEngine
import SwiftUI

/// Worktree detail: processes, ports, containers, disk, guarded removal.
struct WorktreeDetail: View {
    var worktree: Worktree
    var agents: [AgentSession]
    var onRemove: () -> Void
    /// The override: removal although the worktree has uncommitted changes (two confirmations).
    var onRemoveDiscardingChanges: (() -> Void)? = nil
    /// The branch that may go with the worktree (`WorktreeRemoval.branchRemoved`); nil where that is not offered.
    var branchToRemove: String? = nil
    /// Asks for the removal that also deletes that branch (`git branch -d`).
    var onRemoveWithBranch: ((String) -> Void)? = nil
    /// False where the detail already sits in a container of its own (a panel), so there is one border.
    var carded = true
    /// A breakdown already measured (renders, which run no tasks).
    var breakdown: WorktreeDiskBreakdown? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(worktree.title).font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1).lineLimit(2).padding(.horizontal, 4)
            Text(DeveloperRows.shortPath(worktree.path)).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3).textSelection(.enabled)
                .padding(.horizontal, 4)
            Hairline()
            DetailFacts {
                KeyValueRow(key: String(localized: "Changed"), value: Shown.from(worktree.changedFiles) { String($0) })
                KeyValueRow(key: String(localized: "Ahead / behind"), value: Shown.from(worktree.ahead.combined(with: worktree.behind) { "↑\($0) ↓\($1)" }) { $0 })
                KeyValueRow(key: String(localized: "Merged"), value: worktree.isDefaultBranch ? Shown(text: String(localized: "default branch")) : Shown.from(worktree.merged) { $0 ? String(localized: "yes") : String(localized: "no") })
            }
            Hairline()
            SectionTitle(String(localized: "Disk"))
            WorktreeDiskRows(worktree: worktree, initial: breakdown)
            Hairline()
            SectionTitle(String(localized: "Processes"))
            if worktree.activity.processes.isEmpty { QuietNote(text: String(localized: "Nothing running here.")).padding(.horizontal, 4) }
            ProcessTreeRows(processes: worktree.activity.processes)
            if !worktree.activity.ports.isEmpty {
                SectionTitle(String(localized: "Ports"))
                PortChips(ports: worktree.activity.ports.map {
                    DeveloperRows.PortChip(id: $0.id, port: $0.port, process: $0.processName, pid: $0.pid, reachable: !$0.isLocalOnly, source: $0)
                })
            }
            if !worktree.activity.containers.isEmpty {
                SectionTitle(String(localized: "Containers"))
                ForEach(worktree.activity.containers, id: \.id) { c in
                    HStack {
                        Text(c.name)
                        Spacer()
                        Text(c.basis == "bind-mount" ? String(localized: "≈ mounts a folder") : String(localized: "compose")).foregroundStyle(Tokens.Palette.text3)
                    }
                    .font(Tokens.Typography.small).padding(.horizontal, 4)
                }
            }
            HStack(spacing: 6) {
                Button("Editor") { DeveloperOpener.run(.openInEditor(path: worktree.path)) }.help("Open in the editor")
                Button("Terminal") { DeveloperOpener.run(.openInTerminal(path: worktree.path)) }.help("Open a terminal here")
                Button("Finder") { DeveloperOpener.run(.revealInFinder(path: worktree.path)) }.help("Reveal in Finder")
            }
            .font(Tokens.Typography.small).padding(.horizontal, 4)
            let reason = removalBlocked
            Button("Remove worktree…", role: .destructive, action: onRemove)
                .disabled(reason != nil)
                .help(reason ?? String(localized: "Lists what will be removed before anything happens"))
                .padding(.horizontal, 4)
            if let reason { Text(reason).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).padding(.horizontal, 4) }
            if reason == nil, let branchToRemove, let onRemoveWithBranch {
                Button("Remove worktree and branch…", role: .destructive) { onRemoveWithBranch(branchToRemove) }
                    .font(Tokens.Typography.small).padding(.horizontal, 4)
                    .help("Runs git branch -d after the worktree is removed; git keeps a branch that is not fully merged")
            }
            if overridable, let onRemoveDiscardingChanges {
                Button("Remove with uncommitted changes…", role: .destructive, action: onRemoveDiscardingChanges)
                    .font(Tokens.Typography.small).padding(.horizontal, 4)
                    .help("Deletes the changes with the worktree; asks twice first")
            }
        }
        .detailContainer(carded)
    }

    /// Uncommitted changes are the only reason removal is blocked, so the override is offered.
    var overridable: Bool {
        guard !worktree.isMain, !worktree.isLocked, let changed = worktree.changedFiles.value, !worktree.changedFiles.isEstimated, changed > 0
        else { return false }
        return worktree.activity.processes.isEmpty && !agents.contains { $0.worktree == worktree.path }
    }

    /// Why removal is not offered, or nil when it is.
    var removalBlocked: String? {
        if worktree.isMain { return String(localized: "The main worktree holds the repository") }
        guard let changed = worktree.changedFiles.value, !worktree.changedFiles.isEstimated else { return String(localized: "Changes not read yet") }
        if changed > 0 { return String(localized: "Has uncommitted changes") }
        if !worktree.activity.processes.isEmpty || agents.contains(where: { $0.worktree == worktree.path }) { return String(localized: "Something is running in it") }
        if worktree.isLocked { return String(localized: "Locked") }
        return nil
    }
}

/// Container detail: statistics, limits, ports, mounts, stop.
struct ContainerDetail: View {
    var container: ContainerInfo
    var runtime: RuntimeState
    var onStop: () -> Void
    var request: (DeveloperAction) -> Void = { _ in }
    /// Reads the log tail; nil draws the section unavailable.
    var logs: (@Sendable () async throws -> [String])? = nil
    /// Lines already read, shown before the first read (renders, which run no tasks).
    var initialLogs: [String]? = nil
    /// Reads the processes inside the container; nil when no runtime can be asked.
    var processes: (@Sendable () async throws -> [ContainerProcess])? = nil
    /// Processes already read (renders).
    var initialProcesses: [ContainerProcess]? = nil
    /// False where the detail already sits in a container of its own (a panel), so there is one border.
    var carded = true

    var body: some View {
        let f = container.figures
        let missing = Reading<UInt64>.unavailable(container.figuresUnavailableReason ?? "")
        VStack(alignment: .leading, spacing: 10) {
            Text(container.name).font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1).padding(.horizontal, 4)
            Text(container.image ?? "").font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3).padding(.horizontal, 4)
            Hairline()
            DetailFacts {
                KeyValueRow(key: String(localized: "State"), value: Shown(text: container.statusText ?? container.state))
                KeyValueRow(key: String(localized: "CPU"), value: Shown.from(f?.cpuPercent ?? .unavailable(container.figuresUnavailableReason ?? ""), unit: "%") { Format.cpuPercent($0 / 100) },
                            note: String(localized: "of one VM CPU"))
                KeyValueRow(key: String(localized: "Memory"), value: .bytes(f?.memoryUsedBytes ?? missing))
                // Without a limit of its own, the ceiling the runtime reports is the VM's memory.
                KeyValueRow(key: container.limits?.memoryBytes == nil ? String(localized: "VM memory") : String(localized: "Limit"), value: .bytes(f?.memoryLimitBytes ?? missing))
                KeyValueRow(key: String(localized: "Net in / out"), value: Shown.from((f?.networkReceivedBytes ?? missing).combined(with: f?.networkSentBytes ?? missing) {
                    "\(Format.diskBytes($0).text) / \(Format.diskBytes($1).text)" }) { $0 })
                KeyValueRow(key: String(localized: "Disk read / write"), value: Shown.from((f?.blockReadBytes ?? missing).combined(with: f?.blockWrittenBytes ?? missing) {
                    "\(Format.diskBytes($0).text) / \(Format.diskBytes($1).text)" }) { $0 })
                KeyValueRow(key: String(localized: "Processes"), value: Shown.from(f?.pids ?? .unavailable(container.figuresUnavailableReason ?? "")) { String($0) })
                KeyValueRow(key: String(localized: "Restarts"), value: Shown.from(container.restartCount) { String($0) })
            }
            Hairline()
            DetailFacts {
                KeyValueRow(key: String(localized: "Memory limit"), value: container.limits?.memoryBytes.map { Shown.bytes(.measured($0)) } ?? Shown(text: String(localized: "none")))
                KeyValueRow(key: String(localized: "CPU limit"), value: container.limits?.cpus.map { Shown(text: Format.fixed($0, decimals: 2), unit: "CPUs") } ?? Shown(text: String(localized: "none")))
                KeyValueRow(key: String(localized: "Restart policy"), value: Shown(text: container.limits?.restartPolicy ?? "no"))
            }
            Hairline()
            if !container.ports.isEmpty {
                SectionTitle(String(localized: "Ports"))
                ForEach(container.ports, id: \.self) { Text($0.dockerText).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2).padding(.horizontal, 4) }
            }
            if !container.bindSources.isEmpty {
                SectionTitle(String(localized: "Mounts"))
                ForEach(container.bindSources, id: \.self) { Text(DeveloperRows.shortPath($0)).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2).padding(.horizontal, 4) }
            }
            HStack(spacing: 6) {
                if container.state != "running" {
                    Button("Start") { request(.startContainer(id: container.id, name: container.name, runtime: runtime.endpoint)) }
                }
                Button("Copy ID") { DeveloperOpener.run(.copyContainerID(id: container.id)) }
                Button("Logs in Terminal") { DeveloperOpener.run(.openLogs(containerID: container.id, socketPath: runtime.endpoint.socketPath)) }
                if container.state == "running" { Button("Stop…", role: .destructive, action: onStop) }
            }
            .font(Tokens.Typography.small).padding(.horizontal, 4)
            if container.state == "running" {
                ContainerProcessList(read: processes, initial: initialProcesses).id(container.id)
            }
            LogTail(read: logs, initial: initialLogs).id(container.id)
        }
        .detailContainer(carded)
    }
}

/// Key-value rows inside a detail's one card: no second border, rows at the section titles' inset.
struct DetailFacts<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The last lines a container wrote: read when shown, every 3 s while shown, at most 200 lines.
/// The processes inside a running container, as the runtime's `top` lists them: read when shown.
struct ContainerProcessList: View {
    var read: (@Sendable () async throws -> [ContainerProcess])?
    @State private var list: Reading<[ContainerProcess]>

    init(read: (@Sendable () async throws -> [ContainerProcess])?, initial: [ContainerProcess]? = nil) {
        self.read = read
        _list = State(initialValue: initial.map { .measured($0) } ?? .unavailable(String(localized: "Reading…")))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(String(localized: "Processes inside"))
            switch list {
            case .measured(let ps), .estimated(let ps):
                if ps.isEmpty { QuietNote(text: String(localized: "None listed.")) }
                ForEach(ps) { p in
                    HStack(spacing: 8) {
                        Text(p.pid).monospacedDigit().foregroundStyle(Tokens.Palette.text3).frame(width: 40, alignment: .leading)
                        Text(p.command).foregroundStyle(Tokens.Palette.text1).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(p.time ?? "").monospacedDigit().foregroundStyle(Tokens.Palette.text3)
                    }
                    .font(Tokens.Typography.small).padding(.horizontal, 4)
                    .help(p.command)
                }
            case .unavailable(let reason):
                QuietNote(text: reason)
            }
        }
        .task {
            guard let read else {
                if case .unavailable = list { list = .unavailable(String(localized: "Listed in the Developer window")) }
                return
            }
            do { list = .measured(try await read()) } catch { list = .unavailable("\(error)") }
        }
    }
}

extension View {
    /// The detail's one container: a card in the window, nothing extra inside a panel.
    @ViewBuilder func detailContainer(_ carded: Bool) -> some View {
        if carded { padding(14).card(radius: 14) } else { padding(.vertical, 4) }
    }
}

struct LogTail: View {
    @Environment(\.isSnapshot) private var snapshot
    var read: (@Sendable () async throws -> [String])?
    @State private var lines: Reading<[String]>

    init(read: (@Sendable () async throws -> [String])?, initial: [String]? = nil) {
        self.read = read
        _lines = State(initialValue: initial.map { .measured($0) } ?? .unavailable(String(localized: "Reading…")))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(String(localized: "Log"))
            switch lines {
            case .measured(let l), .estimated(let l):
                if l.isEmpty { QuietNote(text: String(localized: "No output.")) } else if snapshot {
                    // A scroll view cannot be drawn into an image; renders show the last lines as text.
                    Text(l.suffix(10).joined(separator: "\n"))
                        .font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6).background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                } else {
                    ScrollView {
                        Text(l.suffix(40).joined(separator: "\n"))
                            .font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2)
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(height: 160)
                    .padding(6).background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                }
            case .unavailable(let reason):
                QuietNote(text: reason)
            }
        }
        .task {
            guard let read else {
                if case .unavailable = lines { lines = .unavailable(String(localized: "The log is read in the Developer window")) }
                return
            }
            while !Task.isCancelled {
                do { lines = .measured(try await read()) } catch { lines = .unavailable("\(error)") }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
