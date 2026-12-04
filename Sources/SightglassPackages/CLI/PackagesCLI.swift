import Foundation
import SightglassEngine

/// The `sightglass deps`, `caches` and `toolchains` commands. Read-only: they never run a clean-up.
public enum PackagesCLI {
    /// Command names this entry point handles.
    public static let commands: Set<String> = ["deps", "caches", "toolchains", "updates"]

    /// Help text.
    public static let usage = """
    Usage: sightglass deps|caches|toolchains|updates [options]

    Commands:
      deps        Dependency and build-output folders in your projects (node_modules, .venv, target, Pods…)
      caches      Shared package caches and stores (pnpm store, npm cache, Go module cache…) with clean-up commands
      toolchains  Installed runtime versions (nvm, rustup, pyenv…) and package managers with their versions
      updates     Installed apps and packages with a newer version, and the command or page that updates each.
                  Lists only: nothing is downloaded or installed.

    Options:
      --json              Machine-readable output
      --root <path>       deps: folder to search (repeatable; default: your home folder without Library)
      --with-stores       deps: also measure the package stores the folders link to, and count them together
      --no-size           Do not measure sizes
      --cache-file <path> Reuse and update measurements saved in this file
                          (default: ~/Library/Application Support/Sightglass/scan-cache.json)
      --refresh           Measure every folder again instead of reusing saved measurements
      --count <n>         Rows to show in tables (default: all)
      --source <name>     updates: homebrew, appstore, feed or macos (repeatable; default: all)
      --online            updates: also check sources that contact other hosts (App Store: itunes.apple.com;
                          app feeds: each app's own feed host; macOS: Apple's update servers). Without it,
                          only Homebrew is checked, through `brew outdated` as you would run it yourself.

    Sizes are allocated size, each file once. The KiB column is exactly what `du -sk` prints for the
    same folder; the readable column uses decimal units, as Finder does (1 GB = 1,000,000,000 bytes).
    "Exclusive" is what removing the folder alone would free (APFS clones and outside hard links excluded).
    A leading ≈ marks an estimate; a dash means unknown, never zero.
    """

    struct Options {
        var command = ""
        var json = false
        var roots: [String] = []
        var withStores = false
        var measure = true
        var cacheFile: String?
        var refresh = false
        /// When the oldest saved measurement this run could reuse was taken (set at run time).
        var savedSince: Date?
        var count: Int?
        var sources: Set<UpdateSourceKind> = []
        var online = false
    }

    static func parse(_ argv: [String]) throws(PackagesUsageError) -> Options {
        var o = Options()
        var i = 0
        func value(_ flag: String) throws(PackagesUsageError) -> String {
            i += 1
            guard i < argv.count else { throw PackagesUsageError("\(flag) needs a value") }
            return argv[i]
        }
        while i < argv.count {
            let a = argv[i]
            switch a {
            case "--json": o.json = true
            case "--with-stores": o.withStores = true
            case "--no-size": o.measure = false
            case "--online": o.online = true
            case "--source":
                let text = try value(a)
                guard let kind = updateSource(text) else {
                    throw PackagesUsageError("--source must be homebrew, appstore, feed or macos, got \"\(text)\"")
                }
                o.sources.insert(kind)
            case "--root":
                let path = try value(a)
                if let problem = CLIUsage.folderProblem(a, path) { throw PackagesUsageError(problem) }
                o.roots.append(path)
            case "--cache-file": o.cacheFile = try value(a)
            case "--refresh": o.refresh = true
            case "--count":
                let text = try value(a)
                guard let n = Int(text), n > 0 else { throw PackagesUsageError("--count must be a positive number, got \"\(text)\"") }
                o.count = n
            case "-h", "--help": o.command = "help"
            default:
                if a.hasPrefix("-") { throw PackagesUsageError("Unknown option \(a)") }
                guard o.command.isEmpty, commands.contains(a) else { throw PackagesUsageError("Unknown command \"\(a)\"") }
                o.command = a
            }
            i += 1
        }
        if o.command.isEmpty { o.command = "help" }
        return o
    }

