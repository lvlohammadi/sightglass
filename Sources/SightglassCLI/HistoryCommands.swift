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

        Both read the database the app records (default \(HistoryConfiguration.defaultFileURL.path)).
        --last takes s, m, h or d (30m, 2h, 7d). Times are local in text output, ISO 8601 UTC in JSON.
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
    }

    static func run(_ argv: [String]) async -> Int32 {
        guard let command = argv.first else { print(usage); return 64 }
        if argv.dropFirst().contains(where: { $0 == "-h" || $0 == "--help" || $0 == "help" }) {
            print(usage)
            return 0
        }
        do {
            let options = try parse(Array(argv.dropFirst()))
            let reader = try open(options.database)
            switch command {
            case "history": try await history(reader, options)
            default: try await receipt(reader, options)
            }
            return 0
        } catch let error as UsageError {
            FileHandle.standardError.write(Data("sightglass \(command): \(error.message)\n\n\(usage)\n".utf8))
            return 64
        } catch {
            FileHandle.standardError.write(Data("sightglass \(command): \(error)\n".utf8))
            return 1
        }
    }

    static func open(_ url: URL) throws -> HistoryReader {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw UsageError("No recorded history at \(url.path). Sightglass records while it runs.")
        }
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
            switch a {
            case "--json": options.json = true
            case "--last":
                let text = try value(a)
                guard let seconds = duration(text), seconds > 0 else { throw UsageError("--last takes a length such as 30m, 2h or 7d, got \"\(text)\"") }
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
            let start = from ?? options.range.start, end = to ?? now
            guard end > start else { throw UsageError("--to must be after --from") }
            options.range = DateInterval(start: start, end: end)
        }
        return options
    }

    /// "90s", "30m", "2h", "7d" in seconds.
    static func duration(_ text: String) -> TimeInterval? {
        guard let unit = text.last, let number = Double(text.dropLast()) else { return Double(text) }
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
        if o.json {
            try Commands.printJSON(HistoryOutput(
                database: o.database.path, range: o.range, export: export, totals: totals,
                processes: processes.processes.map { .init(pid: $0.process.pid, name: $0.process.name, owner: $0.process.owner?.key,
                                                           coreSeconds: Double($0.sum) / 1e9, share: $0.share) }))
            return
        }
        let cores = Double(MachineInfo.current().coreCount)
        func line(_ label: String, _ key: SeriesKey, _ text: (HistoryOutput.Total) -> String) {
            guard let t = totals[key.rawValue] else { return print(label.padding(toLength: 10, withPad: " ", startingAt: 0) + "—") }
            print(label.padding(toLength: 10, withPad: " ", startingAt: 0) + (t.estimated ? "≈ " : "") + text(t))
        }
        print("History \(span(o.range)), from \(o.database.path)\n")
        line("CPU", SeriesDescriptor.cpuTotal.key) {
            "average \(Format.percent(($0.average ?? 0) / cores))%, peak \(Format.percent(($0.peak ?? 0) / cores))%"
                + ($0.peakAt.map { " at \(clock.string(from: $0))" } ?? "") + ", \(Format.duration(seconds: Double($0.sum) / 1e9)) of core time"
        }
        line("Memory", SeriesDescriptor.memoryUsed.key) {
            "average \(Format.bytes(UInt64(max(0, $0.average ?? 0))).text), peak \(Format.bytes(UInt64(max(0, $0.peak ?? 0))).text)"
        }
        line("Power", SeriesDescriptor.systemEnergy.key) {
            "average \(Format.power($0.average ?? 0).text), \(Format.trimmed(Double($0.sum) / 3.6e12)) Wh"
        }
        line("Network", SeriesDescriptor.networkIn.key) { t in
            "in \(Format.diskBytes(UInt64(max(0, t.sum))).text)" + (totals[SeriesDescriptor.networkOut.key.rawValue].map {
                ", out \(Format.diskBytes(UInt64(max(0, $0.sum))).text)" } ?? "")
        }
        line("Disk", SeriesDescriptor.diskRead.key) { t in
            "read \(Format.diskBytes(UInt64(max(0, t.sum))).text)" + (totals[SeriesDescriptor.diskWrite.key.rawValue].map {
                ", written \(Format.diskBytes(UInt64(max(0, $0.sum))).text)" } ?? "")
        }
        line("CPU temp", SeriesDescriptor.cpuTemperature.key) {
            "average \(Int(($0.average ?? 0).rounded())) °C, peak \(Int(($0.peak ?? 0).rounded())) °C"
        }
        print("\nOwners by CPU time")
        var owners = TextTable(columns: [.init("OWNER", maxWidth: 32), .init("CORE TIME", align: .right), .init("SHARE", align: .right)])
        for o in export.cpuOwners {
            owners.add([o.name ?? (o.kind == "other" ? "Everything else" : "—"), Format.duration(seconds: Double(o.sum) / 1e9),
                        Format.percent(o.share) + "%"])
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

    static func receipt(_ reader: HistoryReader, _ o: Options) async throws {
        let subject: ReceiptSubject
        let title: String
        if let worktree = o.worktree {
            subject = .worktree(worktree)
            title = worktree ?? "Not in a worktree"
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
        guard comparison.current.coveredSeconds > 0 else { return print("No history recorded for \(title) in \(span(o.range)).") }
        func cell(_ f: ReceiptFigure, _ text: (Int64) -> String) -> String {
            f.available ? (f.possiblyInOther > 0 ? "≈ " : "") + text(f.sum) : "—"
        }
        func column(_ r: Receipt) -> [String] {
            [Format.duration(seconds: r.duration),
             cell(r.cpuTime) { Format.duration(seconds: Double($0) / 1e9) },
             r.peakMemoryBytes.map { (r.peakMemoryExact ? "" : "≈ ") + Format.bytes(UInt64(max(0, $0))).text } ?? "—",
             cell(r.energy) { Format.trimmed(Double($0) / 3.6e12) + " Wh" },
             r.networkIn.available && r.networkOut.available ? Format.diskBytes(UInt64(max(0, r.networkIn.sum + r.networkOut.sum))).text : "—",
             cell(r.diskWrite) { Format.diskBytes(UInt64(max(0, $0))).text }]
        }
        print("Receipt for \(title): \(span(comparison.current.range))\n")
        var table = TextTable(columns: [.init(""), .init("THIS SPAN", align: .right), .init("SPAN BEFORE", align: .right)])
        let now = column(comparison.current), before = comparison.previous.coveredSeconds > 0 ? column(comparison.previous) : Array(repeating: "—", count: 6)
        for (i, label) in ["Duration", "Core time", "Peak memory", "Energy", "Transferred", "Written"].enumerated() {
            table.add([label, now[i], before[i]])
        }
        print(table.render())
        print("\nRecorded \(Format.duration(seconds: comparison.current.coveredSeconds)) of the span. Per-app network is not reported on this macOS.")
    }

    // MARK: Store-backed vitals and top

    /// The app's store, when it has recorded within the last `freshness` seconds: the app is
    /// running and recording, so commands read what it recorded instead of sampling again.
    static func recentStore(_ database: URL = HistoryConfiguration.defaultFileURL, freshness: TimeInterval = 15,
                            now: Date = Date()) async -> HistoryReader? {
        guard FileManager.default.fileExists(atPath: database.path),
              let reader = try? HistoryReader(configuration: HistoryConfiguration(fileURL: database, checkIntegrityOnOpen: false)),
              (try? await reader.hasHistory(in: DateInterval(start: now.addingTimeInterval(-freshness), end: now))) == true else { return nil }
        return reader
    }

    struct StoreVitals: Encodable {
        var source = "app-history"
        var database: String
        var range: DateInterval
        var values: [String: HistoryOutput.Total]
    }

    static func vitals(_ reader: HistoryReader, json: Bool, database: URL, seconds: TimeInterval = 10, now: Date = Date()) async throws {
        let range = DateInterval(start: now.addingTimeInterval(-seconds), end: now)
        var values: [String: HistoryOutput.Total] = [:]
        for d in historySeries + [.gpuUtilization, .swapUsed] {
            let t = try await reader.totals(d, in: range)
            guard t.sampleCount > 0 else { continue }
            values[d.key.rawValue] = .init(unit: d.unit.displayName, sum: t.sum, average: t.average, peak: t.peak, peakAt: t.peakAt, estimated: t.estimated)
        }
        if json { return try Commands.printJSON(StoreVitals(database: database.path, range: range, values: values)) }
        let cores = Double(MachineInfo.current().coreCount)
        func show(_ label: String, _ key: SeriesKey, _ text: (Double) -> String) {
            let value = values[key.rawValue].flatMap(\.average).map { (values[key.rawValue]?.estimated == true ? "≈ " : "") + text($0) } ?? "—"
            print(label.padding(toLength: 10, withPad: " ", startingAt: 0) + value)
        }
        show("CPU", SeriesDescriptor.cpuTotal.key) { Format.percent($0 / cores) + "%" }
        show("Memory", SeriesDescriptor.memoryUsed.key) { Format.bytes(UInt64(max(0, $0))).text }
        show("GPU", SeriesDescriptor.gpuUtilization.key) { Format.percent($0) + "%" }
        show("Down", SeriesDescriptor.networkIn.key) { Format.rate(bytesPerSecond: $0).text }
        show("Up", SeriesDescriptor.networkOut.key) { Format.rate(bytesPerSecond: $0).text }
        show("Disk read", SeriesDescriptor.diskRead.key) { Format.rate(bytesPerSecond: $0).text }
        show("Disk write", SeriesDescriptor.diskWrite.key) { Format.rate(bytesPerSecond: $0).text }
        show("Power", SeriesDescriptor.systemEnergy.key) { Format.power($0).text }
        show("CPU temp", SeriesDescriptor.cpuTemperature.key) { "\(Int($0.rounded())) °C" }
        print("\nFrom the running app's recorded history: averages over \(span(range)). Use --sample to sample here instead.")
    }

    static func top(_ reader: HistoryReader, _ arguments: Arguments, seconds: TimeInterval = 60, now: Date = Date()) async throws {
        let range = DateInterval(start: now.addingTimeInterval(-seconds), end: now)
        if arguments.processes {
            let cpu = try await reader.processTotals(.cpuTime, in: range, limit: arguments.count)
            if arguments.json { return try Commands.printJSON(cpu.processes.map { ["pid": "\($0.process.pid)", "name": $0.process.name,
                                                                                    "cpu": "\($0.average)"] }) }
            var table = TextTable(columns: [.init("PID", align: .right), .init("PROCESS", maxWidth: 30), .init("OWNER", maxWidth: 24),
                                            .init("CPU", align: .right)])
            for p in cpu.processes {
                table.add([String(p.process.pid), p.process.name, p.process.owner?.key ?? "—", Format.cpuPercent(p.average) + "%"])
            }
            print(table.render())
        } else {
            let cpu = try await reader.ownerTotals(arguments.sort == .energy ? .energy : (arguments.sort == .memory ? .memory : .cpuTime),
                                                   in: range, limit: arguments.count)
            if arguments.json { return try Commands.printJSON(cpu.owners.map { ["owner": $0.owner?.name ?? "", "average": "\($0.average)"] }) }
            let unit = arguments.sort
            var table = TextTable(columns: [.init("OWNER", maxWidth: 32), .init(unit == .memory ? "MEM" : (unit == .energy ? "ENERGY" : "CPU"), align: .right),
                                            .init("SHARE", align: .right)])
            for o in cpu.owners {
                let value: String = switch unit {
                case .cpu: Format.cpuPercent(o.average) + "%"
                case .memory: Format.bytes(UInt64(max(0, o.average))).text
                case .energy: Format.power(o.average).text
                }
                table.add([o.owner?.name ?? "—", value, Format.percent(o.share) + "%"])
            }
            print(table.render())
        }
        print("\nFrom the running app's recorded history: averages over \(span(range)). Use --sample to sample here instead.")
    }
}
