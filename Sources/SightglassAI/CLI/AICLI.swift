import Foundation
import SightglassDeveloper
import SightglassEngine

/// The `ai` command of the `sightglass` tool: `ai`, `ai models`, `ai usage`, `ai status`.
public enum AICLI {
    /// The first word this module answers.
    public static let command = "ai"

    /// Lines for the tool's usage text.
    public static let usage = """
      ai          Local model servers, coding-tool usage and limits, provider status
    """

    static let help = """
    Usage: sightglass ai [models|usage|status|statusline] [options] [--json]

      ai                 Everything below (provider status only with --provider and --online)
      ai models          Local model servers: loaded models, memory, unload timer, the server's own cost
      ai usage           Claude Code, Codex, Cursor and OpenCode: the plan's limits from each tool's own source, ≈ local log counts
      ai statusline      For Claude Code's statusLine setting: keeps the plan's limits Claude Code passes in
      ai status          Status pages of the providers named with --provider, only with --online

      --endpoint <kind>@<port>   models: also ask this local server (kind: ollama, lm-studio, openai-compatible)
      --speed-test <model>       models: run one speed test against <model> on the first server that lists it
      --provider <id>            status: read this provider's public status page (anthropic, openai, cursor, github)
      --online                   status: allows the provider status connection; the host contacted is printed (off otherwise)
      --interval <s>             models: seconds between the two samples a CPU rate needs (0.2 to 60, default 1)
      --now <time>               usage: read as if at this ISO 8601 time, so a closed window can be checked by hand
      --time-zone <id>           usage: count "today" in this zone (default: the Mac's)
      --codex-cli                usage: ask the installed codex command for the plan's limits now (Codex contacts its server)
      --json                     Machine-readable output
    """

    static let subcommands = ["models", "usage", "status", "statusline"]

    /// `ai --help` is the family's help; `ai <sub> --help` is that subcommand's own.
    static func help(for arguments: [String]) -> String {
        guard let sub = arguments.first(where: subcommands.contains) else { return help }
        return CLIUsage.subcommandHelp(help, command: "ai \(sub)", siblings: subcommands)
    }

    struct Options {
        struct Problem: Error { var message: String }
        /// The subcommands that read each option (nil is `ai` alone, which shows models, usage and
        /// the providers named). `--json` goes with all of them and `--speed-test` has its own check.
        static let homes: [(option: String, subcommands: [String?], goesWith: String)] = [
            ("--endpoint", [nil, "models"], "ai and ai models"),
            ("--interval", [nil, "models"], "ai and ai models"),
            ("--now", ["usage"], "ai usage"),
            ("--time-zone", ["usage"], "ai usage"),
            ("--codex-cli", ["usage"], "ai usage"),
            ("--provider", [nil, "status"], "ai and ai status"),
            ("--online", [nil, "status"], "ai and ai status"),
        ]
        var sub: String?
        var json = false
        var endpoints: [ModelServerEndpoint] = []
        var speedTestModel: String?
        var providers: [StatusProvider] = []
        /// Provider status is an outbound connection, off unless asked for here.
        var online = false
        var interval: Double = 1
        /// usage: run `codex app-server` now.
        var codexCLI = false
        /// usage: read as if at this instant (for checks over a closed window).
        var now: Date?
        /// usage: count "today" in this zone.
        var timeZone: TimeZone?

