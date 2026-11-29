import SightglassDeveloper
import SightglassEngine
import SwiftUI

/// Worktree detail: processes, ports, containers, disk, guarded removal.
struct WorktreeDetail: View {
    var worktree: Worktree
    var agents: [AgentSession]
    var onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(worktree.title).font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1).lineLimit(2)
            Text(DeveloperRows.shortPath(worktree.path)).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3).textSelection(.enabled)
            KeyValueCard {
                KeyValueRow(key: "Changed", value: Shown.from(worktree.changedFiles) { String($0) })
                KeyValueRow(key: "Ahead / behind", value: Shown.from(worktree.ahead.combined(with: worktree.behind) { "\($0) / \($1)" }) { $0 })
                KeyValueRow(key: "Merged", value: worktree.isDefaultBranch ? Shown(text: "default branch") : Shown.from(worktree.merged) { $0 ? "yes" : "no" })
                KeyValueRow(key: "Size", value: .bytes(worktree.size))
                KeyValueRow(key: "DerivedData", value: .bytes(worktree.derivedDataSize))
            }
            SectionTitle("Processes")
            if worktree.activity.processes.isEmpty { QuietNote(text: String(localized: "Nothing running here.")) }
            ForEach(worktree.activity.processes, id: \.pid) { p in
                HStack {
                    Text(p.name).foregroundStyle(Tokens.Palette.text1)
                    Spacer()
                    Text(p.owner ?? "").foregroundStyle(Tokens.Palette.text3)
                    Text(String(p.pid)).monospacedDigit().foregroundStyle(Tokens.Palette.text3)
                }
                .font(Tokens.Typography.small).padding(.horizontal, 4)
            }
            if !worktree.activity.ports.isEmpty {
                SectionTitle("Ports")
                PortChips(ports: worktree.activity.ports.map {
                    DeveloperRows.PortChip(id: $0.id, port: $0.port, process: $0.processName, pid: $0.pid, reachable: !$0.isLocalOnly)
                })
            }
            if !worktree.activity.containers.isEmpty {
                SectionTitle("Containers")
                ForEach(worktree.activity.containers, id: \.id) { c in
                    HStack {
                        Text(c.name)
                        Spacer()
                        Text(c.basis == "bind-mount" ? "≈ mounts a folder" : "compose").foregroundStyle(Tokens.Palette.text3)
                    }
                    .font(Tokens.Typography.small).padding(.horizontal, 4)
                }
            }
            HStack(spacing: 6) {
                Button("Editor") { DeveloperOpener.run(.openInEditor(path: worktree.path)) }.help("Open in the editor")
                Button("Terminal") { DeveloperOpener.run(.openInTerminal(path: worktree.path)) }.help("Open a terminal here")
                Button("Finder") { DeveloperOpener.run(.revealInFinder(path: worktree.path)) }.help("Reveal in Finder")
            }
            .font(Tokens.Typography.small)
            let reason = removalBlocked
            Button("Remove worktree…", role: .destructive, action: onRemove)
                .disabled(reason != nil)
                .help(reason ?? "Lists what will be removed before anything happens")
            if let reason { Text(reason).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3) }
        }
        .padding(14).card(radius: 14)
    }

    /// Why removal is not offered, or nil when it is.
    var removalBlocked: String? {
        if worktree.isMain { return "The main worktree holds the repository" }
        guard let changed = worktree.changedFiles.value, !worktree.changedFiles.isEstimated else { return "Changes not read yet" }
        if changed > 0 { return "Has uncommitted changes" }
        if !worktree.activity.processes.isEmpty || agents.contains(where: { $0.worktree == worktree.path }) { return "Something is running in it" }
        if worktree.isLocked { return "Locked" }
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

    var body: some View {
        let f = container.figures
        let missing = Reading<UInt64>.unavailable(container.figuresUnavailableReason ?? "")
        VStack(alignment: .leading, spacing: 10) {
            Text(container.name).font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1)
            Text(container.image ?? "").font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3)
            KeyValueCard {
                KeyValueRow(key: "State", value: Shown(text: container.statusText ?? container.state))
                KeyValueRow(key: "CPU", value: Shown.from(f?.cpuPercent ?? .unavailable(container.figuresUnavailableReason ?? ""), unit: "%") { Format.fixed($0, decimals: 2) },
                            note: "of one VM CPU")
                KeyValueRow(key: "Memory", value: .bytes(f?.memoryUsedBytes ?? missing))
                KeyValueRow(key: "Limit", value: .bytes(f?.memoryLimitBytes ?? missing))
                KeyValueRow(key: "Net in / out", value: Shown.from((f?.networkReceivedBytes ?? missing).combined(with: f?.networkSentBytes ?? missing) {
                    "\(Format.diskBytes($0).text) / \(Format.diskBytes($1).text)" }) { $0 })
                KeyValueRow(key: "Disk read / write", value: Shown.from((f?.blockReadBytes ?? missing).combined(with: f?.blockWrittenBytes ?? missing) {
                    "\(Format.diskBytes($0).text) / \(Format.diskBytes($1).text)" }) { $0 })
                KeyValueRow(key: "Processes", value: Shown.from(f?.pids ?? .unavailable(container.figuresUnavailableReason ?? "")) { String($0) })
                KeyValueRow(key: "Restarts", value: Shown.from(container.restartCount) { String($0) })
            }
            KeyValueCard {
                KeyValueRow(key: "Memory limit", value: container.limits?.memoryBytes.map { Shown.bytes(.measured($0)) } ?? Shown(text: "none"))
                KeyValueRow(key: "CPU limit", value: container.limits?.cpus.map { Shown(text: Format.fixed($0, decimals: 2), unit: "CPUs") } ?? Shown(text: "none"))
                KeyValueRow(key: "Restart policy", value: Shown(text: container.limits?.restartPolicy ?? "no"))
            }
            if !container.ports.isEmpty {
                SectionTitle("Ports")
                ForEach(container.ports, id: \.self) { Text($0.dockerText).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2) }
            }
            if !container.bindSources.isEmpty {
                SectionTitle("Mounts")
                ForEach(container.bindSources, id: \.self) { Text(DeveloperRows.shortPath($0)).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2) }
            }
            HStack(spacing: 6) {
                if container.state != "running" {
                    Button("Start") { request(.startContainer(id: container.id, name: container.name, runtime: runtime.endpoint)) }
                }
                Button("Copy ID") { DeveloperOpener.run(.copyContainerID(id: container.id)) }
                Button("Logs in Terminal") { DeveloperOpener.run(.openLogs(containerID: container.id, socketPath: runtime.endpoint.socketPath)) }
                if container.state == "running" { Button("Stop…", role: .destructive, action: onStop) }
            }
            .font(Tokens.Typography.small)
            LogTail(read: logs).id(container.id)
        }
        .padding(14).card(radius: 14)
    }
}

/// The last lines a container wrote: read when shown, every 3 s while shown, at most 200 lines.
struct LogTail: View {
    var read: (@Sendable () async throws -> [String])?
    @State private var lines: Reading<[String]> = .unavailable("Reading…")

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Log")
            switch lines {
            case .measured(let l), .estimated(let l):
                if l.isEmpty { QuietNote(text: String(localized: "No output.")) } else {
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
            guard let read else { lines = .unavailable("No runtime to read from"); return }
            while !Task.isCancelled {
                do { lines = .measured(try await read()) } catch { lines = .unavailable("\(error)") }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
