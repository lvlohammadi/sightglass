import Foundation
import SightglassEngine

/// How the samples of a series combine.
public enum SeriesKind: Int, Sendable, Codable, CaseIterable {
    /// Each sample is the amount used during its window: CPU nanoseconds, nanojoules, bytes.
    /// The sum over a range is that range's total; the average is the sum divided by the covered time.
    case counter = 0
    /// Each sample is a level at one moment: bytes in use, a temperature.
    /// The average over a range is the sum divided by the number of samples.
    case gauge = 1
}

/// The integer unit a series is stored in. Every stored sum is an integer in this unit.
public enum HistoryUnit: Int, Sendable, Codable, CaseIterable {
    /// CPU time summed over cores. One core busy for one second is 1e9.
    case coreNanoseconds = 0
    /// Energy. One watt for one second is 1e9.
    case nanojoules = 1
    case bytes = 2
    case millidegreesCelsius = 3
    /// A fraction scaled by one million: 1.0 is 1_000_000.
    case partsPerMillion = 4
    /// A small enumerated level, such as memory or thermal pressure.
    case level = 5
    /// A time, such as a round trip. Display unit: milliseconds.
    case microseconds = 6

    /// Divides a stored level into the display unit.
    ///
    /// For a counter the stored level is per second, so core-nanoseconds per second become
    /// cores busy and nanojoules per second become watts. For a gauge the stored level is
    /// the sample itself, so millidegrees become degrees and parts per million a fraction.
    public var displayDivisor: Double {
        switch self {
        case .coreNanoseconds, .nanojoules: 1e9
        case .bytes, .level: 1
        case .millidegreesCelsius: 1e3
        case .partsPerMillion: 1e6
        case .microseconds: 1e3
        }
    }
}

