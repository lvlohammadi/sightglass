import Foundation
import Synchronization
import SightglassDeveloper
import SightglassEngine

/// Reads one coding tool's local files. Each tool is its own adapter, so one breaking
/// (a changed file format, a slow disk) does not affect the others.
public protocol CodingToolAdapter: Sendable {
    /// The tool.
    var tool: CodingTool { get }
    /// Reads the tool's local files at `now`. "Today" is counted in `timeZone`.
    func read(now: Date, timeZone: TimeZone) async throws -> ToolUsage
}

/// How usage figures are judged.
public struct UsagePolicy: Sendable, Equatable {
    /// A limit figure older than this is stale (PRD 7.6: every figure shows its age).
    public var maxAge: TimeInterval
    /// An adapter that takes longer is abandoned for this read and its last result marked stale.
    public var adapterTimeout: Duration

    /// 15 minutes and 10 seconds.
    public init(maxAge: TimeInterval = 15 * 60, adapterTimeout: Duration = .seconds(10)) {
        self.maxAge = maxAge; self.adapterTimeout = adapterTimeout
    }
}

/// Runs every adapter in isolation and keeps each tool's last good result for "stale since".
public actor CodingToolUsageReader {
    private let adapters: [any CodingToolAdapter]
    private let gate: SignInGate
    private let policy: UsagePolicy
    private var lastGood: [CodingTool: ToolUsage] = [:]

    /// A reader over `adapters`; the default reads Claude Code, Codex and Cursor from this Mac.
    public init(adapters: [any CodingToolAdapter] = CodingToolUsageReader.defaultAdapters(),
                gate: SignInGate = SignInGate(), policy: UsagePolicy = UsagePolicy()) {
        self.adapters = adapters; self.gate = gate; self.policy = policy
    }

    /// Claude Code, Codex and Cursor, reading the current user's home folder.
    public static func defaultAdapters(home: String = NSHomeDirectory(), policy: UsagePolicy = UsagePolicy()) -> [any CodingToolAdapter] {
        [ClaudeCodeAdapter(home: home, maxAge: policy.maxAge),
         CodexAdapter(home: home, maxAge: policy.maxAge, cli: CodexCLISource()),
         CursorAdapter(home: home)]
    }

    /// One read of every tool. `agents` come from `SightglassDeveloper` and are linked by tool.
    public func read(now: Date, timeZone: TimeZone = .current, agents: [AgentSession] = []) async -> [ToolUsage] {
        let timeout = policy.adapterTimeout
        let results = await withTaskGroup(of: (CodingTool, Result<ToolUsage, Error>?).self) { group in
            for adapter in adapters {
                group.addTask {
                    let outcome = await Self.withTimeout(timeout) {
                        do { return Result<ToolUsage, Error>.success(try await adapter.read(now: now, timeZone: timeZone)) }
                        catch { return .failure(error) }
                    }
                    return (adapter.tool, outcome)
                }
            }
            var collected: [CodingTool: Result<ToolUsage, Error>?] = [:]
            for await (tool, outcome) in group { collected[tool] = outcome }
            return collected
        }

        var out: [ToolUsage] = []
        for adapter in adapters {
            let tool = adapter.tool
            var usage: ToolUsage
            switch results[tool] ?? nil {
            case .success(let fresh)?:
                usage = fresh
                lastGood[tool] = fresh
            case .failure(let error)?:
                usage = staleCopy(tool, reason: "The last read failed: \(error)", now: now)
            case nil:
                usage = staleCopy(tool, reason: "The last read took longer than \(timeout)", now: now)
            }
            if case .limits(let exact) = await gate.limits(for: tool, now: now) {
                usage.limits = exact
                usage.source = .signIn
                usage.limitsUnavailableReason = nil
            }
            usage.agentSessionIDs = agents.filter { tool.agentKeys.contains($0.toolKey) }.map(\.id).sorted()
            out.append(usage)
        }
        return out
    }

    /// The last good result with every limit marked stale, or a failure when there is none.
    private func staleCopy(_ tool: CodingTool, reason: String, now: Date) -> ToolUsage {
        guard var usage = lastGood[tool] else { return .failed(tool, reason: reason, at: now) }
        usage.limits = usage.limits.map { window in
            var w = window
            w.used = window.used.failed(reason, now: now)
            w.countdownSeconds = LimitArithmetic.countdown(to: window.resetsAt, now: now)
            return w
        }
        usage.estimates = usage.estimates.map { e in
            var e = e
            e.totals = .unavailable("Stale since \(AITime.clock(usage.readAt)): \(reason.lowercasedFirst)")
            return e
        }
        usage.notes.append(reason)
        usage.readAt = now
        return usage
    }

    /// `operation`'s result, or nil if it takes longer than `limit`.
    ///
    /// Not a task group: a group waits for every child before it returns, and blocking file
    /// reads do not stop when cancelled. The abandoned operation finishes in the background
    /// and its result is dropped.
    static func withTimeout<T: Sendable>(_ limit: Duration, _ operation: @escaping @Sendable () async -> T) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let once = ResumeOnce(continuation)
            let work = Task { once.resume(await operation()) }
            Task {
                try? await Task.sleep(for: limit)
                if once.resume(nil) { work.cancel() }
            }
        }
    }
}

/// Resumes a continuation exactly once, from whichever side gets there first.
final class ResumeOnce<T: Sendable>: Sendable {
    private let state: Mutex<CheckedContinuation<T, Never>?>

    init(_ continuation: CheckedContinuation<T, Never>) { state = Mutex(continuation) }

    /// Resumes with `value` if nothing resumed yet; returns true if this call did.
    @discardableResult
    func resume(_ value: T) -> Bool {
        guard let continuation = state.withLock({ c -> CheckedContinuation<T, Never>? in
            let taken = c
            c = nil
            return taken
        }) else { return false }
        continuation.resume(returning: value)
        return true
    }
}