    /// Runs a command and returns the process exit status.
    public static func run(_ argv: [String]) async -> Int32 {
        var options: Options
        do {
            options = try parse(argv)
        } catch {
            FileHandle.standardError.write(Data(CLIUsage.error(error.message, command: argv.first).utf8))
            return 64
        }
        if options.command == "help" {
            print(usage)
            return 0
        }
        // Sizes are reused from the saved measurements unless a folder changed (fingerprint and the
        // file-system event log say so), so a second run takes seconds instead of a minute.
        let cacheURL = URL(fileURLWithPath: ((options.cacheFile ?? defaultCacheFile.path) as NSString).expandingTildeInPath)
        // `--refresh` walks again what this command measures. The saved file is loaded all the same: it is
        // written back whole, and starting from nothing would drop what the other commands saved.
        let cache = ScanCache.load(from: cacheURL)
        options.savedSince = options.refresh ? nil : cache.entries.values.map(\.measuredAt).min()
        if options.measure, ["deps", "caches", "toolchains"].contains(options.command), isatty(STDERR_FILENO) == 1 {
            FileHandle.standardError.write(Data((options.savedSince == nil || options.refresh
                ? "Measuring sizes: every folder is walked once, which can take a minute…\n"
                : "Measuring sizes: saved measurements are reused where nothing changed…\n").utf8))
        }
        let scanner = PackagesScanner(sizeScanner: SizeScanner(cache: cache, reuseSaved: !options.refresh))
        do {
            switch options.command {
            case "deps": try await deps(scanner, options)
            case "caches": try await caches(scanner, options)
            case "updates": try await updates(options)
            default: try await toolchains(scanner, options)
            }
            // `updates` measures nothing, so it has nothing to save.
            if options.measure, ["deps", "caches", "toolchains"].contains(options.command) { try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await scanner.sizeScanner.cache.save(to: cacheURL) }
            return 0
        } catch {
            FileHandle.standardError.write(Data("sightglass: \(error)\n".utf8))
            return 1
        }
    }

    // MARK: deps

    struct DepsOutput: Encodable {
        var report: DependencyReport
        /// Left out when sizes were not measured (`--no-size`): a total that was not taken is not 0.
        var totalAllocatedBytes: UInt64?
        var totalExclusiveBytes: UInt64?
        var refusedRoots: [String]
    }

    static func deps(_ scanner: PackagesScanner, _ o: Options) async throws {
        var refused: [String] = []
        for root in o.roots {
            do { _ = try ScanRoots.validate(root) } catch { refused.append("\(root): \(error)") }
        }
        let report = await scanner.dependencies(roots: o.roots.isEmpty ? nil : o.roots, measure: o.measure,
                                                includeLinkedStores: o.withStores, progress: progressLine)
        let total = report.folders.reduce(UInt64(0)) { $0 + ($1.size?.allocatedBytes ?? 0) }
        let exclusive = report.folders.reduce(UInt64(0)) { $0 + ($1.size?.exclusiveBytes.value ?? 0) }
        if o.json {
            return try printJSON(DepsOutput(report: report, totalAllocatedBytes: o.measure ? total : nil,
                                            totalExclusiveBytes: o.measure ? exclusive : nil, refusedRoots: refused))
        }
        if isatty(STDERR_FILENO) != 0 { FileHandle.standardError.write(Data("\r\u{1B}[K".utf8)) }
        for line in refused { print("Refused \(line)") }
        if !report.runningJobs.isEmpty {
            print("Running now:")
            for job in report.runningJobs {
                print("  \(job.toolID) \(job.action) (pid \(job.pid))\(job.workingDirectory.map { " in \($0)" } ?? "")")
            }
            print("")
        }
        var table = Table(["KIND", "SIZE", "KiB (du -k)", "EXCLUSIVE", "TOOL", "REBUILD FROM", "LAST USED", "PATH"],
                          right: [1, 2, 3])
        let home = NSHomeDirectory()
        for f in report.folders.prefix(o.count ?? Int.max) {
            let rebuild = f.rebuildSource.map { s in (s.lockfile ?? s.manifest).map { ($0 as NSString).lastPathComponent } ?? "—" } ?? "nothing"
            table.add([f.kind.rawValue, f.size.map { Format.diskBytes($0.allocatedBytes).text } ?? "—", f.size.map { String($0.kilobytes) } ?? "—",
                       f.size.map { text($0.exclusiveBytes) } ?? "—", f.rebuildSource?.toolID ?? f.installedBy ?? "—", rebuild,
                       text(f.lastUsed), shortened(f.path, home: home)])
        }
        print(table.render())
        print("")
        print("\(report.folders.count) folders under \(report.roots.map { shortened($0, home: home) }.joined(separator: ", ")); "
              + "\(report.directoriesVisited) directories searched in \(String(format: "%.1f", report.searchSeconds)) s"
              + (report.unreadableDirectories > 0 ? ", \(report.unreadableDirectories) unreadable" : ""))
        if o.measure {
            print("Total \(Format.diskBytes(total).text) allocated (sum of folders), \(Format.diskBytes(exclusive).text) exclusive.")
            if let c = report.combined {
                print("Counted together, each file once: \(c.kilobytes) KiB (\(Format.diskBytes(c.allocatedBytes).text))"
                      + (o.withStores ? ", including linked stores" : ""))
            }
        }
        if let m = report.sizeMetrics { print(metricsLine(m, validation: report.validation)); if let note = reuseNote(m, savedSince: o.savedSince) { print(note) } }
    }

