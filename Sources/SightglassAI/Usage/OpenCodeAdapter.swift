import Foundation
import SightglassEngine

/// What `opencode stats --json` prints, the parts Sightglass reads.
public enum OpenCodeStatsParser {
    /// Token totals as OpenCode counts them for the range asked; nil when the answer is not stats JSON
    /// or lacks one of the counts: a count OpenCode did not print is unknown, not 0.
    public static func totals(_ data: Data) -> (totals: TokenTotals, sessions: Int)? {
        struct Stats: Decodable {
            struct Tokens: Decodable {
                struct Cache: Decodable { var read: Int?; var write: Int? }
                var input: Int?; var output: Int?; var reasoning: Int?; var cache: Cache?
            }
            var sessions: Int?; var steps: Int?; var tokens: Tokens?
        }
        guard let s = try? JSONDecoder().decode(Stats.self, from: data), let t = s.tokens,
              let steps = s.steps, let input = t.input, let output = t.output, let reasoning = t.reasoning,
              let cacheRead = t.cache?.read, let cacheWrite = t.cache?.write else { return nil }
        // Reasoning tokens are billed as output.
        let totals = TokenTotals(messages: steps, inputTokens: input, outputTokens: output + reasoning,
                                 cacheReadTokens: cacheRead, cacheWriteTokens: cacheWrite)
        return (totals, s.sessions ?? 0)
    }
}

/// OpenCode: token use as OpenCode itself counts it, from its documented `opencode stats --json`
/// (run with `--standalone`, so no background service is left running). OpenCode has no plan
/// limit of its own: it uses the providers' keys, so the limit is a dash with that reason.
public actor OpenCodeAdapter: CodingToolAdapter, InstallProbing {
    public nonisolated let tool = CodingTool.openCode
    private let runner: any ToolCommandRunning
    private let locate: @Sendable () -> String?
    private let dataFolder: String
    /// Seconds between runs of the command.
    public let interval: TimeInterval
    private var cached: (at: Date, usage: ToolUsage)?

    /// An adapter; the defaults find `opencode` on this Mac.
    public init(home: String = NSHomeDirectory(), runner: any ToolCommandRunning = ProcessCommandRunner(),
                locate: @escaping @Sendable () -> String? = { ToolLocator.find("opencode") ?? ToolLocator.find("opencode", path: NSHomeDirectory() + "/.opencode/bin") },
                interval: TimeInterval = 300) {
        self.runner = runner; self.locate = locate; self.interval = interval
        dataFolder = home + "/.local/share/opencode"
    }

    /// Whether OpenCode's data folder exists; reads no file.
    public nonisolated func isInstalled() -> Bool { FileManager.default.fileExists(atPath: dataFolder) }

    public func read(now: Date, timeZone: TimeZone) async throws -> ToolUsage {
        if let cached, now.timeIntervalSince(cached.at) < interval, now >= cached.at { return cached.usage }
        guard let opencode = locate() else {
            return .notInstalled(tool, looked: ["opencode on PATH", "~/.opencode/bin"], at: now)
        }
        var estimates: [UsageEstimate] = []
        var problem: String?
        var failed = false
        let calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = timeZone; return c }()
        for (window, days, start) in [(UsageWindowKind.today, 0, calendar.startOfDay(for: now)),
                                      (.last7Days, 7, now.addingTimeInterval(-7 * 86_400))] {
            do {
                let out = try await runner.run(opencode, ["stats", "--standalone", "--days", String(days), "--json"],
                                               input: nil, done: nil, timeout: 15)
                // A failed run's output is not figures, whatever it printed.
                if out.status != 0 {
                    problem = "opencode stats ended with status \(out.status)"
                    failed = true
                } else if let parsed = OpenCodeStatsParser.totals(out.stdout) {
                    estimates.append(UsageEstimate(window: window, start: start, end: now, totals: .measured(parsed.totals)))
                } else {
                    problem = "opencode stats gave no figures"
                }
            } catch {
                problem = "opencode could not be started"
            }
        }
        let usage = ToolUsage(tool: tool, installed: true, source: .toolCLI, limits: [],
                              limitsUnavailableReason: "OpenCode has no plan limit of its own; it uses your providers' keys",
                              estimates: estimates, estimatesUnavailableReason: estimates.isEmpty ? problem : nil, plan: nil,
                              agentSessionIDs: [], readAt: now, files: [], notes: problem.map { [$0] } ?? [])
        // A failed run is not kept for the interval: the next read asks again.
        if !failed { cached = (now, usage) }
        return usage
    }
}
