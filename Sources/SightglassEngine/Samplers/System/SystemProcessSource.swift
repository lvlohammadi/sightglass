import CSightglassPrivate
import Foundation
import Synchronization

/// Reads the process table through libproc. Works unprivileged; processes
/// that belong to other users cannot be read and are counted, not guessed.
public final class SystemProcessSource: ProcessSource {
    /// What does not change while a process runs. Re-read when the pid is
    /// reused (start time differs) or the process execs a new image (UUID differs).
    private struct Identity: Sendable {
        var startAbsolute: UInt64
        var imageUUID: UUID
        var parentPid: Int32
        var uid: UInt32
        var startMicroseconds: UInt64
        var name: String
        var path: String?
        var arguments: [String]?
        var responsiblePid: Int32?
        var workingDirectory: String?
        var workingDirectorySweep: UInt64 = 0
        var threadCount = 0
    }

    private struct State {
        var identities: [Int32: Identity] = [:]
        var pidBuffer: [pid_t] = []
        var argumentBuffer: [UInt8] = []
        var sweepCount: UInt64 = 0
        var includeThreads = true
        /// Pids that refused to be read (root and other users), with the sweep they were last tried in.
        var refused: [Int32: UInt64] = [:]
    }

    /// Another user's process stays unreadable for its lifetime; it is tried again only
    /// every this many sweeps (a minute at the idle interval), in case its pid was reused.
    private static let refusedRetry: UInt64 = 12

    /// Working directories change rarely; they are re-read every this many sweeps
    /// (30 s at the idle 5 s interval) and for every new process.
    private static let workingDirectoryRefresh: UInt64 = 6

    private let state = Mutex(State())
    private let timebase: (numer: UInt64, denom: UInt64)
    private let argumentLimit: Int

    /// How many arguments, and how much of each, are kept. Enough to recognise an
    /// agent or model server; the rest of a command line is never held.
    private static let maxArguments = 8
    private static let maxArgumentLength = 240

