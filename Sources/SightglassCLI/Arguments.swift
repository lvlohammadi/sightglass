import SightglassInsights

public struct UsageError: Error, Equatable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

public struct Arguments: Equatable, Sendable {
    public enum Command: String, Sendable { case vitals, top, ports, help, version }
    public enum Sort: String, Sendable { case cpu, memory, energy }

    public var command: Command = .help
    public var json = false
    /// Seconds between the two samples. Nil means the command's own default.
    public var interval: Double?
    public var count = 12
    public var sort: Sort = .cpu
    public var worktrees = false
    public var processes = false
    /// vitals and top: sample here even when the app is recording.
    public var sample = false
    /// `<command> --help`: the command whose own help to print.
    public var helpFor: Command?

    /// Every command the tool answers, in the order the help lists them. The help table is
    /// built from this list, so the columns always line up and no command is left out.
    public static let commandTable: [(name: String, summary: String)] = [
        ("vitals", "CPU, memory, GPU, network, disk, power and temperature right now"),
        ("top", "Who is using the Mac: one row per owner (app, agent, runtime, model server)"),
        ("ports", "Listening ports and the owner behind each"),
        ("net", "Network: speed, quality, and what each app and site used (sightglass net --help)"),
        ("worktrees", "Git worktrees: branch, changes, ahead/behind, merged, size, what runs there"),
        ("agents", "Running coding agents with their processes, CPU, memory, energy and state"),
        ("containers", "Containers per runtime, as docker stats computes them, and the runtime's cost"),
        ("units", "Builds, tests, installs, pulls and agent sessions seen while watching"),
        ("deps", "Dependency and build-output folders in your projects (sightglass deps --help)"),
        ("caches", "Shared package caches and stores, with their clean-up commands (never run)"),
        ("toolchains", "Installed runtime versions and package managers"),
        ("updates", "Apps and packages with a newer version, and how to update each (lists only)"),
        ("ai", "Local models, coding-tool usage and limits, provider status (sightglass ai --help)"),
    ] + HistoryCLI.commandTable + InsightsCLI.commandTable + [
        ("serve", "Prometheus metrics on 127.0.0.1, only when started with --metrics --port <n>"),
        ("capture", "A shareable, anonymized fixture of this Mac's readings for the replay tests"),
    ]

    /// Options shared by the core commands, as (flag, summary).
    static let optionTable: [(flag: String, summary: String)] = [
        ("--json", "Machine-readable output"),
        ("--interval <s>", "Seconds between the two samples a rate needs (0.2 to 60); with --sample or top --processes"),
        ("--count <n>", "top: rows to show (default 12)"),
        ("--by <key>", "top: sort by cpu, memory or energy (default cpu)"),
        ("--worktrees", "top: slice by git worktree instead of by owner"),
        ("--processes", "top: one row per process (with its owner) instead of per owner"),
        ("--sample", "vitals, top: sample here instead of reading the running app's sample"),
        ("-h, --help", "Show this help"),
        ("--version", "Show the version"),
    ]

    /// Two-column lines with the second column starting at the same place in every row.
    static func table(_ rows: [(String, String)]) -> String {
        let width = (rows.map(\.0.count).max() ?? 0) + 2
        return rows.map { "  " + $0.0.padding(toLength: width, withPad: " ", startingAt: 0) + $0.1 }.joined(separator: "\n")
    }

    public static var usage: String {
        """
        Usage: sightglass <command> [options]

        Commands:
        \(table(commandTable.map { ($0.name, $0.summary) }))

        Options:
        \(table(optionTable.map { ($0.flag, $0.summary) }))

        Each command takes --help for its own options.
        A dash (—) means the reading is unavailable; it is never shown as zero.
        A leading ≈ marks an estimate.
        """
    }