        static func parse(_ argv: [String]) throws -> Options {
            var o = Options()
            var given = Set<String>()
            var i = 0
            func value(_ flag: String) throws -> String {
                i += 1
                guard i < argv.count else { throw Problem(message: "\(flag) needs a value") }
                return argv[i]
            }
            while i < argv.count {
                let a = argv[i]
                if a.hasPrefix("--") { given.insert(a) }
                switch a {
                case "--json": o.json = true
                case "--endpoint":
                    let text = try value(a)
                    let parts = text.split(separator: "@", maxSplits: 1).map(String.init)
                    guard parts.count == 2, let kind = ModelServerKind(rawValue: parts[0]) else {
                        throw Problem(message: "--endpoint takes <kind>@<port> or <kind>@<host>:<port>, got \"\(text)\"")
                    }
                    var host = "127.0.0.1", portText = parts[1]
                    if let colon = parts[1].lastIndex(of: ":") {
                        host = String(parts[1][..<colon]); portText = String(parts[1][parts[1].index(after: colon)...])
                    }
                    guard let port = UInt16(portText), port > 0 else { throw Problem(message: "Bad port in \"\(text)\"") }
                    do { o.endpoints.append(try ModelServerEndpoint(kind: kind, host: host, port: port, userAdded: true)) }
                    catch { throw Problem(message: "\(error)") }
                case "--codex-cli": o.codexCLI = true
                case "--speed-test": o.speedTestModel = try value(a)
                case "--now":
                    let text = try value(a)
                    guard let d = AITime.parseISO8601(text) else { throw Problem(message: "--now takes an ISO 8601 time, got \"\(text)\"") }
                    o.now = d
                case "--time-zone":
                    let text = try value(a)
                    guard let z = TimeZone(identifier: text) else { throw Problem(message: "Unknown time zone \"\(text)\"") }
                    o.timeZone = z
                case "--online":
                    o.online = true
                case "--provider":
                    let id = try value(a)
                    guard let p = StatusProvider.known.first(where: { $0.id == id }) else {
                        throw Problem(message: "Unknown provider \"\(id)\" (known: \(StatusProvider.known.map(\.id).joined(separator: ", ")))")
                    }
                    o.providers.append(p)
                case "--interval":
                    let text = try value(a)
                    guard let s = Double(text), s >= 0.2, s <= 60 else {
                        throw Problem(message: "--interval must be between 0.2 and 60 seconds, got \"\(text)\"")
                    }
                    o.interval = s
                default:
                    if a.hasPrefix("-") { throw Problem(message: "Unknown option \(a)") }
                    guard o.sub == nil, ["models", "usage", "status"].contains(a) else { throw Problem(message: "Unknown command \"ai \(a)\"") }
                    o.sub = a
                }
                i += 1
            }
            if o.speedTestModel != nil, o.sub != "models" { throw Problem(message: "--speed-test goes with ai models") }
            // An option the subcommand would not read is a mistake, not something to pass over in silence.
            for home in homes where given.contains(home.option) && !home.subcommands.contains(o.sub) {
                throw Problem(message: "\(home.option) goes with \(home.goesWith)")
            }
            if !o.providers.isEmpty, !o.online {
                throw Problem(message: "Provider status contacts \(o.providers.compactMap { $0.summaryURL.host() }.joined(separator: ", ")); add --online to allow it")
            }
            return o
        }
    }

    /// Runs `arguments` (the words after `ai`) and returns the exit status.
    public static func run(_ arguments: [String]) async -> Int32 {
        if arguments.contains("--help") || arguments.contains("-h") { print(help(for: arguments)); return 0 }
        if arguments.first == "statusline" {
            // Claude Code runs this after every response with a JSON payload on standard input.
            let payload = FileHandle.standardInput.readDataToEndOfFile()
            print(ClaudeStatusLine.relay(payload: payload))
            return 0
        }
        do {
            let o = try Options.parse(arguments)
            switch o.sub {
            case "models": try await models(o)
            case "usage": try await usageCommand(o)
            case "status": try await status(o)
            default: try await overview(o)
            }
            return 0
        } catch let error as Options.Problem {
            FileHandle.standardError.write(Data(CLIUsage.error(error.message, command: "ai").utf8))
            return 64
        } catch {
            FileHandle.standardError.write(Data("sightglass: \(error)\n".utf8))
            return 1
        }
    }

    // MARK: Reading

    /// Model servers over a window of `interval` seconds, and the agent sessions in the same window.
    static func readModels(_ o: Options) async throws -> (ModelServersReport, [AgentSession]) {
        let processes = SystemProcessSource()
        let monitor = ModelServerMonitor(configuration: ModelServerConfiguration(userEndpoints: o.endpoints), processes: processes)
        _ = await monitor.poll()
        let first = processes.sweep(includeThreads: false)
        let clock = SystemClock()
        let start = clock.now()
        try await Task.sleep(for: .seconds(o.interval))
        let report = await monitor.poll()
        let second = processes.sweep(includeThreads: false)
        var classifier = OwnerClassifier()
        var resolver = WorktreeResolver()
        let sessions = AgentSessionDetector().sessions(
            in: ProcessWindow(previous: first, current: second, elapsedSeconds: clock.now().seconds(since: start)),
            classification: classifier.classify(second.processes), resolver: &resolver)
        return (report, sessions)
    }

