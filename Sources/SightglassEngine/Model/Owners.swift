import Foundation

public enum OwnerKind: String, Sendable, Codable, CaseIterable {
    case containerRuntime, modelServer, agentSession, app
    /// Extensions, widgets and helpers of an app that is not open. Shown under their own label,
    /// so the list never names an app as running when only its extension is.
    case appExtension = "extension"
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

    /// The engine itself has no per-app network; the network monitor adds it while a view reads it.
    public static let noNetwork = "Per-app network is read only while a view shows it (and by `sightglass net`)"

    public static func empty(owner: Owner) -> OwnerUsage {
        OwnerUsage(owner: owner, processCount: 0, sessionCount: 0, cpu: .measured(0), memoryBytes: 0,
                   energyWatts: .measured(0), diskReadBytesPerSecond: .measured(0),
                   diskWriteBytesPerSecond: .measured(0), wakeupsPerSecond: .measured(0),
                   networkBytesPerSecond: .unavailable(noNetwork), threadCount: 0, cpuTimeSeconds: 0,
                   topProcessName: "")
    }

    /// "App · 14 processes", "Agent sessions · 3", "Container runtime".
    /// `energyWatts` is the energy the CPU cores spent on this owner's processes
    /// (`ri_energy_nj`); it does not include GPU, display or memory power.
    public var kindDescription: String {
        let processes = processCount == 1 ? "1 process" : "\(processCount) processes"
        switch owner.id.kind {
        case .containerRuntime: return "Container runtime · \(processes)"
        case .modelServer: return "Model server · \(processes)"
        case .agentSession: return sessionCount == 1 ? "Agent session · \(processes)" : "Agent sessions · \(sessionCount)"
        case .app: return "App · \(processes)"
        case .appExtension: return "Extension of an app that is not open · \(processes)"
        case .process: return "Process · \(processes)"
        case .system: return "macOS services · \(processes)"
        case .other: return processes
        }
    }
}

/// One process over the same window as the owner rows, from the same sweep, so an owner's
/// processes add up to the owner. A figure that was not measured for this process is
/// unavailable, never zero.
public struct ProcessUsage: Sendable, Codable, Equatable, Identifiable {
    public var pid: Int32
    public var name: String
    public var ownerID: OwnerID
    /// Share of one core; unavailable until the process has been seen twice.
    public var cpu: Reading<Double>
    public var memoryBytes: UInt64
    public var energyWatts: Reading<Double>
    public var diskReadBytesPerSecond: Reading<Double>
    public var diskWriteBytesPerSecond: Reading<Double>
    public var threadCount: Int

    public var id: Int32 { pid }

    public init(pid: Int32, name: String, ownerID: OwnerID, cpu: Reading<Double>, memoryBytes: UInt64,
                energyWatts: Reading<Double>, diskReadBytesPerSecond: Reading<Double>,
                diskWriteBytesPerSecond: Reading<Double>, threadCount: Int) {
        self.pid = pid; self.name = name; self.ownerID = ownerID; self.cpu = cpu; self.memoryBytes = memoryBytes
        self.energyWatts = energyWatts; self.diskReadBytesPerSecond = diskReadBytesPerSecond
        self.diskWriteBytesPerSecond = diskWriteBytesPerSecond; self.threadCount = threadCount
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
    /// The same owners by id, so per-owner figures measured elsewhere (network traffic) can be
    /// charged to the worktree; nil in data recorded before it existed.
    public var ownerIDs: [OwnerID]? = nil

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
    /// What the rows do not account for, so rows plus remainder equal the machine's total.
    /// Nil until the totals for the same window are known.
    /// Busy cores over the same window, from the CPU tick counters (1.0 = one core busy):
    /// the total the rows plus the remainder add up to.
    public var busyCores: Reading<Double> = .unavailable(String(localized: "Not measured", bundle: .sightglass))
    /// Wall-clock times of the two CPU tick reads that bound `busyCores`, so the window can be
    /// placed exactly from the output.
    public var windowStart: Date?
    public var windowEnd: Date?
    public var remainder: Remainder?
    /// The busiest processes (CPU, then memory), at most the aggregator's `processLimit`;
    /// nil when no view asked for them. Never the whole list when `processesOmitted` > 0.
    public var processes: [ProcessUsage]? = nil
    /// Readable processes that `processes` leaves out because of the limit.
    public var processesOmitted: Int = 0
}

/// The part of the machine's measured totals that no row accounts for: processes that
/// cannot be read without elevated access (root, other users, the kernel) and, for power,
/// everything that is not a CPU core (display, GPU, memory). Always an estimate, because
/// it is a difference of two measurements taken a few milliseconds apart.
public struct Remainder: Sendable, Codable, Equatable {
    /// The row's name wherever it is shown. Not "System": the readable macOS services have
    /// their own row, and this one is other users' processes (root daemons among them) and
    /// processes that ended inside the window, which no row can read.
    public static let name = "Other users and ended processes"

    /// Busy cores not in any row (share of one core, like the rows).
    public var cpu: Reading<Double>
    /// Memory in use not in any row's footprint.
    public var memoryBytes: Reading<UInt64>
    /// System power not in any row's CPU energy.
    public var energyWatts: Reading<Double>

    /// Computes the remainder against totals measured over the same window.
    /// - Parameters:
    ///   - busyCores: busy cores from the CPU tick counters over the process window.
    ///   - memoryUsed: app + wired + compressed memory.
    ///   - systemPower: whole-machine power.
    public static func compute(owners: [OwnerUsage], busyCores: Reading<Double>, memoryUsed: Reading<UInt64>,
                               systemPower: Reading<Double>) -> Remainder {
        let cpuRows = owners.compactMap(\.cpu.value).reduce(0, +)
        let memoryRows = owners.reduce(UInt64(0)) { $0 + $1.memoryBytes }
        let energyRows = owners.compactMap(\.energyWatts.value).reduce(0, +)

        let cpu: Reading<Double> = switch busyCores {
        case .measured(let total), .estimated(let total):
            // Both sides are measured over the same window; a small negative difference is
            // timing jitter between the two reads, so it is reported as an estimated zero.
            .estimated(max(0, total - cpuRows))
        case .unavailable(let reason): .unavailable(reason)
        }

        let memory: Reading<UInt64>
        switch memoryUsed {
        case .measured(let used), .estimated(let used):
            memory = used >= memoryRows
                ? .estimated(used - memoryRows)
                : .unavailable(String(localized: "Shared memory is counted in more than one row, so the rows exceed memory in use", bundle: .sightglass))
        case .unavailable(let reason):
            memory = .unavailable(reason)
        }

        let energy: Reading<Double> = switch systemPower {
        case .measured(let watts), .estimated(let watts): .estimated(max(0, watts - energyRows))
        case .unavailable(let reason): .unavailable(reason)
        }
        return Remainder(cpu: cpu, memoryBytes: memory, energyWatts: energy)
    }
}