    /// One core command's help: its summary and only the options it takes.
    public static func usage(for command: Command) -> String {
        let flags: [String]
        switch command {
        case .vitals: flags = ["--json", "--interval <s>", "--sample", "-h, --help"]
        case .top: flags = ["--json", "--interval <s>", "--count <n>", "--by <key>", "--worktrees", "--processes", "--sample", "-h, --help"]
        case .ports: flags = ["--json", "-h, --help"]
        case .help, .version: return usage
        }
        let summary = commandTable.first { $0.name == command.rawValue }?.summary ?? ""
        let rows = optionTable.filter { flags.contains($0.flag) }.map { row -> (String, String) in
            // "top: rows to show" → "Rows to show": the scope is the command itself.
            guard let colon = row.summary.range(of: ": "), row.summary[..<colon.lowerBound].allSatisfy({ $0.isLetter || $0 == "," || $0 == " " }) else {
                return (row.flag, row.summary)
            }
            let rest = row.summary[colon.upperBound...]
            return (row.flag, rest.prefix(1).uppercased() + rest.dropFirst())
        }
        return """
            Usage: sightglass \(command.rawValue) [options]

              \(summary)

            Options:
            \(table(rows))

            A dash (—) means the reading is unavailable; it is never shown as zero.
            A leading ≈ marks an estimate.
            """
    }

    public static func parse(_ argv: [String]) throws -> Arguments {
        var args = Arguments()
        var sawCommand = false
        var given: [String] = []
        var i = 0

        func value(for flag: String) throws -> String {
            i += 1
            guard i < argv.count else { throw UsageError("\(flag) needs a value") }
            return argv[i]
        }

        while i < argv.count {
            let a = argv[i]
            if a.hasPrefix("-") { given.append(a) }
            switch a {
            case "-h", "--help", "help":
                if sawCommand { args.helpFor = args.command }
                args.command = .help
                return args
            case "--version":
                args.command = .version
                return args
            case "--json":
                args.json = true
            case "--worktrees":
                args.worktrees = true
            case "--processes":
                args.processes = true
            case "--sample":
                args.sample = true
            case "--interval":
                let text = try value(for: a)
                guard let seconds = Double(text), seconds >= 0.2, seconds <= 60 else {
                    throw UsageError("--interval must be between 0.2 and 60 seconds, got \"\(text)\"")
                }
                args.interval = seconds
            case "--count":
                let text = try value(for: a)
                guard let n = Int(text), n >= 1, n <= 500 else {
                    throw UsageError("--count must be a number from 1 to 500, got \"\(text)\"")
                }
                args.count = n
            case "--by":
                let text = try value(for: a)
                guard let sort = Sort(rawValue: text) else {
                    throw UsageError("--by must be cpu, memory or energy, got \"\(text)\"")
                }
                args.sort = sort
            default:
                if a.hasPrefix("-") { throw UsageError("Unknown option \(a)") }
                guard !sawCommand, let command = Command(rawValue: a), command != .help, command != .version else {
                    throw UsageError("Unknown command \"\(a)\"")
                }
                args.command = command
                sawCommand = true
            }
            i += 1
        }
        // An option another command takes is refused, never accepted and ignored.
        let applicable: [String]
        switch args.command {
        case .vitals: applicable = ["--json", "--interval", "--sample"]
        case .top: applicable = ["--json", "--interval", "--count", "--by", "--worktrees", "--processes", "--sample"]
        case .ports: applicable = ["--json"]
        case .help, .version: applicable = given
        }
        if let extra = given.first(where: { !applicable.contains($0) }) {
            throw UsageError("\(extra) does not apply to \(args.command.rawValue)")
        }
        if args.worktrees, args.processes { throw UsageError("--worktrees and --processes cannot be combined") }
        // Without --sample the running app's sample is read, and its window is the app's: an interval
        // would be accepted and ignored. `top --processes` always samples here.
        if args.interval != nil, !args.sample, !args.processes {
            throw UsageError("--interval needs --sample: without it the running app's sample is read, over the app's own window")
        }
        return args
    }
}