    /// The app's adapter list; only the Codex command-line source follows `--codex-cli`.
    static func usageAdapters(codexCLI: Bool) -> [any CodingToolAdapter] {
        CodingToolUsageReader.defaultAdapters(codexCLI: CodexCLISource(isOn: { codexCLI }))
    }

    static func readUsage(agents: [AgentSession], now: Date = Date(), timeZone: TimeZone = .current, codexCLI: Bool = false) async -> [ToolUsage] {
        let adapters = usageAdapters(codexCLI: codexCLI)
        // Running `sightglass ai usage` is the owner asking for these files to be read.
        return await CodingToolUsageReader(adapters: adapters, consent: { _ in true }).read(now: now, timeZone: timeZone, agents: agents)
    }

    static func readStatus(_ providers: [StatusProvider]) async -> [ProviderStatus] {
        guard !providers.isEmpty else { return [] }
        // Says where it goes before going.
        FileHandle.standardError.write(Data("Contacting \(providers.compactMap { $0.summaryURL.host() }.joined(separator: ", ")) for provider status.\n".utf8))
        return await ProviderStatusMonitor(configuration: ProviderStatusConfiguration(enabled: providers)).poll()
    }

    // MARK: Commands

    struct Overview: Encodable {
        var takenAt: Date
        var models: ModelServersReport
        var usage: [ToolUsage]
        var providers: [ProviderStatus]
        var agents: [AgentLink]
        var conventions = Conventions()
    }

    struct Conventions: Encodable {
        var fractions = "used and GPU figures are fractions: 1.0 is 100%"
        var cpu = "share of one core; 1.0 is one core fully busy"
        var age = "asOf is when the tool itself wrote the figure; current is unavailable once stale, lastKnown keeps the old value"
        var estimates = "estimates count this Mac's local logs only; the vendor's limit counts every device"
    }

    static func overview(_ o: Options) async throws {
        let (report, sessions) = try await readModels(o)
        let tools = await readUsage(agents: sessions)
        let providers = await readStatus(o.providers)
        if o.json {
            return try printJSON(Overview(takenAt: Date(), models: report, usage: tools, providers: providers,
                                          agents: sessions.map(AgentLink.init)))
        }
        print(renderModels(report))
        print("")
        print(renderUsage(tools, now: Date()))
        if !providers.isEmpty { print(""); print(renderStatus(providers)) }
        print("")
        print(sessions.isEmpty ? "Agents running now: none" : "Agents running now: " + sessions.map { "\($0.tool) (pid \($0.pid))" }.joined(separator: ", "))
    }

    struct ModelsOutput: Encodable {
        var report: ModelServersReport
        var speedTest: SpeedTestResult?
        var conventions = Conventions()
    }

    static func models(_ o: Options) async throws {
        let (report, _) = try await readModels(o)
        var result: SpeedTestResult?
        if let model = o.speedTestModel {
            guard let server = report.servers.first(where: { $0.reachable && $0.models.contains { $0.name == model } }) else {
                throw Options.Problem(message: "No running server lists \"\(model)\"")
            }
            result = try await SpeedTest().run(server.endpoint, model: model)
        }
        if o.json { return try printJSON(ModelsOutput(report: report, speedTest: result)) }
        print(renderModels(report))
        if let result { print(""); print(renderSpeed(result)) }
    }

    struct UsageOutput: Encodable {
        var takenAt: Date
        var tools: [ToolUsage]
        var conventions = Conventions()
    }

    static func usageCommand(_ o: Options) async throws {
        let now = o.now ?? Date()
        let tools = await readUsage(agents: [], now: now, timeZone: o.timeZone ?? .current, codexCLI: o.codexCLI)
        if o.json { return try printJSON(UsageOutput(takenAt: now, tools: tools)) }
        print(renderUsage(tools, now: now, timeZone: o.timeZone ?? .current))
    }

    struct StatusOutput: Encodable {
        var providers: [ProviderStatus]
        var note: String?
    }