    // MARK: caches

    struct CachesOutput: Encodable {
        var byEcosystem: [EcosystemSummary]
        var caches: [SharedCache]
        var tools: [DetectedTool]
        var runningJobs: [RunningJob]
        var metrics: ScanMetrics?
    }

    static func caches(_ scanner: PackagesScanner, _ o: Options) async throws {
        let (caches, metrics) = await scanner.caches(measure: o.measure)
        let tools = await scanner.detect().tools
        let jobs = await scanner.runningJobs()
        let summary = PackagesScanner.summarize(tools: tools, caches: caches, folders: [], toolchains: [])
        if o.json {
            return try printJSON(CachesOutput(byEcosystem: summary, caches: caches, tools: tools, runningJobs: jobs, metrics: metrics))
        }
        var table = Table(["ECOSYSTEM", "CACHE", "SIZE", "KiB (du -k)", "PATH", "CLEAN-UP"], right: [2, 3])
        let home = NSHomeDirectory()
        let sorted = caches.sorted { ($0.ecosystem, $1.size?.allocatedBytes ?? 0) < ($1.ecosystem, $0.size?.allocatedBytes ?? 0) }
        for c in sorted.prefix(o.count ?? Int.max) {
            table.add([c.ecosystem.displayName, c.name, c.size.map { Format.diskBytes($0.allocatedBytes).text } ?? "—",
                       c.size.map { String($0.kilobytes) } ?? "—", shortened(c.path, home: home),
                       c.cleanCommand.map { shortened($0.displayString, home: home) } ?? "none: \(c.noCommandReason ?? "")"])
        }
        print(table.render())
        let total = PackagesScanner.outermost(caches).reduce(UInt64(0)) { $0 + ($1.size?.allocatedBytes ?? 0) }
        print("\n" + cachesSummaryLine(count: caches.count, total: o.measure ? total : nil))
        if o.measure {
            print("By ecosystem: " + summary.filter { $0.cacheBytes > 0 }.sorted { $0.cacheBytes > $1.cacheBytes }
                .map { "\($0.ecosystem.displayName) \(Format.diskBytes($0.cacheBytes).text)" }.joined(separator: ", "))
        }
        if !jobs.isEmpty { print("Running now: " + jobs.map { "\($0.toolID) \($0.action) (pid \($0.pid))" }.joined(separator: ", ")) }
        if let metrics { print(metricsLine(metrics, validation: nil)); if let note = reuseNote(metrics, savedSince: o.savedSince) { print(note) } }
    }

