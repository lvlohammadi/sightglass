import Foundation
import SightglassEngine
import SightglassHistory

/// The `insights`, `why` and `alerts` commands of the `sightglass` tool. They read the history
/// database the app records (read-only) and never sample on their own.
public enum InsightsCLI {
    /// Commands this module answers.
    public static let commands: Set<String> = ["insights", "why", "alerts"]

    /// Rows for the tool's help table, as (name, summary).
    public static let commandTable: [(name: String, summary: String)] = [
        ("insights", "Findings from recorded history: who used what, when, with the numbers (sightglass insights --help)"),
        ("why", "Why is it slow, hot, draining or filling: a cause chain of measured facts"),
        ("alerts", "Alert rules replayed over recorded history: how often each would have fired"),
    ]

    static let help = """
    Usage: sightglass insights [--lookback <min>] [--folder <path>]... [--at <time>] [--db <path>] [--json]
           sightglass why [slow|hot|battery|disk] [--at <time>] [--db <path>] [--json]
           sightglass alerts [--rules <file.json>] [--days <n>] [--at <time>] [--db <path>] [--json]

      --db <path>      History database (default: the app's, \(CLIUsage.tilde(HistoryConfiguration.defaultFileURL.path)))
      --at <time>      Evaluate as of this ISO 8601 time instead of now
      --lookback <min> insights: minutes of history the rules look back over (default 60)
      --folder <path>  insights: measure the worktrees and dependency folders under this folder now,
                       so idle-cost can judge the disk they hold (repeatable; nothing is measured without it)
      --rules <file>   alerts: a JSON array of alert rules (default: the built-in example rules)
      --days <n>       alerts: days to replay (default 7)
      --json           Machine-readable output
      -h, --help       Show this help

    Every finding names who, gives the numbers and the stretch of history behind them.
    Forecasts and inferences are marked ≈. Nothing is sampled: only recorded history is read,
    plus the folder sizes --folder asks for.
    """

    /// The help of one command of the family: insights, why (any question) or alerts.
    static func help(for command: String) -> String {
        let names = commandTable.map(\.name)
        guard names.contains(command) else { return help }
        var text = CLIUsage.subcommandHelp(help, command: command, siblings: names)
        if let summary = commandTable.first(where: { $0.name == command })?.summary {
            // The family's help has no summary line per command: put the table's under the usage line.
            var lines = text.components(separatedBy: "\n")
            lines.insert(contentsOf: ["", "  " + summary.replacingOccurrences(of: " (sightglass insights --help)", with: "")], at: 1)
            text = lines.joined(separator: "\n")
        }
        return text
    }

    struct Options {
        struct Problem: Error { var message: String }
        var command = ""
        var json = false
        var database: URL = HistoryConfiguration.defaultFileURL
        var at: Date?
        var lookbackMinutes: Double = 60
        var rules: URL?
        var days: Double = 7
        var questions: [WhyQuestion] = []
        var folders: [String] = []

        static func parse(_ arguments: [String]) throws -> Options {
            var o = Options()
            var rest = arguments[...]
            o.command = rest.popFirst() ?? ""
            func value(_ flag: String) throws -> String {
                guard let v = rest.popFirst() else { throw Problem(message: "\(flag) needs a value") }
                return v
            }
            while let arg = rest.popFirst() {
                switch arg {
                case "--json": o.json = true
                case "--db": o.database = URL(fileURLWithPath: (try value(arg) as NSString).expandingTildeInPath)
                case "--at":
                    let text = try value(arg)
                    guard let date = JSONOutput.date(text) ?? ISO8601DateFormatter().date(from: text) else {
                        throw Problem(message: "--at needs an ISO 8601 time such as 2026-11-29T07:30:00Z")
                    }
                    o.at = date
                case "--lookback":
                    guard let m = Double(try value(arg)), m >= 5, m <= 1_440 else { throw Problem(message: "--lookback takes 5 to 1440 minutes") }
                    o.lookbackMinutes = m
                case "--folder":
                    let path = try value(arg)
                    if let problem = CLIUsage.folderProblem(arg, path) { throw Problem(message: problem) }
                    o.folders.append((path as NSString).expandingTildeInPath)
                case "--rules": o.rules = URL(fileURLWithPath: (try value(arg) as NSString).expandingTildeInPath)
                case "--days":
                    guard let d = Double(try value(arg)), d > 0, d <= 90 else { throw Problem(message: "--days takes 1 to 90") }
                    o.days = d
                default:
                    if o.command == "why", let q = WhyQuestion(rawValue: arg) { o.questions.append(q); continue }
                    throw Problem(message: "unknown option \(arg)")
                }
            }
            return o
        }
    }

    /// Measures the worktrees and dependency folders under some folders, for `--folder`. The
    /// tool passes one built from the developer and packages modules; Insights measures nothing itself.
    public typealias DiskHoldingSource = @Sendable (_ folders: [String]) async -> [DiskHolding]