    static func status(_ o: Options) async throws {
        let note = o.providers.isEmpty ? "No provider named: no status page was contacted. Add --provider <id>." : nil
        let providers = await readStatus(o.providers)
        if o.json { return try printJSON(StatusOutput(providers: providers, note: note)) }
        print(note ?? renderStatus(providers))
    }

    // MARK: Text

    static func renderModels(_ r: ModelServersReport) -> String {
        var lines = ["Local models    system GPU \(text(r.systemGPU) { Format.percent($0) + "%" }) (correlation, not per server)"]
        if let none = r.noneFoundReason { lines.append("  " + none); return lines.joined(separator: "\n") }
        for s in r.servers {
            let head = "  \(s.name)\(s.version.map { " " + $0 } ?? "")  \(s.endpoint.host):\(s.endpoint.port)"
            lines.append(s.reachable ? head : head + "  not answering: \(s.unreachableReason ?? "")")
            if let p = s.process {
                lines.append("    process  \(text(p.footprintBytes) { Format.bytes($0).text })  CPU \(text(p.cpu) { Format.cpuPercent($0) + "%" })"
                             + "  energy \(text(p.energyWatts) { Format.power($0).text })  pids \(p.pids.map(String.init).joined(separator: ","))")
            }
            // Memory in 1024-based units, as Activity Monitor and the rest of Sightglass show it; on
            // disk in 1000-based units, as Finder and `ollama list` show it.
            var t = Table(["MODEL", "LOADED", "IN MEMORY", "GPU", "ON DISK", "CONTEXT", "UNLOADS IN"], right: [2, 3, 4, 5, 6])
            for m in s.models {
                t.add([m.name, text(m.loaded) { $0 ? "yes" : "no" }, text(m.memoryHeldBytes) { Format.bytes($0).text },
                       text(m.gpuBytes) { Format.bytes($0).text }, text(m.sizeBytes) { Format.diskBytes($0).text },
                       m.contextLength.map { Format.grouped($0) } ?? "—",
                       m.keptLoaded ? "never" : text(m.untilUnloadSeconds) { AITime.duration($0) }])
            }
            if !s.models.isEmpty { lines.append(t.render().split(separator: "\n").map { "    " + $0 }.joined(separator: "\n")) }
        }
        return lines.joined(separator: "\n")
    }

    static func renderSpeed(_ r: SpeedTestResult) -> String {
        [
            "Speed test  \(r.model) on \(r.endpoint.host):\(r.endpoint.port)",
            "  tokens \(text(r.generatedTokens) { String($0) })  speed \(text(r.tokensPerSecond) { String(format: "%.1f tok/s", $0) })"
                + "  first token \(text(r.timeToFirstTokenSeconds) { String(format: "%.2f s", $0) })  wall \(String(format: "%.2f s", r.wallSeconds))",
            "  system power \(text(r.meanSystemWatts) { Format.power($0).text }) (idle \(text(r.idleSystemWatts) { Format.power($0).text }))"
                + "  \(text(r.tokensPerWattHour) { String(format: "%.0f tok/Wh", $0) })  above idle \(text(r.tokensPerWattHourAboveIdle) { String(format: "%.0f tok/Wh", $0) })",
        ].joined(separator: "\n")
    }

