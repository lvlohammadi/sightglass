import Darwin
import Foundation
import Synchronization

/// Reads who a process is, cheaply enough to call on every fork.
///
/// The base comes from `sysctl(KERN_PROC_PID)`, which also answers for a process that has
/// already exited but not been reaped (a zombie), so a child that lives a millisecond still
/// gets a name, parent and start time. Path, arguments and working directory are added when
/// the process is still alive and belongs to this user.
public enum ProcessIdentityReader {
    /// Arguments kept, and how much of each, matching the engine's process source.
    static let maxArguments = 8
    static let maxArgumentLength = 240

    /// The identity of `pid`, or nil when no such process exists.
    public static func read(_ pid: Int32, seenAt: Date = Date()) -> ProcessIdentity? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let start = info.kp_proc.p_starttime
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        var identity = ProcessIdentity(pid: pid, startTimeMicroseconds: UInt64(start.tv_sec) * 1_000_000 + UInt64(start.tv_usec),
                                       parentPid: info.kp_eproc.e_ppid, name: name, seenAt: seenAt)
        if info.kp_proc.p_stat == SZOMB { return identity }
        identity.executablePath = path(pid)
        identity.arguments = arguments(pid)
        identity.workingDirectory = workingDirectory(pid)
        return identity
    }

    /// True when `pid` exists with this start time (a zombie still counts as gone).
    public static func isAlive(_ pid: Int32, startTimeMicroseconds: UInt64) -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid,
              info.kp_proc.p_stat != SZOMB else { return false }
        let start = info.kp_proc.p_starttime
        return UInt64(start.tv_sec) * 1_000_000 + UInt64(start.tv_usec) == startTimeMicroseconds
    }

    /// Pids whose parent is `pid`, zombies included.
    static func children(of pid: Int32) -> [Int32] {
        var buffer = [pid_t](repeating: 0, count: 256)
        while true {
            let bytes = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), &buffer, Int32(buffer.count * MemoryLayout<pid_t>.stride))
            guard bytes > 0 else { return [] }
            let count = Int(bytes) / MemoryLayout<pid_t>.stride
            if count < buffer.count { return Array(buffer.prefix(count)).filter { $0 > 0 } }
            buffer = [pid_t](repeating: 0, count: buffer.count * 2)
        }
    }

    static func path(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func workingDirectory(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    /// `KERN_PROCARGS2`: argc, the executable path, then argv. The environment that follows is never read.
    static func arguments(_ pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        size = min(size, 64 * 1024)
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var i = MemoryLayout<Int32>.size
        while i < size, buffer[i] != 0 { i += 1 }        // executable path
        while i < size, buffer[i] == 0 { i += 1 }        // padding
        var args: [String] = []
        while args.count < min(argc, maxArguments), i < size {
            let start = i
            while i < size, buffer[i] != 0 { i += 1 }
            args.append(String(decoding: buffer[start..<min(i, start + maxArgumentLength)], as: UTF8.self))
            i += 1
        }
        return args.isEmpty ? nil : args
    }
}

/// What the watcher saw.
public enum ProcessEvent: Sendable {
    /// A watched process started a child, which is now watched too.
    case spawned(ProcessIdentity)
    /// A watched process replaced its image.
    case exec(ProcessIdentity)
    /// A watched process exited.
    case exited(pid: Int32, at: Date, status: Int32?)
}

/// Delivers process events. A protocol so the tracker can be tested without the kernel.
public protocol ProcessEventSource: AnyObject, Sendable {
    /// Starts watching `pid`; its children are then watched as they appear.
    func watch(_ pid: Int32)
    /// Where events go. Called on the source's own thread.
    func setHandler(_ handler: @escaping @Sendable (ProcessEvent) -> Void)
    /// Stops watching everything and ends the thread.
    func stop()
}

/// Kernel process notifications (`kqueue` with `kevent64`, `EVFILT_PROC`) for chosen processes and everything
/// they start. On a fork, the parent's children are listed at once and watched before the
/// event is passed on, so a child that execs and exits within a few milliseconds is still seen
/// with its name and start time. A child that forks and exits before the listing runs (tens
/// of microseconds) can still be missed; its cost is in its parent's reaped-children counters.
/// Costs nothing while nothing happens: the thread sleeps in `kevent`.
public final class KernelProcessEventWatcher: ProcessEventSource, @unchecked Sendable {
    // Unchecked: `queue` is a descriptor fixed at init; everything that changes is behind `state`.
    private struct State {
        var watched: Set<Int32> = []
        var handler: (@Sendable (ProcessEvent) -> Void)?
        var running = true
        var thread: Thread?
        /// Events waiting for the delivery queue; one drain is scheduled per non-empty stretch.
        var pending: [ProcessEvent] = []
    }

    private let queue: Int32
    private let state = Mutex(State())
    /// Events are handed on from here, so the event thread goes straight back to `kevent`.
    private let delivery = DispatchQueue(label: "Sightglass process event delivery", qos: .utility)

    /// A watcher; its thread starts with the first `watch`.
    public init() {
        queue = kqueue()
    }

    deinit {
        close(queue)
    }

    /// See `ProcessEventSource`.
    public func setHandler(_ handler: @escaping @Sendable (ProcessEvent) -> Void) {
        state.withLock { $0.handler = handler }
    }

    /// See `ProcessEventSource`.
    public func watch(_ pid: Int32) {
        guard pid > 1, register(pid) else { return }
        startIfNeeded()
    }

    /// See `ProcessEventSource`.
    public func stop() {
        let thread = state.withLock { s -> Thread? in
            s.running = false
            s.watched.removeAll()
            return s.thread
        }
        // Wake the thread with a user event so it sees `running == false`.
        var wake = kevent64_s(ident: 1, filter: Int16(EVFILT_USER), flags: UInt16(EV_ADD | EV_ONESHOT),
                              fflags: UInt32(NOTE_TRIGGER), data: 0, udata: 0, ext: (0, 0))
        _ = kevent64(queue, &wake, 1, nil, 0, 0, nil)
        while thread?.isExecuting == true { usleep(1_000) }
    }

    /// Pids being watched now.
    public var watchedCount: Int { state.withLock { $0.watched.count } }

    private func register(_ pid: Int32) -> Bool {
        let fresh = state.withLock { s -> Bool in
            guard s.running, !s.watched.contains(pid) else { return false }
            s.watched.insert(pid)
            return true
        }
        guard fresh else { return false }
        var change = kevent64_s(ident: UInt64(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ENABLE),
                                fflags: UInt32(NOTE_FORK) | UInt32(NOTE_EXEC) | UInt32(NOTE_EXIT) | UInt32(NOTE_EXITSTATUS),
                                data: 0, udata: 0, ext: (0, 0))
        if kevent64(queue, &change, 1, nil, 0, 0, nil) != 0 {
            state.withLock { _ = $0.watched.remove(pid) }
            return false
        }
        return true
    }

    private func startIfNeeded() {
        let start = state.withLock { s -> Bool in
            guard s.thread == nil, s.running else { return false }
            let t = Thread { [weak self] in self?.loop() }
            // A child that execs and exits in a millisecond is reaped soon after: the listing
            // must run before that, so this thread wakes at a higher priority than the rest.
            t.qualityOfService = .userInitiated
            t.name = "Sightglass process events"
            s.thread = t
            return true
        }
        if start { state.withLock { $0.thread }?.start() }
    }

    private func loop() {
        var events = [kevent64_s](repeating: kevent64_s(), count: 64)
        while state.withLock({ $0.running }) {
            let n = kevent64(queue, nil, 0, &events, Int32(events.count), 0, nil)
            if n < 0 { if errno == EINTR { continue }; break }
            guard state.withLock({ $0.running }) else { break }
            let handler = state.withLock { $0.handler }
            var out: [ProcessEvent] = []
            // Forks first, across the whole batch: listing children is the race against reaping.
            let now = Date()
            for e in events.prefix(Int(n)) where e.filter == Int16(EVFILT_PROC) && e.fflags & UInt32(NOTE_FORK) != 0 {
                for child in ProcessIdentityReader.children(of: Int32(e.ident)) where !state.withLock({ $0.watched.contains(child) }) {
                    let watching = register(child)
                    guard let identity = ProcessIdentityReader.read(child, seenAt: now) else { continue }
                    out.append(.spawned(identity))
                    if !watching, !ProcessIdentityReader.isAlive(child, startTimeMicroseconds: identity.startTimeMicroseconds) {
                        out.append(.exited(pid: child, at: now, status: nil))
                    }
                }
            }
            for e in events.prefix(Int(n)) where e.filter == Int16(EVFILT_PROC) {
                let pid = Int32(e.ident)
                if e.fflags & UInt32(NOTE_EXEC) != 0, let identity = ProcessIdentityReader.read(pid, seenAt: now) {
                    out.append(.exec(identity))
                }
                if e.fflags & UInt32(NOTE_EXIT) != 0 {
                    state.withLock { _ = $0.watched.remove(pid) }
                    // With NOTE_EXITSTATUS the event carries a wait status word, not the exit code.
                    out.append(.exited(pid: pid, at: now, status: WaitStatus.exitCode(Int32(truncatingIfNeeded: e.data))))
                }
            }
            guard let handler, !out.isEmpty else { continue }
            let schedule = state.withLock { s -> Bool in
                let wasEmpty = s.pending.isEmpty
                s.pending.append(contentsOf: out)
                return wasEmpty
            }
            if schedule {
                delivery.async { [weak self] in
                    guard let self else { return }
                    while true {
                        let batch = self.state.withLock { s -> [ProcessEvent] in defer { s.pending.removeAll() }; return s.pending }
                        if batch.isEmpty { return }
                        for event in batch { handler(event) }
                    }
                }
            }
        }
    }
}
