import Foundation
import Synchronization
import SightglassEngine

/// What Codex's own app server reports about the plan: `account/rateLimits/read` and `account/usage/read`.
public struct CodexCLIReport: Sendable, Equatable {
    /// One limit window.
    public struct Window: Sendable, Equatable {
        /// "primary" or "secondary".
        public var slot: String
        /// 0…100, as Codex reports it.
        public var usedPercent: Double
        /// Window length in minutes.
        public var windowMinutes: Double?
        /// When it resets.
        public var resetsAt: Date?
    }

    /// Tokens the vendor counted on one day (`dailyUsageBuckets`).
    public struct Day: Sendable, Equatable, Codable {
        /// "2026-11-17", the vendor's calendar day.
        public var date: String
        /// Tokens counted that day.
        public var tokens: Int

        /// A day.
        public init(date: String, tokens: Int) { self.date = date; self.tokens = tokens }
    }

    /// "plus", "pro" …
    public var plan: String?
    /// The plan's windows.
    public var windows: [Window]
    /// Per-day token counts, oldest first; empty when the usage read failed.
    public var days: [Day]
}

/// Parses the app server's JSON-RPC answers (one JSON object per line).
public enum CodexCLIParser {
    /// Request ids used by `CodexCLISource`.
    static let rateLimitsID = 2, usageID = 3

    /// The report, or why there is none. Only the answers to ids 2 and 3 are read.
    public static func parse(_ output: Data) throws -> CodexCLIReport {
        struct Line: Decodable { var id: Int?; var result: Result?; var error: RPCError? }
        struct RPCError: Decodable { var message: String? }
        struct Result: Decodable {
            var rateLimits: Snapshot?
            var dailyUsageBuckets: [Bucket]?
        }
        struct Snapshot: Decodable { var primary: Window?; var secondary: Window?; var planType: String? }
        struct Window: Decodable { var usedPercent: Double?; var windowDurationMins: Double?; var resetsAt: Double? }
        struct Bucket: Decodable { var startDate: String?; var tokens: Int? }

        var limits: Snapshot?
        var buckets: [Bucket]?
        var problem: String?
        for raw in output.split(separator: 0x0A) {
            guard let line = try? JSONDecoder().decode(Line.self, from: Data(raw)), let id = line.id else { continue }
            if let e = line.error { if id == rateLimitsID { problem = e.message ?? "Codex refused the request" }; continue }
            if id == rateLimitsID { limits = line.result?.rateLimits }
            if id == usageID { buckets = line.result?.dailyUsageBuckets }
        }
        guard let limits else {
            throw SourceError(problem.map { "Codex answered: \($0)" } ?? "Codex's app server gave no rate limits")
        }
        var windows: [CodexCLIReport.Window] = []
        for (slot, w) in [("primary", limits.primary), ("secondary", limits.secondary)] {
            guard let w, let used = w.usedPercent else { continue }
            windows.append(.init(slot: slot, usedPercent: used, windowMinutes: w.windowDurationMins,
                                 resetsAt: w.resetsAt.map { Date(timeIntervalSince1970: $0) }))
        }
        let days = (buckets ?? []).compactMap { b -> CodexCLIReport.Day? in
            guard let d = b.startDate, let t = b.tokens, t >= 0 else { return nil }
            return .init(date: d, tokens: t)
        }
        return CodexCLIReport(plan: limits.planType, windows: windows, days: days)
    }

    /// True once the answers to both requests are in the output.
    static func complete(_ output: Data) -> Bool {
        struct Line: Decodable { var id: Int? }
        var seen = Set<Int>()
        for raw in output.split(separator: 0x0A) {
            if let id = (try? JSONDecoder().decode(Line.self, from: Data(raw)))?.id { seen.insert(id) }
        }
        return seen.contains(rateLimitsID) && seen.contains(usageID)
    }
}

/// Settings keys shared by the app and the module.
public enum AIUsageSettings {
    /// Whether Sightglass may run `codex app-server` to read the plan's limits (off by default).
    public static let codexCLIKey = "ai.codexCLI.on.v1"

    /// Where the owner's answer to "read this tool's usage files?" is kept. Absent until asked.
    public static func localFilesKey(_ tool: CodingTool) -> String { "ai.localFiles.\(tool.rawValue).v1" }

    /// True only when the owner allowed Sightglass to read `tool`'s usage files.
    public static func localFilesAllowed(_ tool: CodingTool, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: localFilesKey(tool))
    }
}

/// Asks the installed `codex` for the plan's limits through its app server, on a slow schedule.
///
/// Runs only when switched on, only when `codex` is installed, at most every `interval`
/// seconds, at background priority, with a timeout. Codex makes the network request itself,
/// with its own sign-in; Sightglass sees only the answer. Output is never logged.
public actor CodexCLISource {
    private let runner: any ToolCommandRunning
    private let locate: @Sendable () -> String?
    private let isOn: @Sendable () -> Bool
    /// Seconds between runs.
    public let interval: TimeInterval
    /// Seconds before a run is stopped.
    public let timeout: Double
    private var last: (at: Date, result: Result<CodexCLIReport, SourceError>)?

    /// A source; the defaults find `codex` on this Mac and read the switch from user defaults.
    public init(runner: any ToolCommandRunning = ProcessCommandRunner(),
                locate: @escaping @Sendable () -> String? = { ToolLocator.find("codex") },
                isOn: @escaping @Sendable () -> Bool = { UserDefaults.standard.bool(forKey: AIUsageSettings.codexCLIKey) },
                interval: TimeInterval = 300, timeout: Double = 20) {
        self.runner = runner; self.locate = locate; self.isOn = isOn; self.interval = interval; self.timeout = timeout
    }

    /// Whether the owner switched it on.
    public var enabled: Bool { isOn() }

    /// The latest report with the time it was read; runs the command when the last run is older than `interval`.
    /// Nil when switched off or not installed.
    public func report(now: Date, force: Bool = false) async -> (at: Date, result: Result<CodexCLIReport, SourceError>)? {
        guard force || isOn() else { last = nil; return nil }
        if !force, let last, now.timeIntervalSince(last.at) < interval, now >= last.at { return last }
        guard let codex = locate() else { return nil }
        let requests = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"sightglass","version":"\#(SightglassVersion.current)"}}}"#,
            #"{"jsonrpc":"2.0","method":"initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"account/usage/read","params":{}}"#,
        ].joined(separator: "\n") + "\n"
        let result: Result<CodexCLIReport, SourceError>
        do {
            let out = try await runner.run(codex, ["app-server"], input: Data(requests.utf8), done: CodexCLIParser.complete, timeout: timeout)
            result = Result { try CodexCLIParser.parse(out.stdout) }.mapError { ($0 as? SourceError) ?? SourceError("\($0)") }
        } catch {
            result = .failure(SourceError("codex could not be started"))
        }
        let entry = (at: now, result: result)
        last = entry
        return entry
    }
}
