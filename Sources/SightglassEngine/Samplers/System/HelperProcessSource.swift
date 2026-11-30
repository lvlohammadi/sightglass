import os
import Darwin
import Foundation
import SightglassHelperKit
import Synchronization

/// The process source with the optional privileged helper behind it. Each sweep reads what
/// this user can read; when the helper answers, the processes this user cannot read (root's
/// and other accounts': WindowServer, kernel tasks) join the sweep with their real counters,
/// so attribution measures them instead of leaving them in the unreadable remainder. Without
/// the helper, or when it does not answer, the sweep is exactly the base source's.
public final class HelperProcessSource: ProcessSource {
    /// Asks the helper; nil when it is not installed or does not answer.
    public typealias Fetch = @Sendable (HelperRequest) -> HelperResponse?

    private let base: any ProcessSource
    private let fetch: Fetch
    private let uid: uid_t
    private let now: @Sendable () -> Date
    private struct State { var retryAt: Date?; var requestID = 0; var answering = false }
    private let state = Mutex(State())
    /// After the helper is missing or fails, it is asked again only after this long.
    static let retryInterval: TimeInterval = 60

    public init(base: any ProcessSource, uid: uid_t = getuid(), now: @escaping @Sendable () -> Date = { Date() },
                fetch: @escaping Fetch = { HelperClient.send($0, timeout: 0.5) }) {
        self.base = base; self.uid = uid; self.now = now; self.fetch = fetch
    }

    public func sweep(includeThreads: Bool) -> ProcessSweep {
        let sweep = base.sweep(includeThreads: includeThreads)
        guard sweep.unreadableCount > 0 else { return sweep }
        let id: Int? = state.withLock { state in
            if let retry = state.retryAt, now() < retry { return nil }
            state.requestID += 1
            return state.requestID
        }
        guard let id else { return sweep }
        let response = fetch(HelperRequest(id: id, operation: .otherProcesses, callerUID: uid))
        guard let response, response.error == nil, response.version == HelperProtocol.version, response.id == id,
              let others = response.processes else {
            let wasAnswering = state.withLock { s -> Bool in
                s.retryAt = now().addingTimeInterval(Self.retryInterval)
                defer { s.answering = false }
                return s.answering
            }
            if wasAnswering { Log.helper.notice("The privileged helper stopped answering; reading without it") }
            return sweep
        }
        let wasAnswering = state.withLock { s -> Bool in
            s.retryAt = nil
            defer { s.answering = true }
            return s.answering
        }
        if !wasAnswering { Log.helper.notice("The privileged helper is answering") }
        return Self.merge(sweep, others)
    }

    public func counters(for pid: Int32) -> ProcessCounters? { base.counters(for: pid) }

    /// The sweep with the helper's processes added: those the sweep already holds are kept as
    /// read, every added one comes off the unreadable count.
    static func merge(_ sweep: ProcessSweep, _ others: [HelperProcess]) -> ProcessSweep {
        var merged = sweep
        let present = Set(sweep.processes.map(\.pid))
        var added = 0
        for other in others where !present.contains(other.pid) {
            merged.processes.append(ProcessCounters(
                pid: other.pid, parentPid: other.parentPid, responsiblePid: nil, uid: other.uid,
                startTimeMicroseconds: other.startMicroseconds, name: other.name, executablePath: other.path,
                arguments: nil, workingDirectory: other.workingDirectory, cpuTimeNanoseconds: other.cpuTimeNanoseconds,
                footprintBytes: other.footprintBytes, diskBytesRead: other.diskBytesRead,
                diskBytesWritten: other.diskBytesWritten, energyNanojoules: other.energyNanojoules,
                wakeups: other.wakeups, threadCount: other.threadCount))
            added += 1
        }
        merged.unreadableCount = max(0, sweep.unreadableCount - added)
        return merged
    }
}

/// Whether the helper is installed and answering, for Settings and the coverage statement.
public enum HelperStatus: Equatable, Sendable {
    case notInstalled
    /// Installed (its launchd job exists) but not answering, or answering with an error.
    case notAnswering(String)
    /// Answering, but speaking another protocol version: reinstall from this app.
    case outdated(helper: String)
    case running(version: String)

    public static func current(fetch: (HelperRequest) -> HelperResponse? = { HelperClient.send($0, timeout: 0.5) },
                               installed: Bool = FileManager.default.fileExists(atPath: HelperProtocol.launchdPlist)) -> HelperStatus {
        guard let response = fetch(HelperRequest(id: 1, operation: .hello)) else {
            return installed ? .notAnswering("No answer on its socket") : .notInstalled
        }
        // An older helper refuses this version's requests, with its own version on the refusal.
        guard response.version == HelperProtocol.version else {
            return .outdated(helper: response.helperVersion ?? "protocol \(response.version)")
        }
        if let error = response.error { return .notAnswering(error) }
        return .running(version: response.helperVersion ?? "?")
    }
}