    static func renderUsage(_ tools: [ToolUsage], now: Date, timeZone: TimeZone = .current) -> String {
        var lines: [String] = []
        for u in tools {
            let plan = u.plan.map { "  plan \($0)" } ?? ""
            lines.append("\(u.tool.displayName)  source: \(u.source.rawValue)\(plan)")
            guard u.installed else { lines.append("  " + (u.limitsUnavailableReason ?? "not installed")); lines.append(""); continue }
            if u.limits.isEmpty {
                lines.append("  limits: " + (u.limitsUnavailableReason ?? "none written locally"))
            }
            for w in u.limits {
                let used: String
                if let v = w.used.current.value {
                    used = Format.percent(v) + "% used"
                } else if let since = w.used.staleSince {
                    let last = w.used.lastKnown?.value.map { " (last \(Format.percent($0))%)" } ?? ""
                    used = "stale since \(stamp(since, now: now, timeZone: timeZone))\(last)"
                } else {
                    used = "— " + (w.used.current.reason ?? "")
                }
                let age = w.used.ageSeconds.map { "  written \(AITime.duration($0)) ago" } ?? ""
                let reset: String
                if let v = w.countdownSeconds.value, let at = w.resetsAt {
                    reset = "  resets in \(AITime.duration(v)) (\(stamp(at, now: now, timeZone: timeZone)))"
                } else if let at = w.resetsAt {
                    reset = "  window ended \(stamp(at, now: now, timeZone: timeZone))"
                } else {
                    reset = ""
                }
                lines.append("  \(w.label.padding(toLength: 16, withPad: " ", startingAt: 0)) \(used)\(reset)\(age)")
            }
            if u.estimates.isEmpty, let r = u.estimatesUnavailableReason { lines.append("  estimate: " + r) }
            if let at = u.vendorDailyTokensReadAt, !u.vendorDailyTokens.isEmpty {
                let days = u.vendorDailyTokens.suffix(7).map { "\($0.date) \(Format.grouped($0.tokens))" }.joined(separator: ", ")
                lines.append("  tokens per day, as \(u.tool.displayName) counts them (read \(stamp(at, now: now, timeZone: timeZone))): \(days)")
            }
            if !u.estimates.isEmpty { lines.append("  ≈ counted from this Mac's logs (no limit, no countdown)") }
            for e in u.estimates {
                let label: String = switch e.window {
                case .currentBlock: e.totals.isAvailable ? "5-hour block since \(stamp(e.start, now: now, timeZone: timeZone))" : "5-hour block"
                case .today: "today"
                case .last7Days: "last 7 days"
                }
                var cells = "    \(label.padding(toLength: 30, withPad: " ", startingAt: 0))"
                if let t = e.totals.value {
                    cells += " ≈\(Format.grouped(t.messages)) msgs  in \(Format.grouped(t.inputTokens))  out \(Format.grouped(t.outputTokens))"
                        + "  cache write \(Format.grouped(t.cacheWriteTokens))  cache read \(Format.grouped(t.cacheReadTokens))"
                } else if let n = e.codeRequests?.value {
                    cells += " ≈\(Format.grouped(n)) requests that wrote code"
                } else {
                    cells += " — \(e.totals.reason ?? "")"
                }
                lines.append(cells)
            }
            if !u.agentSessionIDs.isEmpty { lines.append("  agents running: \(u.agentSessionIDs.count)") }
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    static func renderStatus(_ list: [ProviderStatus]) -> String {
        var lines = ["Provider status"]
        for p in list {
            var line = "  \(p.provider.name.padding(toLength: 18, withPad: " ", startingAt: 0)) "
            if let i = p.indicator.current.value {
                line += i.rawValue + (p.description.map { " · " + $0 } ?? "")
            } else {
                line += "— " + (p.indicator.current.reason ?? "")
            }
            lines.append(line)
            for i in p.incidents { lines.append("    incident: \(i.name) (\(i.status), \(i.impact))") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Helpers

    static func printJSON<T: Encodable>(_ value: T) throws {
        print(String(decoding: try JSONOutput.encoder().encode(value), as: UTF8.self))
    }

    static func text<T: Sendable>(_ reading: Reading<T>, _ format: (T) -> String) -> String {
        switch reading {
        case .measured(let v): format(v)
        case .estimated(let v): "≈" + format(v)
        case .unavailable: "—"
        }
    }

    /// "15:42" today, "Nov 17 15:42" otherwise, in the Mac's time zone (or `timeZone`).
    static func stamp(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        f.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "MMM d HH:mm"
        return f.string(from: date)
    }

    struct Table {
        var header: [String]
        var right: Set<Int>
        var rows: [[String]] = []
        init(_ header: [String], right: Set<Int> = []) { self.header = header; self.right = right }
        mutating func add(_ row: [String]) { rows.append(row) }
        func render() -> String {
            let all = [header] + rows
            let widths = header.indices.map { i in all.map { i < $0.count ? $0[i].count : 0 }.max() ?? 0 }
            return all.map { row in
                header.indices.map { i in
                    let cell = i < row.count ? row[i] : ""
                    let pad = String(repeating: " ", count: max(0, widths[i] - cell.count))
                    return right.contains(i) ? pad + cell : cell + pad
                }.joined(separator: "  ").trimmingCharacters(in: .whitespaces)
            }.joined(separator: "\n")
        }
    }
}
