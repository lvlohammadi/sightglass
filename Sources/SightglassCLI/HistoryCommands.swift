import Foundation
import SightglassEngine
import SightglassHistory

/// Commands that read the app's recorded history: `history` (PRD 7.9) and `receipt` (DESIGN 15.5),
/// plus the store-backed answers `vitals` and `top` give while the app is recording.
enum HistoryCLI {
    static let commands: Set<String> = ["history", "receipt"]

    static let commandTable: [(name: String, summary: String)] = [
        ("history", "A recorded range: CPU, memory, power, network, disk, top owners and processes"),
        ("receipt", "What a worktree or owners cost over a span, beside the span before"),
    ]

    static let usage = """
        Usage:
          sightglass history [--last 1h | --from <ISO8601> --to <ISO8601>] [--step <s>] [--count <n>] [--json] [--db <path>]
          sightglass receipt (--worktree <path> | --owner <name or key> ...) [--last 1h | --from … --to …] [--json] [--db <path>]

        Both read the database the app records (default \(TopText.shortenHome(HistoryConfiguration.defaultFileURL.path))).
        --last takes s, m, h or d (30m, 2h, 7d) and ends now; --from alone ends now, --to alone is the hour before it.
        Times are local in text output, ISO 8601 UTC in JSON.
        A dash (—) means not recorded; a leading ≈ marks an estimate.
        """

    struct Options {
        var range: DateInterval
        var step: TimeInterval = 60
        var count = 8
        var json = false
        var database = HistoryConfiguration.defaultFileURL
        var worktree: String??
        var owners: [String] = []
        /// The options as typed, so one the command does not take can be refused.
        var given: [String] = []
    }

    /// The one-line problem when `options` holds an option `command` does not take, or two that
    /// cannot both apply; nil when they fit. Nothing is accepted and then ignored.
    static func problem(for command: String, _ options: Options) -> String? {
        let others = command == "history" ? ["--worktree", "--no-worktree", "--owner"] : ["--step", "--count"]
        if let extra = options.given.first(where: { others.contains($0) }) { return "\(extra) does not apply to \(command)" }
        if options.worktree != nil, !options.owners.isEmpty { return "--worktree and --owner cannot be combined" }
        return nil
    }

    static func run(_ argv: [String]) async -> Int32 {
        guard let command = argv.first else { print(usage); return 64 }
        if argv.dropFirst().contains(where: { $0 == "-h" || $0 == "--help" || $0 == "help" }) {
            print(usage)
            return 0
        }
        do {
            let options = try parse(Array(argv.dropFirst()))
            if let mismatch = problem(for: command, options) { throw UsageError(mismatch) }
            let reader = try open(options.database)
            switch command {
            case "history": try await history(reader, options)
            default: try await receipt(reader, options)
            }
            return 0
        } catch let error as UsageError {
            FileHandle.standardError.write(Data(CLIUsage.error(error.message, command: command).utf8))
            return 64
        } catch {
            FileHandle.standardError.write(Data("sightglass \(command): \(error)\n".utf8))
            return 1
        }
    }

