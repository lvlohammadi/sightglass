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

/// An adapter that can tell whether its tool is installed without reading any of its files.
public protocol InstallProbing: Sendable {
    /// True when the tool's folders or app exist. Checks existence only.
    func isInstalled() -> Bool
}

extension ClaudeCodeAdapter: InstallProbing {}
extension CodexAdapter: InstallProbing {}
extension CursorAdapter: InstallProbing {}

/// How usage figures are judged.
public struct UsagePolicy: Sendable, Equatable {
    /// A limit figure older than this is stale (PRD 7.6: every figure shows its age).
    public var maxAge: TimeInterval
    /// An adapter that takes longer is abandoned for this read and its last result marked stale.
    public var adapterTimeout: Duration

    /// 15 minutes and 25 seconds: longer than the Codex command's own 20-second timeout, so a
    /// slow first answer from `codex app-server` is waited for instead of cut off as "unknown".
    public init(maxAge: TimeInterval = 15 * 60, adapterTimeout: Duration = .seconds(25)) {
        self.maxAge = maxAge; self.adapterTimeout = adapterTimeout
    }
}

/// Runs every adapter in isolation and keeps each tool's last good result for "stale since".
public actor CodingToolUsageReader {
    private let adapters: [any CodingToolAdapter]
    private let gate: SignInGate
    private let policy: UsagePolicy
    private let consent: @Sendable (CodingTool) -> Bool
    private var lastGood: [CodingTool: ToolUsage] = [:]
    private var lastConsent: [CodingTool: Bool] = [:]

    /// A reader over `adapters`; the default reads Claude Code, Codex and Cursor from this Mac.
    /// `consent` says whether the owner allowed a tool's files to be read; a tool without it is
    /// never read (its card shows why). The default reads the owner's choice from user defaults.
    public init(adapters: [any CodingToolAdapter] = CodingToolUsageReader.defaultAdapters(),
                gate: SignInGate = SignInGate(), policy: UsagePolicy = UsagePolicy(),
                consent: @escaping @Sendable (CodingTool) -> Bool = { AIUsageSettings.localFilesAllowed($0) }) {
        self.adapters = adapters; self.gate = gate; self.policy = policy; self.consent = consent
    }

    /// True when a tool's consent changed since the last read, so the next read should not wait.
    public func consentChanged() -> Bool {
        adapters.contains { lastConsent[$0.tool] != consent($0.tool) }
    }

    /// Every coding tool, reading the current user's home folder. The app and `sightglass ai usage`
    /// both use this list, so a tool added here shows in both.
    public static func defaultAdapters(home: String = NSHomeDirectory(), policy: UsagePolicy = UsagePolicy(),
                                       codexCLI: CodexCLISource = CodexCLISource()) -> [any CodingToolAdapter] {
        [ClaudeCodeAdapter(home: home, maxAge: policy.maxAge),
         CodexAdapter(home: home, maxAge: policy.maxAge, cli: codexCLI),
         CursorAdapter(home: home),
         OpenCodeAdapter(home: home)]
    }

    /// One read of every tool. `agents` come from `SightglassDeveloper` and are linked by tool.
    public func read(now: Date, timeZone: TimeZone = .current, agents: [AgentSession] = []) async -> [ToolUsage] {
        let timeout = policy.adapterTimeout
        var allowed = Set<CodingTool>()
        for adapter in adapters {
            let ok = consent(adapter.tool)
            lastConsent[adapter.tool] = ok
            if ok { allowed.insert(adapter.tool) } else { lastGood[adapter.tool] = nil }
        }
        let results = await withTaskGroup(of: (CodingTool, Result<ToolUsage, Error>?).self) { group in
            for adapter in adapters where allowed.contains(adapter.tool) {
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
            guard allowed.contains(tool) else {
                let installed = (adapter as? any InstallProbing)?.isInstalled() ?? true
                var usage = ToolUsage.notAllowed(tool, installed: installed, at: now)
                usage.agentSessionIDs = agents.filter { tool.agentKeys.contains($0.toolKey) }.map(\.id).sorted()
                out.append(usage)
                continue
            }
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
            e.totals = .unavailable(String(localized: "Stale since \(AITime.clock(usage.readAt)): \(reason.lowercasedFirst)", bundle: .sightglass))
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
