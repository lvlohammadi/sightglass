import Foundation
import SightglassDeveloper
import SightglassEngine
import SightglassPackages
import SwiftUI

/// A worktree's processes as a tree: each child under its parent, roots first, by pid.
enum ProcessTree {
    struct Node: Identifiable, Equatable {
        var process: WorktreeActivity.Process
        var depth: Int
        var id: Int32 { process.pid }
    }

    static func flatten(_ processes: [WorktreeActivity.Process]) -> [Node] {
        let pids = Set(processes.map(\.pid))
        let children = Dictionary(grouping: processes.filter { $0.parentPid.map(pids.contains) ?? false }) { $0.parentPid ?? 0 }
        var out: [Node] = []
        var seen = Set<Int32>()
        func visit(_ p: WorktreeActivity.Process, _ depth: Int) {
            guard seen.insert(p.pid).inserted else { return }
            out.append(Node(process: p, depth: depth))
            for c in (children[p.pid] ?? []).sorted(by: { $0.pid < $1.pid }) { visit(c, depth + 1) }
        }
        for root in processes.filter({ !($0.parentPid.map(pids.contains) ?? false) }).sorted(by: { $0.pid < $1.pid }) { visit(root, 0) }
        // A cycle (pid reuse) leaves nodes unvisited: show them as roots rather than drop them.
        for p in processes where !seen.contains(p.pid) { visit(p, 0) }
        return out
    }
}

/// Where a worktree's space goes, beyond its total: git data, dependency folders, the rest.
struct WorktreeDiskBreakdown: Sendable, Equatable {
    struct Part: Sendable, Equatable, Identifiable {
        var name: String
        var bytes: UInt64
        var id: String { name }
    }
    /// The `.git` folder; unavailable in a linked worktree, whose git data is the main worktree's.
    var git: Reading<UInt64>
    /// Dependency folders inside the worktree, largest first, by what removing each frees.
    var dependencies: [Part]

    /// A breakdown for renders: a third of the worktree in dependency folders, a tenth in git data.
    static func sample(for w: Worktree) -> WorktreeDiskBreakdown {
        let total = w.size.value ?? 0
        return WorktreeDiskBreakdown(git: w.isMain ? .measured(total / 10) : .unavailable(String(localized: "Kept in the main worktree")),
                                     dependencies: [Part(name: "node_modules", bytes: total / 3)])
    }

    /// What the total leaves after git data and dependency folders; nil while a part is unknown.
    func rest(of total: Reading<UInt64>) -> UInt64? {
        guard let total = total.value else { return nil }
        let known = (git.value ?? 0) + dependencies.reduce(0) { $0 + $1.bytes }
        return total > known ? total - known : 0
    }

    /// Measures one worktree now, off the main thread.
    static func measure(_ path: String) async -> WorktreeDiskBreakdown {
        let gitPath = path + "/.git"
        var isDirectory: ObjCBool = false
        let git: Reading<UInt64>
        if FileManager.default.fileExists(atPath: gitPath, isDirectory: &isDirectory), isDirectory.boolValue {
            git = await Task.detached(priority: .utility) {
                (try? WorktreeSizeCache().measureNow(gitPath)).map { .measured($0.allocatedBytes) } ?? .unavailable(String(localized: "Not readable"))
            }.value
        } else {
            git = .unavailable(String(localized: "Kept in the main worktree"))
        }
        let report = await PackagesScanner().dependencies(roots: [path], measure: true)
        let parts = report.folders.compactMap { f -> Part? in
            guard let bytes = f.size?.exclusiveBytes.value else { return nil }
            let relative = f.path.hasPrefix(path + "/") ? String(f.path.dropFirst(path.count + 1)) : (f.path as NSString).lastPathComponent
            return Part(name: relative, bytes: bytes)
        }
        return WorktreeDiskBreakdown(git: git, dependencies: parts.sorted { $0.bytes > $1.bytes })
    }
}

/// The breakdown rows of the worktree detail, measured when shown.
struct WorktreeDiskRows: View {
    var worktree: Worktree
    @State private var breakdown: WorktreeDiskBreakdown?
    /// Measured breakdowns by path, so reopening a detail does not measure again.
    @MainActor static var measured: [String: WorktreeDiskBreakdown] = [:]

    init(worktree: Worktree, initial: WorktreeDiskBreakdown? = nil) {
        self.worktree = worktree
        _breakdown = State(initialValue: initial)
    }

    var body: some View {
        DetailFacts {
            KeyValueRow(key: String(localized: "Size"), value: .diskBytes(worktree.size))
            if let b = breakdown ?? Self.measured[worktree.path] {
                KeyValueRow(key: String(localized: "Git data"), value: b.git.isAvailable ? .diskBytes(b.git) : Shown(text: b.git.reason ?? "—"))
                ForEach(b.dependencies.prefix(4)) { part in
                    KeyValueRow(key: part.name, value: .diskBytes(.measured(part.bytes)))
                }
                if b.dependencies.count > 4 {
                    KeyValueRow(key: String(localized: "\(b.dependencies.count - 4) more dependency folders"),
                                value: .diskBytes(.measured(b.dependencies.dropFirst(4).reduce(0) { $0 + $1.bytes })))
                }
                if let rest = b.rest(of: worktree.size) { KeyValueRow(key: String(localized: "Everything else"), value: .diskBytes(.estimated(rest))) }
            } else {
                KeyValueRow(key: String(localized: "Breakdown"), value: Shown(text: String(localized: "Measuring…")))
            }
            if !worktree.derivedData.isEmpty { KeyValueRow(key: String(localized: "DerivedData (outside)"), value: .diskBytes(worktree.derivedDataSize)) }
        }
        .task(id: worktree.path) {
            guard breakdown == nil, Self.measured[worktree.path] == nil else { return }
            let b = await WorktreeDiskBreakdown.measure(worktree.path)
            Self.measured[worktree.path] = b
            breakdown = b
        }
    }
}

/// The processes as a tree, indented under their parents.
struct ProcessTreeRows: View {
    var processes: [WorktreeActivity.Process]
    var body: some View {
        ForEach(ProcessTree.flatten(processes)) { node in
            HStack(spacing: 4) {
                if node.depth > 0 {
                    Text("└").foregroundStyle(Tokens.Palette.text3).padding(.leading, CGFloat(node.depth - 1) * 14)
                }
                Text(node.process.name).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                Spacer()
                Text(node.process.owner ?? "").foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                Text(String(node.process.pid)).monospacedDigit().foregroundStyle(Tokens.Palette.text3)
            }
            .font(Tokens.Typography.small).padding(.horizontal, 4)
        }
    }
}