    static func open(_ url: URL) throws -> HistoryReader {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw UsageError("No recorded history at \(TopText.shortenHome(url.path)). Sightglass records while it runs.")
        }
        if isDirectory.boolValue { throw UsageError("--db: \(TopText.shortenHome(url.path)) is a folder, not a history file") }
        return try HistoryReader(configuration: HistoryConfiguration(fileURL: url, checkIntegrityOnOpen: false))
    }

    static func parse(_ argv: [String], now: Date = Date()) throws -> Options {
        var options = Options(range: DateInterval(start: now.addingTimeInterval(-3_600), end: now))
        var from: Date?, to: Date?
        var i = 0
        func value(_ flag: String) throws -> String {
            i += 1
            guard i < argv.count else { throw UsageError("\(flag) needs a value") }
            return argv[i]
        }
        let iso = ISO8601DateFormatter()
        while i < argv.count {
            let a = argv[i]
            if a.hasPrefix("-") { options.given.append(a) }
            switch a {
            case "--json": options.json = true
            case "--last":
                let text = try value(a)
                guard let seconds = duration(text), seconds > 0, seconds.isFinite else { throw UsageError("--last takes a length such as 30m, 2h or 7d, got \"\(text)\"") }
                options.range = DateInterval(start: now.addingTimeInterval(-seconds), end: now)
            case "--from", "--to":
                let text = try value(a)
                guard let date = iso.date(from: text) else { throw UsageError("\(a) takes an ISO 8601 time such as 2027-01-15T08:00:00Z, got \"\(text)\"") }
                if a == "--from" { from = date } else { to = date }
            case "--step":
                let text = try value(a)
                guard let s = Double(text), s >= 1, s <= 86_400 else { throw UsageError("--step must be 1 to 86400 seconds") }
                options.step = s
            case "--count":
                let text = try value(a)
                guard let n = Int(text), n >= 1, n <= 100 else { throw UsageError("--count must be 1 to 100") }
                options.count = n
            case "--db": options.database = URL(fileURLWithPath: try value(a))
            case "--worktree": options.worktree = .some(try value(a))
            case "--no-worktree": options.worktree = .some(nil)
            case "--owner": options.owners.append(try value(a))
            default: throw UsageError("Unknown option \(a)")
            }
            i += 1
        }
        if from != nil || to != nil {
            // --last ends now; with an end or a start of its own it would be a range nobody asked for.
            if options.given.contains("--last") { throw UsageError("--last cannot be combined with --from or --to") }
            // --to alone is the hour before it, as no option at all is the hour before now.
            let end = to ?? now
            let start = from ?? end.addingTimeInterval(-3_600)
            guard end > start else { throw UsageError("--to must be after --from") }
            options.range = DateInterval(start: start, end: end)
        }
        return options
    }

    /// "90s", "30m", "2h", "7d" in seconds.
    static func duration(_ text: String) -> TimeInterval? {
        // A bare number is seconds, whatever its length: the last digit of "90" is not a unit.
        guard let unit = text.last, !unit.isNumber, let number = Double(text.dropLast()) else { return Double(text) }
        switch unit {
        case "s": return number
        case "m": return number * 60
        case "h": return number * 3_600
        case "d": return number * 86_400
        default: return nil
        }
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .medium
        return f
    }()

    static func span(_ range: DateInterval) -> String { "\(clock.string(from: range.start)) – \(clock.string(from: range.end))" }

    // MARK: history

    struct HistoryOutput: Encodable {
        var database: String
        var range: DateInterval
        var export: HistoryExport
        var totals: [String: Total]
        var processes: [Process]
        /// Owner rows by CPU time with the remainder, as shares of the machine's core time: they add up.
        var ownersByCPUTime: [OwnerShare]

        struct OwnerShare: Encodable, Equatable {
            var name: String
            var coreSeconds: Double
            var share: Double?
            var isRemainder = false
        }

        struct Total: Encodable {
            var unit: String
            var sum: Int64
            var average: Double?
            var peak: Double?
            var peakAt: Date?
            var estimated: Bool
        }

        struct Process: Encodable {
            var pid: Int32
            var name: String
            var owner: String?
            var coreSeconds: Double
            var share: Double
        }
    }

    static let historySeries: [SeriesDescriptor] = [.cpuTotal, .memoryUsed, .systemEnergy, .networkIn, .networkOut, .diskRead, .diskWrite,
                                                     .cpuTemperature]

    static let remainderName = "Not attributed (other accounts, the kernel, exited processes)"

    /// Owner rows plus the remainder, as shares of the machine's core time over the range, so the
    /// rows add up to the header's total. Without a recorded total, shares are of the rows.
    static func ownerShares(_ owners: [(name: String, coreSeconds: Double)], totalCoreSeconds: Double?) -> [HistoryOutput.OwnerShare] {
        let listed = owners.reduce(0) { $0 + $1.coreSeconds }
        guard let total = totalCoreSeconds, total > 0 else {
            return owners.map { .init(name: $0.name, coreSeconds: $0.coreSeconds, share: listed > 0 ? $0.coreSeconds / listed : nil) }
        }
        var rows = owners.map { HistoryOutput.OwnerShare(name: $0.name, coreSeconds: $0.coreSeconds, share: $0.coreSeconds / total) }
        let rest = max(0, total - listed)
        rows.append(.init(name: remainderName, coreSeconds: rest, share: rest / total, isRemainder: true))
        return rows
    }

    /// An average or a peak as text; a dash when it was not recorded, never a figure of zero.
    static func recorded(_ value: Double?, _ text: (Double) -> String) -> String {
        guard let value else { return "—" }
        return text(value)
    }

    static func history(_ reader: HistoryReader, _ o: Options) async throws {
        guard try await reader.hasHistory(in: o.range) else {
            if o.json { try Commands.printJSON(["range": o.range]) } else { print("No history recorded in \(span(o.range)).") }
            return
        }
        var totals: [String: HistoryOutput.Total] = [:]
        for d in historySeries {
            let t = try await reader.totals(d, in: o.range)
            guard t.sampleCount > 0 else { continue }
            totals[d.key.rawValue] = .init(unit: d.unit.displayName, sum: t.sum, average: t.average, peak: t.peak, peakAt: t.peakAt,
                                           estimated: t.estimated)
        }
        let processes = try await reader.processTotals(.cpuTime, in: o.range, limit: o.count)
        let export = try await reader.export(o.range, series: historySeries, step: o.step, owners: o.count)
        let shares = ownerShares(export.cpuOwners.map { (name: $0.name ?? ($0.kind == "other" ? "Everything else" : "—"), coreSeconds: Double($0.sum) / 1e9) },
                                 totalCoreSeconds: totals[SeriesDescriptor.cpuTotal.key.rawValue].map { Double($0.sum) / 1e9 })
        if o.json {
            try Commands.printJSON(HistoryOutput(
                database: o.database.path, range: o.range, export: export, totals: totals,
                processes: processes.processes.map { .init(pid: $0.process.pid, name: $0.process.name, owner: $0.process.owner?.key,
                                                           coreSeconds: Double($0.sum) / 1e9, share: $0.share) },
                ownersByCPUTime: shares))
            return
        }
        let cores = Double(MachineInfo.current().coreCount)
        func line(_ label: String, _ key: SeriesKey, _ text: (HistoryOutput.Total) -> String) {
            guard let t = totals[key.rawValue] else { return print(label.padding(toLength: max(10, label.count + 1), withPad: " ", startingAt: 0) + "—") }
            print(label.padding(toLength: max(10, label.count + 1), withPad: " ", startingAt: 0) + (t.estimated ? "≈ " : "") + text(t))
        }
        print("History \(span(o.range)), from \(TopText.shortenHome(o.database.path))\n")
        func percent(_ value: Double?) -> String { recorded(value) { Format.percent($0 / cores) + "%" } }
        func bytes(_ value: Double?) -> String { recorded(value) { Format.bytes(UInt64(max(0, $0))).text } }
        func celsius(_ value: Double?) -> String { recorded(value) { "\(Int($0.rounded())) °C" } }
        func power(_ value: Double?) -> String { recorded(value) { Format.power($0).text } }
        line("CPU", SeriesDescriptor.cpuTotal.key) { t in
            "average \(percent(t.average)), peak \(percent(t.peak))"
                + (t.peakAt.map { " at \(clock.string(from: $0))" } ?? "") + ", \(Format.duration(seconds: Double(t.sum) / 1e9)) of core time"
        }
        line("Memory", SeriesDescriptor.memoryUsed.key) { t in
            "average \(bytes(t.average)), peak \(bytes(t.peak))"
        }
        line("Power", SeriesDescriptor.systemEnergy.key) { t in
            "average \(power(t.average)), \(Format.trimmed(Double(t.sum) / 3.6e12)) Wh"
        }
        line("Network", SeriesDescriptor.networkIn.key) { t in
            "in \(Format.diskBytes(UInt64(max(0, t.sum))).text)" + (totals[SeriesDescriptor.networkOut.key.rawValue].map {
                ", out \(Format.diskBytes(UInt64(max(0, $0.sum))).text)" } ?? "")
        }
        line("Disk", SeriesDescriptor.diskRead.key) { t in
            "read \(Format.diskBytes(UInt64(max(0, t.sum))).text)" + (totals[SeriesDescriptor.diskWrite.key.rawValue].map {
                ", written \(Format.diskBytes(UInt64(max(0, $0.sum))).text)" } ?? "")
        }
        line("CPU temp", SeriesDescriptor.cpuTemperature.key) { t in
            "average \(celsius(t.average)), peak \(celsius(t.peak))"
        }
        print("\nOwners by CPU time")
        var owners = TextTable(columns: [.init("OWNER", maxWidth: 32), .init("CORE TIME", align: .right), .init("SHARE", align: .right)])
        for o in shares {
            owners.add([o.name, Format.duration(seconds: o.coreSeconds), o.share.map { Format.percent($0) + "%" } ?? "—"])
        }
        print(owners.render())
        print("\nProcesses by CPU time (the busiest are recorded)")
        if processes.processes.isEmpty {
            print("—  (not recorded in this range)")
        } else {
            var table = TextTable(columns: [.init("PID", align: .right), .init("PROCESS", maxWidth: 30), .init("CORE TIME", align: .right),
                                            .init("SHARE", align: .right)])
            for p in processes.processes {
                table.add([String(p.process.pid), p.process.name, Format.duration(seconds: Double(p.sum) / 1e9), Format.percent(p.share) + "%"])
            }
            print(table.render())
        }
        let gaps = export.gaps
        if !gaps.isEmpty {
            print("\nNot recorded: " + gaps.prefix(5).map { "\(clock.string(from: $0.start))–\(clock.string(from: $0.end)) (\($0.reason))" }
                .joined(separator: ", ") + (gaps.count > 5 ? ", +\(gaps.count - 5) more" : ""))
        }
    }

    // MARK: receipt

    struct ReceiptOutput: Encodable {
        struct Figure: Encodable {
            var name: String
            var unit: String
            /// Exact integer sum; nil when not recorded.
            var sum: Int64?
            /// The most that may be missing because part of the subject was in "other".
            var possiblyInOther: Int64
        }
        var subject: String
        var range: DateInterval
        var previousRange: DateInterval
        var coveredSeconds: Double
        var figures: [Figure]
        var previous: [Figure]
        var peakMemoryBytes: Double?
        var peakMemoryExact: Bool
    }

    /// Whether a receipt holds any recorded use at all.
    static func recordedAnything(_ r: Receipt) -> Bool {
        [r.cpuTime, r.energy, r.diskRead, r.diskWrite, r.networkIn, r.networkOut].contains { $0.sum > 0 }
    }

    /// A receipt cell: a leading ≈ when part of the amount may be in "other", so the sum is a lower bound.
    static func marked(_ text: String, possiblyInOther: Int64) -> String {
        (possiblyInOther > 0 ? "≈ " : "") + text
    }

    /// A folder as the recorder names it: absolute, symbolic links resolved, no trailing slash.
    /// The input when it does not exist.
    static func canonical(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func receipt(_ reader: HistoryReader, _ o: Options) async throws {
        let subject: ReceiptSubject
        let title: String
        if let worktree = o.worktree {
            if let path = worktree {
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
                    throw UsageError("No folder at \(path)")
                }
            }
            // History names a worktree by its real path: "." or "api/" would match nothing.
            let recorded = worktree.map(canonical)
            subject = .worktree(recorded)
            title = recorded ?? "Not in a worktree"
        } else if !o.owners.isEmpty {
            var ids = Set<OwnerID>()
            var names: [String] = []
            for text in o.owners {
                guard let match = try await reader.findOwners(matching: text).first else {
                    throw UsageError("No recorded owner matches \"\(text)\"")
                }
                ids.insert(match.id)
                names.append(match.name)
            }
            subject = .owners(ids)
            title = names.joined(separator: ", ")
        } else {
            throw UsageError("receipt needs --worktree <path> or --owner <name>")
        }
        let comparison = try await reader.receiptComparison(subject, in: o.range)
        // Nothing recorded for the subject is not a cost of zero.
        guard Self.recordedAnything(comparison.current) || Self.recordedAnything(comparison.previous) else {
            throw UsageError("Nothing was recorded for \(TopText.shortenHome(title)) in \(span(comparison.current.range))")
        }
        func figures(_ r: Receipt) -> [ReceiptOutput.Figure] {
            [("core time", "core-ns", r.cpuTime), ("energy", "nJ", r.energy), ("disk written", "B", r.diskWrite),
             ("disk read", "B", r.diskRead), ("network in", "B", r.networkIn), ("network out", "B", r.networkOut)].map {
                .init(name: $0.0, unit: $0.1, sum: $0.2.available ? $0.2.sum : nil, possiblyInOther: $0.2.possiblyInOther)
            }
        }
        if o.json {
            try Commands.printJSON(ReceiptOutput(subject: title, range: comparison.current.range, previousRange: comparison.previous.range,
                                                 coveredSeconds: comparison.current.coveredSeconds, figures: figures(comparison.current),
                                                 previous: figures(comparison.previous), peakMemoryBytes: comparison.current.peakMemoryBytes,
                                                 peakMemoryExact: comparison.current.peakMemoryExact))
            return
        }
        guard comparison.current.coveredSeconds > 0 else { return print("No history recorded for \(TopText.shortenHome(title)) in \(span(o.range)).") }
        func cell(_ f: ReceiptFigure, _ text: (Int64) -> String) -> String {
            f.available ? Self.marked(text(f.sum), possiblyInOther: f.possiblyInOther) : "—"
        }
        func column(_ r: Receipt) -> [String] {
            [Format.duration(seconds: r.duration),
             cell(r.cpuTime) { Format.duration(seconds: Double($0) / 1e9) },
             r.peakMemoryBytes.map { (r.peakMemoryExact ? "" : "≈ ") + Format.bytes(UInt64(max(0, $0))).text } ?? "—",
             cell(r.energy) { Format.trimmed(Double($0) / 3.6e12) + " Wh" },
             r.networkIn.available && r.networkOut.available
                 ? Self.marked(Format.diskBytes(UInt64(max(0, r.networkIn.sum + r.networkOut.sum))).text,
                               possiblyInOther: max(r.networkIn.possiblyInOther, r.networkOut.possiblyInOther))
                 : "—",
             cell(r.diskWrite) { Format.diskBytes(UInt64(max(0, $0))).text }]
        }
        print("Receipt for \(TopText.shortenHome(title)): \(span(comparison.current.range))\n")
        var table = TextTable(columns: [.init(""), .init("THIS SPAN", align: .right), .init("SPAN BEFORE", align: .right)])
        let now = column(comparison.current), before = comparison.previous.coveredSeconds > 0 ? column(comparison.previous) : Array(repeating: "—", count: 6)
        for (i, label) in ["Duration", "Core time", "Peak memory", "Energy", "Transferred", "Written"].enumerated() {
            table.add([label, now[i], before[i]])
        }
        print(table.render())
        print("\nRecorded \(Format.duration(seconds: comparison.current.coveredSeconds)) of the span. Per-app network is not reported on this macOS.")
    }
}