    /// Runs `arguments` (command first) and returns the exit status.
    public static func run(_ arguments: [String], diskHoldings: DiskHoldingSource = { _ in [] }) async -> Int32 {
        if arguments.contains("--help") || arguments.contains("-h") {
            print(help(for: arguments.first ?? "insights"))
            return 0
        }
        do {
            let options = try Options.parse(arguments)
            guard FileManager.default.fileExists(atPath: options.database.path) else {
                FileHandle.standardError.write(Data("""
                sightglass: no recorded history at \(options.database.path).
                The app records history while it runs; pass --db to read another file.\n
                """.utf8))
                return 1
            }
            let reader = try HistoryReader(configuration: HistoryConfiguration(fileURL: options.database, checkIntegrityOnOpen: false))
            let now = options.at ?? Date()
            switch options.command {
            case "why": try await why(options, reader, now)
            case "alerts": try await alerts(options, reader, now)
            default: try await insights(options, reader, now, holdings: options.folders.isEmpty ? [] : await diskHoldings(options.folders))
            }
            return 0
        } catch let problem as Options.Problem {
            FileHandle.standardError.write(Data(CLIUsage.error(problem.message, command: arguments.first).utf8))
            return 64
        } catch {
            FileHandle.standardError.write(Data("sightglass: \(error)\n".utf8))
            return 1
        }
    }

    static func printJSON<T: Encodable>(_ value: T) throws {
        print(String(decoding: try JSONOutput.encoder().encode(value), as: UTF8.self))
    }

