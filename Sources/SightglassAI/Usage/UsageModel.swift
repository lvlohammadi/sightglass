import Foundation
import SightglassEngine

/// A coding tool whose usage Sightglass reads.
public enum CodingTool: String, Sendable, Codable, CaseIterable, Comparable {
    case claudeCode = "claude-code"
    case codex
    case cursor
    case openCode = "opencode"

    /// The name shown to people.
    public var displayName: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .cursor: "Cursor"
        case .openCode: "OpenCode"
        }
    }

    /// The engine's owner keys of this tool's agent sessions (`SightglassDeveloper`).
    public var agentKeys: Set<String> {
        switch self {
        case .claudeCode: ["claude-code"]
        case .codex: ["codex"]
        case .cursor: ["cursor-agent"]
        case .openCode: ["opencode"]
        }
    }

    public static func < (a: CodingTool, b: CodingTool) -> Bool {
        allCases.firstIndex(of: a) ?? 0 < allCases.firstIndex(of: b) ?? 0
    }
}

/// Where a tool's figures came from.
public enum UsageSource: String, Sendable, Codable, Equatable {
    /// The tool's own command answered (Codex: `codex app-server`). Measured at the read.
    case toolCLI = "tool-cli"
    /// The windows Claude Code handed to Sightglass's status-line relay. Measured when written.
    case statusLine = "status-line"
    /// The tool wrote its limit window and reset time to a local file.
    case localLimitFile = "local-limit-file"
    /// Only usage logs exist; figures are estimates with no limit and no countdown.
    case usageLogs = "usage-logs"
    /// Asked the vendor with the tool's stored sign-in (per-tool opt-in, off by default).
    case signIn = "sign-in"
    /// Nothing usable was found.
    case none
}

/// One limit window as the tool itself reported it.
public struct LimitWindow: Sendable, Codable, Equatable, Identifiable {
    /// Stable key, such as "five-hour", "weekly" or "weekly:Fable".
    public var id: String
    /// "5-hour", "Weekly", "Weekly (Fable)".
    public var label: String
    /// Length of the window in seconds, when the tool states it.
    public var lengthSeconds: Double?
    /// Share of the limit used, 0...1, with its age. Measured: the tool's own figure.
    public var used: Aged<Double>
    /// When the window resets, as the tool wrote it.
    public var resetsAt: Date?
    /// Seconds until `resetsAt`. Measured while the reset is ahead; unavailable once it has passed.
    public var countdownSeconds: Reading<Double>
    /// Whether the tool marks this window as the one currently binding, if it says.
    public var isActive: Bool?

    /// A window. `countdownSeconds` is derived with `LimitArithmetic.countdown`.
    public init(id: String, label: String, lengthSeconds: Double?, used: Aged<Double>, resetsAt: Date?,
                countdownSeconds: Reading<Double>, isActive: Bool? = nil) {
        self.id = id; self.label = label; self.lengthSeconds = lengthSeconds; self.used = used
        self.resetsAt = resetsAt; self.countdownSeconds = countdownSeconds; self.isActive = isActive
    }
}

/// Token and message counts over a window.
public struct TokenTotals: Sendable, Codable, Equatable {
    /// Model responses (Claude Code: distinct API messages; Codex: turns whose token total grew).
    public var messages: Int
    /// Input tokens not read from or written to the prompt cache.
    public var inputTokens: Int
    /// Output tokens, reasoning included where the tool counts it there.
    public var outputTokens: Int
    /// Input tokens read from the prompt cache.
    public var cacheReadTokens: Int
    /// Input tokens written to the prompt cache.
    public var cacheWriteTokens: Int

    /// No usage.
    public static let zero = TokenTotals(messages: 0, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheWriteTokens: 0)

    /// Totals.
    public init(messages: Int, inputTokens: Int, outputTokens: Int, cacheReadTokens: Int, cacheWriteTokens: Int) {
        self.messages = messages; self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens; self.cacheWriteTokens = cacheWriteTokens
    }

    /// Every token counted, cache included.
    public var totalTokens: Int { inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens }

