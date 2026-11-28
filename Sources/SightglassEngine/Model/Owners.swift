import Foundation

public enum OwnerKind: String, Sendable, Codable, CaseIterable {
    case containerRuntime, modelServer, agentSession, app
    /// A program with no app bundle and no responsible app, such as a daemon started by hand.
    case process
    /// macOS's own background services.
    case system
    /// The summed tail of a top-N list.
    case other
}

public struct OwnerID: Sendable, Hashable, Codable {
    public var kind: OwnerKind
    public var key: String
    public init(kind: OwnerKind, key: String) { self.kind = kind; self.key = key }
}

/// The one thing a process is charged to.
public struct Owner: Sendable, Hashable, Codable, Identifiable {
    public var id: OwnerID
    public var name: String
    public var bundlePath: String?
    public init(id: OwnerID, name: String, bundlePath: String? = nil) {
        self.id = id; self.name = name; self.bundlePath = bundlePath
    }

    /// Two letters for the tile next to the name, as in the design ("Do", "Xc").
    public var mark: String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.count >= 2, let a = words[0].first, let b = words[1].first {
            return String(a).uppercased() + String(b).lowercased()
        }
        let letters = name.filter { $0.isLetter || $0.isNumber }
        guard let first = letters.first else { return "?" }
        return String(first).uppercased() + String(letters.dropFirst().prefix(1)).lowercased()
    }
}

public struct OwnerUsage: Sendable, Codable, Equatable, Identifiable {
    public var owner: Owner
    public var processCount: Int
    /// Agent sessions only: how many separate sessions are running.
    public var sessionCount: Int
    /// Share of ONE core, as Activity Monitor shows it: 1.0 is one core fully busy.
    public var cpu: Reading<Double>
    public var memoryBytes: UInt64
    public var energyWatts: Reading<Double>
    public var diskReadBytesPerSecond: Reading<Double>
    public var diskWriteBytesPerSecond: Reading<Double>
    public var wakeupsPerSecond: Reading<Double>
    public var networkBytesPerSecond: Reading<Double>
    public var threadCount: Int
    /// CPU time this owner's current processes have used since they started.
    public var cpuTimeSeconds: Double
    /// The process doing most of the work in this interval.
    public var topProcessName: String

    public var id: OwnerID { owner.id }

    public static let noNetwork = "Per-app network use is not available on this macOS without elevated access"

    public static func empty(owner: Owner) -> OwnerUsage {
        OwnerUsage(owner: owner, processCount: 0, sessionCount: 0, cpu: .measured(0), memoryBytes: 0,
                   energyWatts: .measured(0), diskReadBytesPerSecond: .measured(0),
                   diskWriteBytesPerSecond: .measured(0), wakeupsPerSecond: .measured(0),
                   networkBytesPerSecond: .unavailable(noNetwork), threadCount: 0, cpuTimeSeconds: 0,
                   topProcessName: "")
    }

    /// "App · 14 processes", "Agent sessions · 3", "Container runtime".
    public var kindDescription: String {
        let processes = processCount == 1 ? "1 process" : "\(processCount) processes"
        switch owner.id.kind {
        case .containerRuntime: return "Container runtime · \(processes)"
        case .modelServer: return "Model server · \(processes)"
        case .agentSession: return sessionCount == 1 ? "Agent session · \(processes)" : "Agent sessions · \(sessionCount)"
        case .app: return "App · \(processes)"
        case .process: return "Process · \(processes)"
        case .system: return "macOS services · \(processes)"
        case .other: return processes
        }
    }
}

/// A git worktree a process is running in.
public struct WorktreeRef: Sendable, Hashable, Codable {
    public var path: String
    /// Name of the repository the worktree belongs to.
    public var repository: String
    public var branch: String?
    /// True for a worktree added with `git worktree add`.
    public var isLinked: Bool
    public init(path: String, repository: String, branch: String?, isLinked: Bool) {
        self.path = path; self.repository = repository; self.branch = branch; self.isLinked = isLinked
    }
}

/// The same processes sliced by working directory. `path == nil` is the remainder.
public struct WorktreeUsage: Sendable, Codable, Equatable, Identifiable {
    public var path: String?
    public var repository: String?
    public var branch: String?
    public var processCount: Int
    public var cpu: Reading<Double>
    public var memoryBytes: UInt64
    public var energyWatts: Reading<Double>
    /// Names of the owners with processes here, busiest first.
    public var ownerNames: [String]

    public var id: String { path ?? "" }

    /// "api / feat-search", or "Not in a worktree".
    public var title: String {
        guard let repository else { return "Not in a worktree" }
        guard let branch, !branch.isEmpty else { return repository }
        return "\(repository) / \(branch)"
    }
}

public struct Attribution: Sendable, Codable, Equatable {
    /// One row per owner, busiest first. Every readable process is in exactly one row.
    public var owners: [OwnerUsage]
    public var worktrees: [WorktreeUsage]
    public var totalProcessCount: Int
    public var unreadableProcessCount: Int
    public var threadCount: Int
    /// How much of the machine's CPU activity in this window the rows account for, 0...1.
    public var attributedCPUFraction: Reading<Double>
    /// The measured length of the window the rates were computed over.
    public var elapsedSeconds: Double
}