    /// The line under the caches table. `total` is nil when sizes were not measured, and then no total is named.
    static func cachesSummaryLine(count: Int, total: UInt64?) -> String {
        let size = total.map { ", \(Format.diskBytes($0).text) in total" } ?? ", sizes not measured"
        return "\(count) caches\(size). Clean-up commands are shown, never run, by this command."
    }

    // MARK: toolchains

    struct ToolchainsOutput: Encodable {
        var tools: [DetectedTool]
        var toolchains: [Toolchain]
        var metrics: ScanMetrics?
    }

    static func toolchains(_ scanner: PackagesScanner, _ o: Options) async throws {
        let (toolchains, metrics) = await scanner.toolchains(measure: o.measure)
        let tools = await scanner.detect().tools
        if o.json { return try printJSON(ToolchainsOutput(tools: tools, toolchains: toolchains, metrics: metrics)) }
        let home = NSHomeDirectory()
        var toolTable = Table(["ECOSYSTEM", "TOOL", "VERSION", "FROM", "EXECUTABLE"], right: [])
        for t in tools.sorted(by: { ($0.ecosystem, $0.name) < ($1.ecosystem, $1.name) }) {
            toolTable.add([t.ecosystem.displayName, t.name, t.version.value?.version ?? "—", shortened(t.version.value?.source ?? t.version.reason ?? "", home: home),
                           t.executablePath.map { shortened($0, home: home) } ?? "—"])
        }
        print(toolTable.render())
        print("")
        var table = Table(["MANAGER", "RUNTIME", "VERSION", "DEFAULT", "SIZE", "KiB (du -k)", "LAST USED", "PATH"], right: [4, 5])
        for t in toolchains.sorted(by: { ($0.ecosystem, $0.managerID, $0.runtime) < ($1.ecosystem, $1.managerID, $1.runtime) }).prefix(o.count ?? Int.max) {
            table.add([t.managerID, t.runtime, t.version.version, t.isDefault ? "yes" : "", t.size.map { Format.diskBytes($0.allocatedBytes).text } ?? "—",
                       t.size.map { String($0.kilobytes) } ?? "—", text(t.lastUsed), shortened(t.path, home: home)])
        }
        print(table.render())
        if let metrics { print("\n" + metricsLine(metrics, validation: nil)); if let note = reuseNote(metrics, savedSince: o.savedSince) { print(note) } }
    }

    // MARK: updates

    static func updateSource(_ text: String) -> UpdateSourceKind? {
        switch text.lowercased() {
        case "homebrew", "brew": .homebrew
        case "appstore", "app-store", "mas": .appStore
        case "feed", "feeds", "sparkle": .appFeed
        case "macos", "softwareupdate": .macOS
        default: nil
        }
    }

    /// The sources a run checks: those asked for (all by default), less the ones that contact other hosts unless `--online`.
    static func updateSources(_ o: Options) -> (check: Set<UpdateSourceKind>, needOnline: Set<UpdateSourceKind>) {
        let wanted = o.sources.isEmpty ? Set(UpdateSourceKind.allCases) : o.sources
        if o.online { return (wanted, []) }
        return (wanted.intersection([.homebrew]), wanted.subtracting([.homebrew]))
    }

    static func updates(_ o: Options) async throws {
        let (check, needOnline) = updateSources(o)
        var report = await AppUpdatesChecker(environment: .current()).check(sources: check)
        for i in report.sources.indices {
            let source = report.sources[i].source
            if needOnline.contains(source) {
                report.sources[i].state = .skipped("Contacts other hosts; run with --online")
            } else if !check.contains(source) {
                report.sources[i].state = .skipped("Not asked for (--source)")
            }
        }
        if o.json { return try printJSON(report) }
        var table = Table(["SOURCE", "NAME", "INSTALLED", "AVAILABLE", "SIZE", "RUNNING", "UPDATE WITH"], right: [4])
        for u in report.updates.prefix(o.count ?? Int.max) {
            table.add([u.source.displayName, u.name, u.installed.value ?? "—", u.available.value ?? "—",
                       u.sizeBytes.map { Format.diskBytes($0).text } ?? "—", u.isRunning ? "yes" : "", u.action.preview])
        }
        if report.updates.isEmpty { print("No updates found in the sources checked.") } else { print(table.render()) }
        print("")
        for s in report.sources {
            let state: String = switch s.state {
            case .checked: "checked \(s.itemsChecked) " + (s.source == .homebrew ? "outdated entries" : "items")
            case .skipped(let why): "not checked: \(why)"
            case .failed(let why): "failed: \(why)"
            }
            print("\(s.source.displayName): \(state)")
        }
        print("\nCommands are printed, never run. A dash means the version could not be read, never a guess.")
    }