/// The stable name of a vitals series, such as `cpu.total` or `cpu.core.6`.
public struct SeriesKey: RawRepresentable, Hashable, Sendable, Codable, Comparable,
    ExpressibleByStringLiteral, CustomStringConvertible
{
    /// The name as stored in the database.
    public var rawValue: String
    /// Creates a key from its stored name.
    public init(rawValue: String) { self.rawValue = rawValue }
    /// Creates a key from a string literal.
    public init(stringLiteral value: String) { self.rawValue = value }
    /// The stored name.
    public var description: String { rawValue }
    /// Orders keys by name.
    public static func < (lhs: SeriesKey, rhs: SeriesKey) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A series' name together with how it combines and its unit. The pair of kind and unit
/// is fixed for a key once it has been stored.
public struct SeriesDescriptor: Hashable, Sendable, Codable {
    /// The series name.
    public var key: SeriesKey
    /// Counter or gauge.
    public var kind: SeriesKind
    /// The integer unit of every stored value.
    public var unit: HistoryUnit

    /// Describes a series.
    public init(key: SeriesKey, kind: SeriesKind, unit: HistoryUnit) {
        self.key = key; self.kind = kind; self.unit = unit
    }
}

extension SeriesDescriptor {
    /// Busy CPU time over all cores. Average in display units is cores busy.
    public static let cpuTotal = SeriesDescriptor(key: "cpu.total", kind: .counter, unit: .coreNanoseconds)
    /// User-mode CPU time over all cores.
    public static let cpuUser = SeriesDescriptor(key: "cpu.user", kind: .counter, unit: .coreNanoseconds)
    /// Kernel-mode CPU time over all cores.
    public static let cpuSystem = SeriesDescriptor(key: "cpu.system", kind: .counter, unit: .coreNanoseconds)
    /// Busy time of one core, by the kernel's core index.
    public static func core(_ index: Int) -> SeriesDescriptor {
        SeriesDescriptor(key: SeriesKey(rawValue: "cpu.core.\(index)"), kind: .counter, unit: .coreNanoseconds)
    }
    /// Memory used (app, wired and compressed), in bytes.
    public static let memoryUsed = SeriesDescriptor(key: "memory.used", kind: .gauge, unit: .bytes)
    /// App memory, in bytes.
    public static let memoryApp = SeriesDescriptor(key: "memory.app", kind: .gauge, unit: .bytes)
    /// Wired memory, in bytes.
    public static let memoryWired = SeriesDescriptor(key: "memory.wired", kind: .gauge, unit: .bytes)
    /// Compressed memory, in bytes.
    public static let memoryCompressed = SeriesDescriptor(key: "memory.compressed", kind: .gauge, unit: .bytes)
    /// Cached files, in bytes.
    public static let memoryCached = SeriesDescriptor(key: "memory.cached", kind: .gauge, unit: .bytes)
    /// Swap in use, in bytes.
    public static let swapUsed = SeriesDescriptor(key: "memory.swap", kind: .gauge, unit: .bytes)
    /// Memory pressure: 0 normal, 1 warning, 2 critical.
    public static let memoryPressure = SeriesDescriptor(key: "memory.pressure", kind: .gauge, unit: .level)
    /// Bytes received over physical interfaces.
    public static let networkIn = SeriesDescriptor(key: "network.in", kind: .counter, unit: .bytes)
    /// Bytes sent over physical interfaces.
    public static let networkOut = SeriesDescriptor(key: "network.out", kind: .counter, unit: .bytes)
    /// Bytes read from disk.
    public static let diskRead = SeriesDescriptor(key: "disk.read", kind: .counter, unit: .bytes)
    /// Bytes written to disk.
    public static let diskWrite = SeriesDescriptor(key: "disk.write", kind: .counter, unit: .bytes)
    /// GPU utilisation as a fraction in parts per million.
    public static let gpuUtilization = SeriesDescriptor(key: "gpu.utilization", kind: .gauge, unit: .partsPerMillion)
    /// GPU memory in use, in bytes.
    public static let gpuMemory = SeriesDescriptor(key: "gpu.memory", kind: .gauge, unit: .bytes)
    /// Energy drawn by the whole machine. Average in display units is watts.
    public static let systemEnergy = SeriesDescriptor(key: "power.system", kind: .counter, unit: .nanojoules)
    /// Hottest CPU temperature, in millidegrees Celsius.
    public static let cpuTemperature = SeriesDescriptor(key: "thermal.cpu", kind: .gauge, unit: .millidegreesCelsius)
    /// GPU temperature, in millidegrees Celsius.
    public static let gpuTemperature = SeriesDescriptor(key: "thermal.gpu", kind: .gauge, unit: .millidegreesCelsius)
    /// Thermal pressure: 0 nominal, 1 fair, 2 serious, 3 critical.
    public static let thermalPressure = SeriesDescriptor(key: "thermal.pressure", kind: .gauge, unit: .level)
    /// Battery charge as a fraction in parts per million.
    public static let batteryCharge = SeriesDescriptor(key: "battery.charge", kind: .gauge, unit: .partsPerMillion)
    /// Round trip to the router, in microseconds; one sample per probe round that got a reply.
    public static let routerLatency = SeriesDescriptor(key: "quality.router", kind: .gauge, unit: .microseconds)
    /// Round trip to the public target the user chose, in microseconds.
    public static let internetLatency = SeriesDescriptor(key: "quality.internet", kind: .gauge, unit: .microseconds)
    /// Lost probes to the public target: each round is 0 or 1 000 000, so a bucket's average is the loss fraction.
    public static let internetLoss = SeriesDescriptor(key: "quality.loss", kind: .gauge, unit: .partsPerMillion)

    /// CPU time used by Sightglass itself.
    public static let selfCPU = SeriesDescriptor(key: "self.cpu", kind: .counter, unit: .coreNanoseconds)
    /// Sightglass's own memory footprint, in bytes.
    public static let selfMemory = SeriesDescriptor(key: "self.memory", kind: .gauge, unit: .bytes)
    /// Energy used by Sightglass itself.
    public static let selfEnergy = SeriesDescriptor(key: "self.energy", kind: .counter, unit: .nanojoules)
}

/// What is measured per owner. Each measure keeps its own top owners per interval.
public enum OwnerMeasure: Int, Sendable, Codable, CaseIterable, Comparable {
    /// CPU time in core-nanoseconds.
    case cpuTime = 0
    /// Energy in nanojoules.
    case energy = 1
    /// Bytes read from disk.
    case diskRead = 2
    /// Bytes written to disk.
    case diskWrite = 3
    /// Bytes received from the network.
    case networkIn = 4
    /// Bytes sent to the network.
    case networkOut = 5
    /// Memory footprint in bytes, a gauge.
    case memory = 6

    /// Counter or gauge.
    public var kind: SeriesKind { self == .memory ? .gauge : .counter }

    /// The integer unit stored for this measure.
    public var unit: HistoryUnit {
        switch self {
        case .cpuTime: .coreNanoseconds
        case .energy: .nanojoules
        case .diskRead, .diskWrite, .networkIn, .networkOut, .memory: .bytes
        }
    }

    /// Orders measures by their stored number.
    public static func < (lhs: OwnerMeasure, rhs: OwnerMeasure) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A stored usage series: a measure, sliced by owner or by worktree. Worktree slices are
/// stored apart from owner slices (measure numbers from 64), so the two never mix.
struct UsageKey: Hashable, Sendable, Comparable {
    /// How the processes are grouped.
    enum Slice: Int, Sendable { case owners = 0, worktrees = 64, processes = 128 }

    var measure: OwnerMeasure
    var slice: Slice

    init(measure: OwnerMeasure, slice: Slice) { self.measure = measure; self.slice = slice }
    init(measure: OwnerMeasure, worktree: Bool) { self.init(measure: measure, slice: worktree ? .worktrees : .owners) }

    static func owners(_ measure: OwnerMeasure) -> UsageKey { UsageKey(measure: measure, slice: .owners) }
    static func worktrees(_ measure: OwnerMeasure) -> UsageKey { UsageKey(measure: measure, slice: .worktrees) }
    static func processes(_ measure: OwnerMeasure) -> UsageKey { UsageKey(measure: measure, slice: .processes) }

    var worktree: Bool { slice == .worktrees }

    /// The number stored in the `measure` column.
    var code: Int { slice.rawValue + measure.rawValue }

    /// Every stored usage series. Single processes keep CPU time and memory only.
    static let all: [UsageKey] = OwnerMeasure.allCases.map(owners) + OwnerMeasure.allCases.map(worktrees)
        + [processes(.cpuTime), processes(.memory)]

    static func < (lhs: UsageKey, rhs: UsageKey) -> Bool { lhs.code < rhs.code }
}

/// Anything that gets an owner slot: an owner (kind is its `OwnerKind`) or a worktree
/// (kind "worktree", key its path, "" for the remainder). Stored in the `owners` table.
struct SubjectInfo: Hashable, Sendable {
    var kind: String
    var key: String
    var name: String
    var bundlePath: String?

    static let worktreeKind = "worktree"
    static let processKind = "process-instance"

    init(kind: String, key: String, name: String, bundlePath: String?) {
        self.kind = kind; self.key = key; self.name = name; self.bundlePath = bundlePath
    }

    init(_ owner: Owner) {
        self.init(kind: owner.id.kind.rawValue, key: owner.id.key, name: owner.name, bundlePath: owner.bundlePath)
    }

    init(_ worktree: WorktreeReading) {
        self.init(kind: Self.worktreeKind, key: worktree.path ?? "", name: worktree.title, bundlePath: nil)
    }

    /// A single process: key "pid name"; the owner it belongs to is kept in `bundlePath` as
    /// "ownerKind/ownerKey" (the column is otherwise unused for processes).
    init(_ process: ProcessReading) {
        self.init(kind: Self.processKind, key: "\(process.pid) \(process.name)", name: process.name,
                  bundlePath: process.owner.map { "\($0.kind.rawValue)/\($0.key)" })
    }

    var identity: SubjectID { SubjectID(kind: kind, key: key) }

    /// The process this subject stands for, when it is one.
    var process: (pid: Int32, name: String, owner: OwnerID?)? {
        guard kind == Self.processKind, let pid = Int32(key.split(separator: " ").first ?? "") else { return nil }
        let owner = bundlePath.flatMap { path -> OwnerID? in
            guard let slash = path.firstIndex(of: "/"), let kind = OwnerKind(rawValue: String(path[..<slash])) else { return nil }
            return OwnerID(kind: kind, key: String(path[path.index(after: slash)...]))
        }
        return (pid, name, owner)
    }

    /// The owner, when this is one.
    var owner: Owner? {
        guard let ownerKind = OwnerKind(rawValue: kind) else { return nil }
        return Owner(id: OwnerID(kind: ownerKind, key: key), name: name, bundlePath: bundlePath)
    }
}

struct SubjectID: Hashable, Sendable {
    var kind: String
    var key: String
    init(kind: String, key: String) { self.kind = kind; self.key = key }
    init(_ id: OwnerID) { self.init(kind: id.kind.rawValue, key: id.key) }
    static func worktree(_ path: String?) -> SubjectID { SubjectID(kind: SubjectInfo.worktreeKind, key: path ?? "") }
}