    static func clock(_ date: Date, _ timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    static func time(_ date: Date, _ timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    static func costLine(_ cost: EvaluationCost) -> String {
        let kinds = cost.queriesByKind.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        return String(format: "Cost: %d history queries (%@), %.1f ms wall, %.1f ms process CPU.",
                      cost.queries, kinds, cost.wallSeconds * 1_000, cost.processCPUSeconds * 1_000)
    }

    // MARK: insights

    static func insights(_ o: Options, _ history: any HistoryQuerying, _ now: Date, holdings: [DiskHolding] = []) async throws {
        var thresholds = InsightThresholds()
        thresholds.lookback = o.lookbackMinutes * 60
        let engine = InsightsEngine(history: history, thresholds: thresholds, diskHoldings: holdings)
        let report = try await engine.evaluate(.allFindings, at: now)
        if o.json { return try printJSON(report) }
        print(text(report, lookback: thresholds.lookback))
    }

    /// The text form of a report.
    static func text(_ report: InsightsReport, lookback: TimeInterval, timeZone: TimeZone = .current) -> String {
        var lines: [String] = []
        let count = report.findings.count == 1 ? "1 finding" : "\(report.findings.count) findings"
        lines.append("Insights as of \(clock(report.evaluatedAt, timeZone)) (last \(Format.duration(seconds: lookback)); \(count))")
        for f in report.findings {
            lines.append("")
            let status: String = switch f.status {
            case .open(let since): "open since \(time(since, timeZone))"
            case .resolved(let at): "resolved \(time(at, timeZone))"
            case .dismissed(let at): "dismissed \(time(at, timeZone))"
            }
            lines.append("\(f.severity) · \(f.rule.title) · \(f.entity.name) · \(status)\(f.isEstimate ? " · estimate" : "")")
            lines.append("  \(f.summary)")
            for fact in f.facts {
                var line = "    \(fact.label): \(fact.text)"
                if let r = fact.range { line += "  [\(time(r.start, timeZone))–\(time(r.end, timeZone))]" } else if let t = fact.at { line += "  [\(time(t, timeZone))]" }
                lines.append(line)
            }
            let what = (f.evidence.series.map(\.rawValue) + f.evidence.measures.map { "owner \($0)" }).joined(separator: ", ")
            lines.append("  evidence: \(time(f.evidence.range.start, timeZone))–\(time(f.evidence.range.end, timeZone)) \(what)")
            lines.append("  id: \(f.id)")
        }
        if !report.notes.isEmpty {
            lines.append("")
            lines.append("Not judged:")
            for note in report.notes { lines.append("  \(note.rule.rawValue): \(note.text)") }
        }
        lines.append("")
        lines.append(costLine(report.cost))
        return lines.joined(separator: "\n")
    }

    // MARK: why

    static func why(_ o: Options, _ history: any HistoryQuerying, _ now: Date) async throws {
        let questions = o.questions.isEmpty ? WhyQuestion.allCases : o.questions
        let engine = InsightsEngine(history: history)
        let report = try await engine.evaluate(InsightsRequest(why: Set(questions)), at: now)
        if o.json { return try printJSON(report) }
        print(whyText(report))
    }

    /// The text form of `why`: each cause chain with its links and where it stopped.
    static func whyText(_ report: InsightsReport, timeZone: TimeZone = .current) -> String {
        var lines: [String] = []
        for chain in report.chains {
            lines.append(chain.question.question + "  (\(time(chain.window.start, timeZone))–\(time(chain.window.end, timeZone)))")
            lines.append("  " + chain.text)
            for link in chain.links {
                let facts = link.facts.map { "\($0.label) \($0.text)" }.joined(separator: " · ")
                lines.append("    • \(link.text): \(facts)")
            }
            if let stop = chain.stop { lines.append("    ■ \(stop.kind.rawValue)") }
            lines.append("")
        }
        lines.append(costLine(report.cost))
        return lines.joined(separator: "\n")
    }

    // MARK: alerts

    /// Example rules used when no file is given.
    static func exampleRules(coreCount: Int) -> [AlertRule] {
        let night = QuietHours(from: (22, 0), to: (7, 0))
        return [
            AlertRule(id: "cpu-busy", name: "CPU above 80% of all cores for 5 minutes", subject: .series(.cpuTotal),
                      threshold: 0.8 * Double(coreCount), duration: 300, quietHours: night, minimumInterval: 3_600),
            AlertRule(id: "memory-pressure", name: "Memory pressure at warning or worse for 2 minutes", subject: .series(.memoryPressure),
                      threshold: 0.5, duration: 120, minimumInterval: 3_600),
            AlertRule(id: "throttling", name: "Thermal state serious or worse for 1 minute", subject: .series(.thermalPressure),
                      threshold: 1.5, duration: 60, minimumInterval: 3_600),
            AlertRule(id: "hot", name: "CPU above 90 °C for 5 minutes", subject: .series(.cpuTemperature),
                      threshold: 90, duration: 300, minimumInterval: 3_600),
            AlertRule(id: "swap", name: "Swap above 8 GB for 10 minutes", subject: .series(.swapUsed),
                      threshold: 8 * 1_073_741_824, duration: 600, minimumInterval: 6 * 3_600),
        ]
    }

    struct AlertsOutput: Encodable {
        var evaluatedAt: Date
        var rulesSource: String
        var backtests: [AlertBacktest]
        var cost: EvaluationCost
    }

    /// One line about a decoding failure, without Foundation's whole error dump.
    static func jsonProblem(_ error: any Error) -> String {
        switch error as? DecodingError {
        case .dataCorrupted: "not valid JSON"
        case .keyNotFound(let key, _): "missing \"\(key.stringValue)\""
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            "wrong value at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        default: "unreadable"
        }
    }

    static func alerts(_ o: Options, _ history: any HistoryQuerying, _ now: Date) async throws {
        let rules: [AlertRule]
        let source: String
        if let file = o.rules {
            guard let data = try? Data(contentsOf: file) else { throw Options.Problem(message: "--rules: cannot read \(file.path)") }
            do { rules = try JSONDecoder().decode([AlertRule].self, from: data) } catch {
                throw Options.Problem(message: "--rules: \(file.path) is not a list of alert rules (\(Self.jsonProblem(error)))")
            }
            source = file.path
        } else {
            rules = exampleRules(coreCount: ProcessInfo.processInfo.activeProcessorCount)
            source = "built-in example rules"
        }
        let meter = QueryMeter()
        let metered = MeteredHistory(base: history, meter: meter)
        let timer = ContinuousClock()
        let started = timer.now
        let cpu = InsightsEngine.processCPUSeconds()
        let range = DateInterval(start: now.addingTimeInterval(-o.days * 86_400), end: now)
        var results: [AlertBacktest] = []
        for rule in rules where rule.enabled {
            results.append(try await AlertEvaluator.backtest(rule, history: metered, in: range))
        }
        let elapsed = timer.now - started
        let cost = EvaluationCost(queries: meter.total, queriesByKind: meter.byQuery,
                                  wallSeconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18,
                                  processCPUSeconds: max(0, InsightsEngine.processCPUSeconds() - cpu))
        if o.json { return try printJSON(AlertsOutput(evaluatedAt: now, rulesSource: source, backtests: results, cost: cost)) }
        var lines = ["Alert rules replayed over \(clock(range.start)) – \(clock(range.end)) (\(source))", ""]
        for result in results {
            let n = result.firings.count
            lines.append("\(result.rule.name): would have fired \(n == 1 ? "once" : "\(n) times")"
                         + " (\(Format.duration(seconds: result.coveredSeconds)) recorded)")
            for firing in result.firings.prefix(10) {
                lines.append("    \(clock(firing.time))  " + firing.facts.map { "\($0.label) \($0.text)" }.joined(separator: " · "))
            }
            if n > 10 { lines.append("    … and \(n - 10) more") }
            if result.coarseSteps > 0 { lines.append("    (\(result.coarseSteps) steps judged on coarser history than one minute)") }
        }
        lines.append("")
        lines.append(costLine(cost))
        print(lines.joined(separator: "\n"))
    }
}