    // MARK: Formatting

    /// Status on standard error: one rewritten line on a terminal, a line every 50 roots otherwise.
    static let progressLine: @Sendable (String) -> Void = { line in
        if isatty(STDERR_FILENO) != 0 {
            FileHandle.standardError.write(Data("\r\u{1B}[K\(line)".utf8))
        } else if !line.hasPrefix("Measured") || line.split(separator: " ").dropFirst().first.flatMap({ Int($0) }).map({ $0 % 50 == 0 }) == true {
            FileHandle.standardError.write(Data("\(line)\n".utf8))
        }
    }

    static func printJSON<T: Encodable>(_ value: T) throws {
        let encoder = JSONOutput.encoder()
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    static func text(_ reading: Reading<UInt64>) -> String {
        switch reading {
        case .measured(let v): Format.diskBytes(v).text
        case .estimated(let v): "≈" + Format.diskBytes(v).text
        case .unavailable: "—"
        }
    }

    static func text(_ used: LastUsed) -> String {
        guard let date = used.date.value else { return "—" }
        let prefix = used.date.isEstimated ? "≈" : ""
        if case .runningProcess = used.evidence { return "now" }
        let days = Int(Date().timeIntervalSince(date) / 86_400)
        let age = days <= 0 ? "today" : days == 1 ? "1 day ago" : "\(days) days ago"
        return prefix + age
    }

    static func shortened(_ path: String, home: String) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static var defaultCacheFile: URL {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support"))
            .appendingPathComponent("Sightglass/scan-cache.json")
    }

    /// Says how old reused sizes are, so a saved figure is never read as fresh.
    static func reuseNote(_ m: ScanMetrics, savedSince: Date?, now: Date = Date()) -> String? {
        guard m.rootsReused > 0, let savedSince else { return nil }
        return "\(m.rootsReused) of \(m.rootsReused + m.rootsWalked) sizes reused from measurements up to "
            + "\(Format.duration(seconds: max(0, now.timeIntervalSince(savedSince)))) old (unchanged since); --refresh measures again."
    }

    static func metricsLine(_ m: ScanMetrics, validation: String?) -> String {
        var line = String(format: "Measured in %.1f s: %d roots walked, %d reused, %d entries (%.0f per second), peak memory %@",
                          m.wallSeconds, m.rootsWalked, m.rootsReused, m.entriesVisited, m.entriesPerSecond,
                          Format.bytes(m.peakFootprintBytes ?? m.peakResidentBytes).text)
        if let validation, m.rootsReused > 0 { line += "; cache checked by \(validation)" }
        return line
    }

    struct Table {
        var header: [String]
        var right: Set<Int>
        var rows: [[String]] = []

        init(_ header: [String], right: Set<Int>) {
            self.header = header
            self.right = right
        }

        mutating func add(_ row: [String]) { rows.append(row) }

        func render() -> String {
            let all = [header] + rows
            let widths = header.indices.map { i in all.map { $0[i].count }.max() ?? 0 }
            return all.map { row in
                row.enumerated().map { i, cell in
                    let pad = String(repeating: " ", count: max(widths[i] - cell.count, 0))
                    return right.contains(i) ? pad + cell : (i == row.count - 1 ? cell : cell + pad)
                }.joined(separator: "  ")
            }.joined(separator: "\n")
        }
    }
}

/// A command-line mistake.
public struct PackagesUsageError: Error, Equatable {
    /// What was wrong.
    public var message: String
    init(_ message: String) { self.message = message }
}