    static func + (a: TokenTotals, b: TokenTotals) -> TokenTotals {
        TokenTotals(messages: a.messages + b.messages, inputTokens: a.inputTokens + b.inputTokens,
                    outputTokens: a.outputTokens + b.outputTokens, cacheReadTokens: a.cacheReadTokens + b.cacheReadTokens,
                    cacheWriteTokens: a.cacheWriteTokens + b.cacheWriteTokens)
    }
}

/// Which stretch of time an estimate covers.
public enum UsageWindowKind: String, Sendable, Codable, CaseIterable {
    /// From the first message after a gap of five hours, for five hours: how Claude Code's
    /// and Codex's 5-hour windows behave. Its start is an estimate; no reset is shown.
    case currentBlock = "current-block"
    /// Since local midnight in the Mac's time zone.
    case today
    /// The last 7 × 24 hours.
    case last7Days = "last-7-days"
}

/// Usage counted from a tool's local logs. Always an estimate: the logs cover this Mac only,
/// while the vendor's limit counts every device, and the logs carry no limit.
public struct UsageEstimate: Sendable, Codable, Equatable {
    /// The window.
    public var window: UsageWindowKind
    /// Start of the window (inclusive).
    public var start: Date
    /// End of the window (exclusive): the read time.
    public var end: Date
    /// Totals, `.estimated`; unavailable when the logs could not be read.
    public var totals: Reading<TokenTotals>
    /// Totals per model, where the logs name it.
    public var byModel: [String: TokenTotals]
    /// Time of the newest log entry counted.
    public var newestEntry: Date?
    /// Cursor only: requests whose AI-written code Cursor tracked locally. Nil for other tools.
    public var codeRequests: Reading<Int>? = nil
    /// Cursor only: `codeRequests` per model.
    public var codeRequestsByModel: [String: Int]? = nil

    /// An estimate.
    public init(window: UsageWindowKind, start: Date, end: Date, totals: Reading<TokenTotals>, byModel: [String: TokenTotals] = [:],
                newestEntry: Date? = nil, codeRequests: Reading<Int>? = nil, codeRequestsByModel: [String: Int]? = nil) {
        self.window = window; self.start = start; self.end = end; self.totals = totals; self.byModel = byModel
        self.newestEntry = newestEntry; self.codeRequests = codeRequests; self.codeRequestsByModel = codeRequestsByModel
    }
}

/// Everything known about one coding tool's usage at one read.
public struct ToolUsage: Sendable, Codable, Equatable, Identifiable {
    /// The tool.
    public var tool: CodingTool
    /// The tool's id.
    public var id: String { tool.rawValue }
    /// Whether the tool's files were found on this Mac.
    public var installed: Bool
    /// Where `limits` came from; `.usageLogs` when only `estimates` exist.
    public var source: UsageSource
    /// Limit windows as the tool reported them. Empty when the tool writes none locally.
    public var limits: [LimitWindow]
    /// Why `limits` is empty, in plain words.
    public var limitsUnavailableReason: String?
    /// Usage counted from local logs, one per window.
    public var estimates: [UsageEstimate]
    /// Why `estimates` is empty.
    public var estimatesUnavailableReason: String?
    /// The plan or tier as written locally ("max", "plus", "pro").
    public var plan: String?
    /// Running agent sessions of this tool, from `SightglassDeveloper` (linked, not detected here).
    public var agentSessionIDs: [String]
    /// When this read happened.
    public var readAt: Date
    /// What local files were read, so the figures can be checked by hand.
    public var files: [String]
    /// Facts worth stating next to the figures.
    public var notes: [String]
    /// Tokens the vendor itself counted per day, from the tool's own command (Codex). Measured.
    public var vendorDailyTokens: [CodexCLIReport.Day] = []
    /// When `vendorDailyTokens` was read.
    public var vendorDailyTokensReadAt: Date? = nil

    /// A usage record.
    public init(tool: CodingTool, installed: Bool, source: UsageSource, limits: [LimitWindow], limitsUnavailableReason: String?,
                estimates: [UsageEstimate], estimatesUnavailableReason: String?, plan: String?, agentSessionIDs: [String],
                readAt: Date, files: [String], notes: [String], vendorDailyTokens: [CodexCLIReport.Day] = [],
                vendorDailyTokensReadAt: Date? = nil) {
        self.tool = tool; self.installed = installed; self.source = source; self.limits = limits
        self.limitsUnavailableReason = limitsUnavailableReason; self.estimates = estimates
        self.estimatesUnavailableReason = estimatesUnavailableReason; self.plan = plan; self.agentSessionIDs = agentSessionIDs
        self.readAt = readAt; self.files = files; self.notes = notes
        self.vendorDailyTokens = vendorDailyTokens; self.vendorDailyTokensReadAt = vendorDailyTokensReadAt
    }

