import SightglassDeveloper
import SwiftUI

/// What a destructive action will do, listed before it runs. Every remove, stop, restart,
/// quit and clean in the developer and packages views goes through this one component.
struct Confirmation: Equatable {
    var title: String
    /// Exactly what will happen: the command, or each path with its size.
    var lines: [String]
    /// A total, when the action frees space ("Frees 1.2 GB").
    var total: String?
    /// The button's label, ending with the verb ("Remove", "Restart").
    var verb: String
    /// Shown above the button when the action cannot be undone.
    var irreversible: Bool

    /// The exact request: the Docker API call, or Apple's command (restart there is stop, then start).
    static func request(_ verb: String, id: String, runtime: ContainerRuntimeEndpoint) -> [String] {
        if runtime.kind == .appleContainer {
            let commands = verb == "restart" ? ["\(runtime.socketPath) stop \(id)", "\(runtime.socketPath) start \(id)"]
                : ["\(runtime.socketPath) \(verb) \(id)"]
            return commands + [String(localized: "on \(runtime.kind.displayName)")]
        }
        return ["POST /containers/\(String(id.prefix(12)))/\(verb)", String(localized: "on \(runtime.kind.displayName)")]
    }

    /// The confirmation for a developer action.
    static func of(_ action: DeveloperAction) -> Confirmation {
        switch action {
        case .startContainer(let id, let name, let runtime):
            Confirmation(title: String(localized: "Start \(name)?"), lines: Self.request("start", id: id, runtime: runtime),
                         total: nil, verb: String(localized: "Start"), irreversible: false)
        case .restartContainer(let id, let name, let runtime):
            Confirmation(title: String(localized: "Restart \(name)?"), lines: Self.request("restart", id: id, runtime: runtime),
                         total: nil, verb: String(localized: "Restart"), irreversible: false)
        case .stopContainer(let id, let name, let runtime):
            Confirmation(title: String(localized: "Stop \(name)?"), lines: Self.request("stop", id: id, runtime: runtime),
                         total: nil, verb: String(localized: "Stop"), irreversible: false)
        case .removeWorktree(let path, let branch):
            Confirmation(title: String(localized: "Remove worktree?"), lines: ["git -C \(path) worktree remove \(path)", String(localized: "Branch \(branch ?? "—") is kept")],
                         total: nil, verb: String(localized: "Remove"), irreversible: true)
        case .removeWorktreeDiscardingChanges(let path, let branch, _):
            Confirmation(title: String(localized: "Remove worktree with uncommitted changes?"),
                         lines: ["git -C \(path) worktree remove --force \(path)", String(localized: "Its uncommitted changes are deleted with it"), String(localized: "Branch \(branch ?? "—") is kept")],
                         total: nil, verb: String(localized: "Continue…"), irreversible: true)
        case .removeMissingWorktree(let path, let repositoryRoot):
            Confirmation(title: String(localized: "Remove missing worktree?"),
                         lines: ["git -C \(repositoryRoot) worktree remove \(path)", String(localized: "Its folder is already gone; only git's record of it is removed")],
                         total: nil, verb: String(localized: "Remove"), irreversible: true)
        case .removeWorktreeAndBranch(let path, let branch, let repositoryRoot):
            Confirmation(title: String(localized: "Remove worktree and branch?"),
                         lines: ["git -C \(path) worktree remove \(path)", "git -C \(repositoryRoot) branch -d \(branch)",
                                 String(localized: "Git deletes the branch only if it is fully merged; otherwise the branch is kept")],
                         total: nil, verb: String(localized: "Remove"), irreversible: true)
        case .prune(let kind, let runtime, let command, let reclaimable):
            Confirmation(title: String(localized: "Clean \(kind.title.lowercased()) in \(runtime.kind.displayName)?"),
                         lines: [command.displayString, String(localized: "The runtime decides what is unused; its output is shown as it runs")],
                         total: reclaimable.map { String(localized: "Frees up to \($0)") }, verb: String(localized: "Clean"), irreversible: true)
        case .quitProcess(let pid, let name, let port):
            Confirmation(title: String(localized: "Quit \(name)?"), lines: ["kill -TERM \(pid)", String(localized: "Frees port \(String(port))")], total: nil, verb: String(localized: "Quit"), irreversible: false)
        }
    }

    /// The second card of an override, or nil when the action has one card.
    static func second(_ action: DeveloperAction) -> Confirmation? {
        guard case .removeWorktreeDiscardingChanges(let path, _, let changed) = action else { return nil }
        let files = changed == 1 ? String(localized: "1 changed file") : String(localized: "\(changed) changed files")
        return Confirmation(title: String(localized: "Delete \(files) for good?"),
                            lines: [String(localized: "\(files) in \(DeveloperRows.shortPath(path)) are not committed anywhere."),
                                    String(localized: "They cannot be recovered after the worktree is removed.")],
                            total: nil, verb: String(localized: "Delete \(files) and remove"), irreversible: true)
    }
}

/// A choice the card offers before it is confirmed, as a checkbox. Changing it changes the
/// action, so the lines above it always list what would run.
struct ConfirmationOption {
    var label: String
    var isOn: Bool
    var set: (Bool) -> Void
}

/// The card itself, shown in place of the list it came from.
struct ConfirmationCard: View {
    var confirmation: Confirmation
    var onCancel: () -> Void
    var onConfirm: () -> Void
    /// Nil for a confirmation with nothing to choose.
    var option: ConfirmationOption? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(confirmation.title).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(confirmation.lines, id: \.self) { line in
                    Text(line).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
            if let option {
                Toggle(option.label, isOn: Binding(get: { option.isOn }, set: { on in option.set(on) }))
                    .toggleStyle(.visibleCheckbox).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text1)
            }
            HStack {
                if let total = confirmation.total { Text(total).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.text1) }
                if confirmation.irreversible { Chip(text: String(localized: "Cannot be undone"), style: .warn) }
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button(confirmation.verb, role: .destructive, action: onConfirm)
            }
            .font(Tokens.Typography.small)
        }
        .padding(12)
        .card(radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(confirmation.title)
    }
}

/// What the last action answered when it did not go through: the tool's own message, wrapped to
/// the width it is given. (A chip keeps its text on one line, and a git message is long enough
/// to widen the panel.)
struct ActionResultLine: View {
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Palette.crit)
                .accessibilityHidden(true)
            Text(text).foregroundStyle(Tokens.Palette.crit)
                .lineLimit(5).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .font(Tokens.Typography.small)
        .padding(.horizontal, 4)
    }
}