    public init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        timebase = (UInt64(max(tb.numer, 1)), UInt64(max(tb.denom, 1)))
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        argumentLimit = sysctl(&mib, 2, &value, &size, nil, 0) == 0 ? Int(value) : 1 << 20
    }

    public func sweep(includeThreads: Bool) -> ProcessSweep {
        state.withLock { state in
            state.sweepCount += 1
            state.includeThreads = includeThreads
            let wanted = Int(proc_listallpids(nil, 0))
            if state.pidBuffer.count < wanted + 64 {
                state.pidBuffer = [pid_t](repeating: 0, count: wanted + 256)
            }
            let listed = Int(proc_listallpids(&state.pidBuffer, Int32(state.pidBuffer.count * MemoryLayout<pid_t>.stride)))
            var now = timeval()
            gettimeofday(&now, nil)
            let takenAt = UInt64(now.tv_sec) * 1_000_000 + UInt64(now.tv_usec)
            guard listed > 0 else {
                return ProcessSweep(processes: [], totalCount: 0, unreadableCount: 0, takenAtMicroseconds: takenAt)
            }

            var processes: [ProcessCounters] = []
            processes.reserveCapacity(listed)
            var unreadable = 0, total = 0
            var live = Set<Int32>()
            live.reserveCapacity(listed)
            var anyEnergy = false

            for i in 0..<listed {
                let pid = state.pidBuffer[i]
                guard pid > 0 else { continue }
                total += 1
                if let tried = state.refused[pid], state.sweepCount &- tried < Self.refusedRetry {
                    unreadable += 1
                    continue
                }
                guard let counters = read(pid, state: &state) else {
                    unreadable += 1
                    if errno == EPERM || errno == EINVAL { state.refused[pid] = state.sweepCount }
                    continue
                }
                state.refused[pid] = nil
                live.insert(pid)
                if counters.energyNanojoules > 0 { anyEnergy = true }
                processes.append(counters)
            }
            if state.identities.count > live.count + 128 {
                state.identities = state.identities.filter { live.contains($0.key) }
            }
            if state.sweepCount % Self.refusedRetry == 0 {
                let listedPids = Set(state.pidBuffer.prefix(listed))
                state.refused = state.refused.filter { listedPids.contains($0.key) }
            }
            return ProcessSweep(
                processes: processes, totalCount: total, unreadableCount: unreadable, takenAtMicroseconds: takenAt,
                energyUnavailableReason: anyEnergy || processes.isEmpty ? nil : "This Mac does not report per-process energy")
        }
    }

    public func counters(for pid: Int32) -> ProcessCounters? {
        state.withLock { state in
            let keep = state.includeThreads
            state.includeThreads = true
            defer { state.includeThreads = keep }
            return read(pid, state: &state)
        }
    }

    private func read(_ pid: pid_t, state: inout State) -> ProcessCounters? {
        var usage = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        // Fails with EPERM for other users' processes and ESRCH when the process just exited.
        guard result == 0 else { return nil }

        let uuid = UUID(uuid: usage.ri_uuid)
        var identity: Identity
        if let cached = state.identities[pid], cached.startAbsolute == usage.ri_proc_start_abstime, cached.imageUUID == uuid {
            identity = cached
        } else {
            guard let fresh = readIdentity(pid, startAbsolute: usage.ri_proc_start_abstime, uuid: uuid, state: &state) else { return nil }
            identity = fresh
            identity.workingDirectorySweep = 0
        }
        if identity.workingDirectorySweep == 0 || state.sweepCount &- identity.workingDirectorySweep >= Self.workingDirectoryRefresh {
            identity.workingDirectory = Self.workingDirectory(pid)
            identity.workingDirectorySweep = max(state.sweepCount, 1)
        }
        if state.includeThreads {
            var task = proc_taskinfo()
            let taskSize = Int32(MemoryLayout<proc_taskinfo>.size)
            if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, taskSize) == taskSize { identity.threadCount = Int(task.pti_threadnum) }
        }
        state.identities[pid] = identity
        let threads = identity.threadCount

        return ProcessCounters(
            pid: pid, parentPid: identity.parentPid, responsiblePid: identity.responsiblePid, uid: identity.uid,
            startTimeMicroseconds: identity.startMicroseconds, name: identity.name, executablePath: identity.path,
            arguments: identity.arguments, workingDirectory: identity.workingDirectory,
            // rusage times are in mach absolute time units, not nanoseconds.
            cpuTimeNanoseconds: nanoseconds(usage.ri_user_time &+ usage.ri_system_time),
            footprintBytes: usage.ri_phys_footprint,
            diskBytesRead: usage.ri_diskio_bytesread, diskBytesWritten: usage.ri_diskio_byteswritten,
            energyNanojoules: usage.ri_energy_nj,
            wakeups: usage.ri_pkg_idle_wkups &+ usage.ri_interrupt_wkups,
            threadCount: threads)
    }

    private func readIdentity(_ pid: pid_t, startAbsolute: UInt64, uuid: UUID, state: inout State) -> Identity? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        var name = Self.string(fromTuple: info.pbi_name)
        if name.isEmpty { name = Self.string(fromTuple: info.pbi_comm) }

        var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        let path = pathLength > 0
            ? String(decoding: pathBuffer.prefix(Int(pathLength)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
        if name.isEmpty, let path, let last = path.split(separator: "/").last { name = String(last) }

        let responsible = responsibility_get_pid_responsible_for_pid(pid)
        return Identity(
            startAbsolute: startAbsolute, imageUUID: uuid, parentPid: Int32(info.pbi_ppid), uid: info.pbi_uid,
            startMicroseconds: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec,
            name: name, path: path, arguments: arguments(pid, state: &state),
            responsiblePid: responsible > 0 ? responsible : nil)
    }

    /// The first few arguments from `KERN_PROCARGS2`. The environment that follows them is never read.
    private func arguments(_ pid: pid_t, state: inout State) -> [String]? {
        if state.argumentBuffer.count < argumentLimit {
            state.argumentBuffer = [UInt8](repeating: 0, count: argumentLimit)
        }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = state.argumentBuffer.count
        guard sysctl(&mib, 3, &state.argumentBuffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        return state.argumentBuffer.withUnsafeBytes { raw -> [String]? in
            let argc = Int(raw.loadUnaligned(as: Int32.self))
            var i = MemoryLayout<Int32>.size
            func next() -> String? {
                guard i < size else { return nil }
                let start = i
                while i < size, raw[i] != 0 { i += 1 }
                let end = min(i, start + Self.maxArgumentLength)
                let text = String(decoding: UnsafeRawBufferPointer(rebasing: raw[start..<end]), as: UTF8.self)
                i += 1
                return text
            }
            guard next() != nil else { return nil }           // the executable path
            while i < size, raw[i] == 0 { i += 1 }            // padding
            var argv: [String] = []
            for _ in 0..<min(max(argc, 0), Self.maxArguments) {
                guard let argument = next() else { break }
                argv.append(argument)
            }
            return argv
        }
    }

    private static func workingDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    private func nanoseconds(_ machTime: UInt64) -> UInt64 {
        if timebase.numer == timebase.denom { return machTime }
        let (high, low) = machTime.multipliedFullWidth(by: timebase.numer)
        guard high < timebase.denom else { return .max }
        return timebase.denom.dividingFullWidth((high, low)).quotient
    }

    private static func string<T>(fromTuple tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
