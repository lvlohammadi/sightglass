import Foundation

/// Cumulative counters and identity for one process, as read in one sweep.
public struct ProcessCounters: Sendable, Equatable, Codable {
    public var pid: Int32
    public var parentPid: Int32
    /// The process macOS holds responsible for this one (the app behind a helper or XPC service).
    public var responsiblePid: Int32?
    public var uid: UInt32
    /// Wall-clock start time. Together with `pid` it identifies a process across pid reuse.
    public var startTimeMicroseconds: UInt64
    public var name: String
    public var executablePath: String?
    public var arguments: [String]?
    public var workingDirectory: String?
    public var cpuTimeNanoseconds: UInt64
    public var footprintBytes: UInt64
    public var diskBytesRead: UInt64
    public var diskBytesWritten: UInt64
    public var energyNanojoules: UInt64
    public var wakeups: UInt64
    public var threadCount: Int

    public init(pid: Int32, parentPid: Int32, responsiblePid: Int32?, uid: UInt32, startTimeMicroseconds: UInt64,
                name: String, executablePath: String?, arguments: [String]?, workingDirectory: String?,
                cpuTimeNanoseconds: UInt64, footprintBytes: UInt64, diskBytesRead: UInt64, diskBytesWritten: UInt64,
                energyNanojoules: UInt64, wakeups: UInt64, threadCount: Int) {
        self.pid = pid; self.parentPid = parentPid; self.responsiblePid = responsiblePid; self.uid = uid
        self.startTimeMicroseconds = startTimeMicroseconds; self.name = name; self.executablePath = executablePath
        self.arguments = arguments; self.workingDirectory = workingDirectory
        self.cpuTimeNanoseconds = cpuTimeNanoseconds; self.footprintBytes = footprintBytes
        self.diskBytesRead = diskBytesRead; self.diskBytesWritten = diskBytesWritten
        self.energyNanojoules = energyNanojoules; self.wakeups = wakeups; self.threadCount = threadCount
    }

    public var key: ProcessKey { ProcessKey(pid: pid, startTimeMicroseconds: startTimeMicroseconds) }

    /// Last path component of the executable, or the kernel's short name.
    public var executableName: String {
        if let path = executablePath, let last = path.split(separator: "/").last { return String(last) }
        return name
    }
}

public struct ProcessKey: Sendable, Hashable {
    public var pid: Int32
    public var startTimeMicroseconds: UInt64
}

/// One pass over the process table.
public struct ProcessSweep: Sendable, Equatable, Codable {
    /// Processes whose counters could be read.
    public var processes: [ProcessCounters]
    /// Every process the kernel listed, readable or not.
    public var totalCount: Int
    /// Listed but not readable without more privileges (other users, root).
    public var unreadableCount: Int
    /// Wall-clock time of the sweep, comparable with process start times.
    public var takenAtMicroseconds: UInt64
    /// Nil when per-process energy can be trusted; otherwise why it cannot.
    public var energyUnavailableReason: String?

    public init(processes: [ProcessCounters], totalCount: Int, unreadableCount: Int, takenAtMicroseconds: UInt64,
                energyUnavailableReason: String? = nil) {
        self.processes = processes; self.totalCount = totalCount
        self.unreadableCount = unreadableCount; self.takenAtMicroseconds = takenAtMicroseconds
        self.energyUnavailableReason = energyUnavailableReason
    }
}

public protocol ProcessSource: Sendable {
    /// One pass over the process table. Thread counts cost a call per process and are
    /// read only when `includeThreads` is true; otherwise the last known count is kept.
    func sweep(includeThreads: Bool) -> ProcessSweep
    /// One process, without walking the whole table. Nil when it cannot be read.
    func counters(for pid: Int32) -> ProcessCounters?
}

extension ProcessSource {
    public func sweep() -> ProcessSweep { sweep(includeThreads: true) }
}