    /// A tool with nothing installed: every figure unavailable, never zero.
    public static func notInstalled(_ tool: CodingTool, looked: [String], at date: Date) -> ToolUsage {
        let reason = "\(tool.displayName) is not installed (looked in \(looked.joined(separator: ", ")))"
        return ToolUsage(tool: tool, installed: false, source: .none, limits: [], limitsUnavailableReason: reason,
                         estimates: [], estimatesUnavailableReason: reason, plan: nil, agentSessionIDs: [], readAt: date,
                         files: [], notes: [])
    }

    /// A tool whose files the owner has not allowed Sightglass to read: nothing was read.
    public static func notAllowed(_ tool: CodingTool, installed: Bool, at date: Date) -> ToolUsage {
        let reason = "Reading \(tool.displayName)'s usage files is not allowed yet"
        return ToolUsage(tool: tool, installed: installed, source: .none, limits: [], limitsUnavailableReason: reason,
                         estimates: [], estimatesUnavailableReason: reason, plan: nil, agentSessionIDs: [], readAt: date,
                         files: [], notes: [])
    }

    /// A tool whose adapter failed; the other tools are unaffected.
    public static func failed(_ tool: CodingTool, reason: String, at date: Date) -> ToolUsage {
        ToolUsage(tool: tool, installed: true, source: .none, limits: [], limitsUnavailableReason: reason, estimates: [],
                  estimatesUnavailableReason: reason, plan: nil, agentSessionIDs: [], readAt: date, files: [], notes: [])
    }
}

/// Window and reset arithmetic. Every instant is absolute (UTC); only "today" depends on
/// the calendar, which is injected with its time zone.
public enum LimitArithmetic {
    /// Seconds from `now` to `resetsAt`: measured while ahead, unavailable once passed or unknown.
    public static func countdown(to resetsAt: Date?, now: Date) -> Reading<Double> {
        guard let resetsAt else { return .unavailable(String(localized: "The tool did not write a reset time", bundle: .sightglass)) }
        let remaining = resetsAt.timeIntervalSince(now)
        guard remaining > 0 else { return .unavailable(String(localized: "Reset at \(AITime.clock(resetsAt)); no reading since", bundle: .sightglass)) }
        return .measured(remaining)
    }

    /// Start of the current 5-hour block, or nil when no message falls inside one that is still open.
    ///
    /// A block starts at the first message at or after the end of the previous block and lasts
    /// `length`. This is how the 5-hour windows behave in practice; the vendors do not publish
    /// the exact rule (Claude Code's own reset times fall on odd minutes), so the result is an
    /// estimate and no reset time or countdown is derived from it. `times` must be sorted.
    public static func currentBlockStart(times: [Date], now: Date, length: TimeInterval = 5 * 3600) -> Date? {
        var blockStart: Date?
        for t in times where t <= now {
            if let start = blockStart, t < start.addingTimeInterval(length) { continue }
            blockStart = t
        }
        guard let start = blockStart, now < start.addingTimeInterval(length) else { return nil }
        return start
    }

    /// Local midnight before `now` in `timeZone`.
    public static func startOfDay(_ now: Date, timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.startOfDay(for: now)
    }

    /// The window `kind` at `now`; nil for `.currentBlock` when no block is open.
    public static func window(_ kind: UsageWindowKind, now: Date, timeZone: TimeZone, entryTimes: [Date]) -> DateInterval? {
        switch kind {
        case .currentBlock:
            guard let start = currentBlockStart(times: entryTimes, now: now) else { return nil }
            return DateInterval(start: start, end: now)
        case .today:
            return DateInterval(start: startOfDay(now, timeZone: timeZone), end: now)
        case .last7Days:
            return DateInterval(start: now.addingTimeInterval(-7 * 86_400), end: now)
        }
    }
}
