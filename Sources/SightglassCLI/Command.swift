import AppKit
import Foundation
import SightglassAI
import SightglassDeveloper
import SightglassEngine
import SightglassHistory
import SightglassInsights
import SightglassNetwork
import SightglassPackages

public enum SightglassCommand {
    public static func main() async {
        let argv = Array(CommandLine.arguments.dropFirst())
        if let first = argv.first, DeveloperCLI.commands.contains(first) { exit(await DeveloperCLI.run(argv)) }
        if argv.first == "net" { exit(await NetworkCLI.run(Array(argv.dropFirst()))) }
        if argv.first == AICLI.command { exit(await AICLI.run(Array(argv.dropFirst()))) }
        if let first = argv.first, PackagesCLI.commands.contains(first) { exit(await PackagesCLI.run(argv)) }
        if let first = argv.first, InsightsCLI.commands.contains(first) {
            exit(await InsightsCLI.run(argv, diskHoldings: { await InsightsDiskHoldings.measure(folders: $0) }))
        }
        if let first = argv.first, HistoryCLI.commands.contains(first) { exit(await HistoryCLI.run(argv)) }
        if argv.first == MetricsCLI.command { exit(await MetricsCLI.run(Array(argv.dropFirst()))) }
        if argv.first == CaptureCLI.command { exit(await CaptureCLI.run(Array(argv.dropFirst()))) }
        do {
            let arguments = try Arguments.parse(Array(CommandLine.arguments.dropFirst()))
            switch arguments.command {
            case .help: print(arguments.helpFor.map(Arguments.usage(for:)) ?? Arguments.usage)
            case .version: print("sightglass \(SightglassVersion.current)")
            case .vitals: try await Commands.vitals(arguments)
            case .top: try await Commands.top(arguments)
            case .ports: try Commands.ports(arguments)
            }
        } catch let error as UsageError {
            FileHandle.standardError.write(Data(CLIUsage.error(error.message, command: argv.first.flatMap { Arguments.Command(rawValue: $0) != nil ? $0 : nil }).utf8))
            exit(64)
        } catch {
            FileHandle.standardError.write(Data("sightglass: \(error)\n".utf8))
            exit(1)
        }
    }
}

enum Commands {
    // MARK: Sampling

    /// Two samples `interval` apart: a rate needs both ends of a window.
    static func sample(interval: Double, tiers: SamplingPlan.TierSet) async throws -> Snapshot {
        // One window for every feed: the two samples a rate needs, `interval` apart.
        let plan = SamplingPlan(intervals: Dictionary(uniqueKeysWithValues: Feed.allCases.map { ($0, interval) }), includeThreads: true)
        var sources = EngineSources.system()
        sources.tunnel = SystemTunnelSource()
        let sampler = Sampler(sources: sources, plan: plan)
        await sampler.setFrequencyActive(true)
        await sampler.setGPUPowerActive(true)
        await sampler.sampleOnce(tiers)
        try await Task.sleep(for: .seconds(interval))
        return await sampler.sampleOnce(tiers)
    }

    static func printJSON<T: Encodable>(_ value: T) throws {
        let encoder = JSONOutput.encoder()
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    /// Prints `value` as JSON with top-level `source` (and `sampledAt`, when known) added, so
    /// every output says where its figures came from.
    static func printJSON<T: Encodable>(_ value: T, source: String, sampledAt: Date? = nil) throws {
        print(try jsonText(value, source: source, sampledAt: sampledAt))
    }

    static func jsonText<T: Encodable>(_ value: T, source: String, sampledAt: Date? = nil) throws -> String {
        let encoder = JSONOutput.encoder()
        let data = try encoder.encode(value)
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(decoding: data, as: UTF8.self)
        }
        object["source"] = source
        if let sampledAt { object["sampledAt"] = JSONOutput.timestamp(sampledAt) }
        let merged = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: merged, as: UTF8.self)
    }

    // MARK: The running app's sample

    /// The sample the running app shows, when it runs and answers within a second.
    static func appSample() async -> LiveSnapshotExchange.Answer? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: LiveSnapshotExchange.appBundleIdentifier).isEmpty else { return nil }
        return await LiveSnapshotClient.fetch()
    }

    /// Says where the figures came from when the running app supplied them.
    static func appSampleNote(_ answer: LiveSnapshotExchange.Answer) -> String {
        let age = max(0, answer.writtenAt.timeIntervalSince(answer.snapshot.timestamp))
        let time = answer.snapshot.timestamp.formatted(date: .omitted, time: .standard)
        return String(format: "From the running Sightglass app: the sample it shows, taken at %@ (%.1f s before it answered). Use --sample to sample here.",
                      time, age)
    }

    // MARK: vitals

    static func vitals(_ arguments: Arguments) async throws {
        if !arguments.sample, let answer = await appSample() {
            if arguments.json { return try printJSON(answer.snapshot, source: "app-live", sampledAt: answer.snapshot.timestamp) }
            print(VitalsText.render(answer.snapshot, interval: answer.snapshot.windows[.cpu].map { $0.end.timeIntervalSince($0.start ?? $0.end) } ?? 1,
                                    fromApp: true))
            print("\n" + appSampleNote(answer))
            return
        }
        let interval = arguments.interval ?? 1
        let s = try await sample(interval: interval, tiers: [.vitals, .sensors, .slow])
        if arguments.json { return try printJSON(s, source: "own-sample", sampledAt: s.timestamp) }
        print(VitalsText.render(s, interval: interval))
        print("\n" + ownSampleNote(arguments, interval: interval))
    }

    /// Says where the figures came from when this command sampled them itself.
    static func ownSampleNote(_ arguments: Arguments, interval: Double) -> String {
        arguments.sample
            ? String(format: "Sampled by this command over %.1f s (--sample).", interval)
            : String(format: "Sampled by this command over %.1f s: the Sightglass app is not running or did not answer.", interval)
    }

    // MARK: top

    struct TopOutput: Encodable {
        /// "app-live" (the running app's sample), "own-sample" or, from the history path, "app-history".
        var source: String
        var windowSeconds: Double
        var owners: [OwnerUsage]?
        var worktrees: [WorktreeUsage]?
        var other: OwnerUsage?
        /// What no row accounts for; rows plus remainder equal the machine's totals.
        var remainder: Remainder?
        var totalProcessCount: Int
        var unreadableProcessCount: Int
        var attributedCPUFraction: Reading<Double>
        /// Busy cores over the same window; rows plus the remainder's cpu add up to it.
        var busyCores: Reading<Double>
        /// When the window of `busyCores` started and ended (wall clock, microseconds).
        var windowStart: Date?
        var windowEnd: Date?
        var coreCount: Int
        /// The base of every cpu figure in this output. `sightglass vitals` gives cpu as a share of
        /// all cores instead; multiply it by `coreCount` to compare.
        var cpuConvention = "share of one core; 1.0 is one core fully busy"
    }

    struct ProcessRow: Encodable {
        var pid: Int32
        var name: String
        var owner: String
        var ownerKind: String
        /// Share of one core over the window.
        var cpu: Double
        var footprintBytes: UInt64
        /// CPU energy over the window, in watts.
        var energyWatts: Double
    }

    /// Process rows in the order `--by` asks for, busiest first; ties fall back to CPU, then memory.
    static func sorted(_ rows: [ProcessRow], by sort: Arguments.Sort) -> [ProcessRow] {
        rows.sorted { a, b in
            switch sort {
            case .cpu: break
            case .memory: if a.footprintBytes != b.footprintBytes { return a.footprintBytes > b.footprintBytes }
            case .energy: if a.energyWatts != b.energyWatts { return a.energyWatts > b.energyWatts }
            }
            return a.cpu != b.cpu ? a.cpu > b.cpu : a.footprintBytes > b.footprintBytes
        }
    }

    static func processes(_ arguments: Arguments) async throws {
        let interval = arguments.interval ?? 2
        let source = SystemProcessSource()
        let clock = ContinuousClock()
        let first = source.sweep()
        let start = clock.now
        try await Task.sleep(for: .seconds(interval))
        let second = source.sweep()
        let elapsed = (clock.now - start) / .seconds(1)
        var classifier = OwnerClassifier()
        let owners = classifier.classify(second.processes).owners
        let before = Dictionary(first.processes.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var rows: [ProcessRow] = second.processes.compactMap { p in
            guard let a = before[p.key], p.cpuTimeNanoseconds >= a.cpuTimeNanoseconds else { return nil }
            let owner = owners[p.pid]
            return ProcessRow(pid: p.pid, name: p.name, owner: owner?.name ?? "?", ownerKind: owner.map { kindLabel($0.id.kind) } ?? "?",
                              cpu: Double(p.cpuTimeNanoseconds - a.cpuTimeNanoseconds) / 1e9 / elapsed, footprintBytes: p.footprintBytes,
                              energyWatts: Double(p.energyNanojoules &- a.energyNanojoules) / 1e9 / elapsed)
        }
        rows = Array(sorted(rows, by: arguments.sort).prefix(arguments.count))
        if arguments.json { return try printJSON(rows) }
        var table = TextTable(columns: [.init("PID", align: .right), .init("PROCESS", maxWidth: 30), .init("OWNER", maxWidth: 24),
                                        .init("CPU", align: .right), .init("MEM", align: .right)])
        for r in rows {
            table.add([String(r.pid), r.name, r.owner, Format.cpuPercent(r.cpu) + "%", Format.bytes(r.footprintBytes).text])
        }
        print(table.render())
        print(String(format: "\nWindow %.2f s. Processes of other users are not readable without elevated access.", elapsed))
        print(ownSampleNote(arguments, interval: interval))
    }

    static func top(_ arguments: Arguments) async throws {
        // The running app's owners first (they carry worktree rows too); single processes are
        // listed by the app only while a view shows them, so --processes samples here.
        var live: LiveSnapshotExchange.Answer?
        if !arguments.sample, !arguments.processes, let answer = await appSample(), answer.snapshot.attribution != nil { live = answer }
        if live == nil, arguments.processes { return try await processes(arguments) }
        let interval = arguments.interval ?? 2
        let s: Snapshot
        if let live { s = live.snapshot } else { s = try await sample(interval: interval, tiers: [.vitals, .processes, .sensors]) }
        guard let attribution = s.attribution else {
            throw UsageError("No process data could be read on this Mac")
        }
        var owners = attribution.owners
        switch arguments.sort {
        case .cpu: break
        case .memory: owners.sort { $0.memoryBytes > $1.memoryBytes }
        case .energy: owners.sort { ($0.energyWatts.value ?? 0) > ($1.energyWatts.value ?? 0) }
        }
        let (shown, other) = TopN.top(owners, count: arguments.count)

        if arguments.json {
            return try printJSON(TopOutput(
                source: live == nil ? "own-sample" : "app-live",
                windowSeconds: attribution.elapsedSeconds,
                owners: arguments.worktrees ? nil : shown,
                worktrees: arguments.worktrees ? attribution.worktrees : nil,
                other: arguments.worktrees ? nil : other,
                remainder: attribution.remainder,
                totalProcessCount: attribution.totalProcessCount,
                unreadableProcessCount: attribution.unreadableProcessCount,
                attributedCPUFraction: attribution.attributedCPUFraction,
                busyCores: attribution.busyCores,
                windowStart: attribution.windowStart,
                windowEnd: attribution.windowEnd,
                coreCount: s.cpu.cores.count))
        }
        print(arguments.worktrees ? TopText.worktrees(attribution) : TopText.owners(shown, other: other, attribution: attribution))
        if let live { return print("\n" + appSampleNote(live)) }
        print("\n" + ownSampleNote(arguments, interval: interval))
    }

    // MARK: ports

    static func ports(_ arguments: Arguments) throws {
        var ports = SystemPortSource().listeningPorts(includeUDP: false)
        // One sweep, to say which app, agent or runtime each process belongs to.
        var classifier = OwnerClassifier()
        let owners = classifier.classify(SystemProcessSource().sweep().processes).owners
        for i in ports.indices { ports[i].owner = owners[ports[i].pid] }

        if arguments.json { return try printJSON(ports) }
        guard !ports.isEmpty else {
            print("No listening TCP ports are visible. Ports held by other users' processes need elevated access to see.")
            return
        }
        var table = TextTable(columns: [.init("PORT", align: .right), .init("PROTO"), .init("SCOPE"), .init("ADDRESSES", maxWidth: 40),
                                        .init("PID", align: .right), .init("PROCESS", maxWidth: 28), .init("OWNER", maxWidth: 28), .init("KIND")])
        for p in ports {
            table.add([String(p.port), p.proto, p.isLocalOnly ? "this Mac" : "network", p.addresses.joined(separator: ", "), String(p.pid),
                       p.processName, p.owner?.name ?? Text.dash, p.owner.map { kindLabel($0.id.kind) } ?? Text.dash])
        }
        print(table.render())
        print("\n\(ports.count) listening TCP \(ports.count == 1 ? "port" : "ports"). Ports held by other users' processes are not visible without elevated access.")
        print("Read by this command: the app does not record ports.")
    }

    static func kindLabel(_ kind: OwnerKind) -> String {
        switch kind {
        case .containerRuntime: "container runtime"
        case .modelServer: "model server"
        case .agentSession: "agent"
        case .app: "app"
        case .appExtension: "extension"
        case .process: "process"
        case .system: "macOS"
        case .other: "other"
        }
    }
}

enum VitalsText {
    /// `fromApp` says the snapshot is the running app's, so its own cost is the app's, not this command's.
    static func render(_ s: Snapshot, interval: Double, fromApp: Bool = false) -> String {
        let m = s.machine
        var head = "Sightglass \(SightglassVersion.current) · \(m.modelName) · \(m.shortChip) · \(Format.bytes(m.memoryBytes).text) · macOS \(m.osVersion)"
        if let up = s.uptimeSeconds { head += " · up \(Format.duration(seconds: up))" }

        func row(_ label: String, _ text: String) -> String { label.padding(toLength: max(10, label.count + 1), withPad: " ", startingAt: 0) + text }
        var lines = [head, ""]

        let load = s.cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " ")
        lines.append(row("CPU", "\(Text.percent(s.cpu.total))   user \(Text.percent(s.cpu.user))  system \(Text.percent(s.cpu.system))" + (load.isEmpty ? "" : "   load \(load)")))
        lines.append(row("", "performance \(Text.percent(s.cpu.performanceAverage))  efficiency \(Text.percent(s.cpu.efficiencyAverage))   \(m.performanceCores) performance + \(m.efficiencyCores) efficiency cores"))

        let mem = s.memory
        lines.append(row("Memory", "\(Text.percent(mem.usedFraction))   \(Text.bytes(mem.usedBytes)) of \(Format.bytes(mem.totalBytes).text)   pressure \(mem.pressure.value?.rawValue ?? Text.dash)   swap \(Text.bytes(mem.swapUsedBytes))"))
        lines.append(row("", "app \(Text.bytes(mem.appBytes))  wired \(Text.bytes(mem.wiredBytes))  compressed \(Text.bytes(mem.compressedBytes))  cached \(Text.bytes(mem.cachedBytes))"))

        lines.append(row("GPU", "\(Text.percent(s.gpu.utilization))   \(Text.bytes(s.gpu.memoryInUseBytes)) in use   power \(Text.watts(s.gpu.powerWatts))"))

        var net = "↓ \(Text.rate(s.network.downBytesPerSecond))  ↑ \(Text.rate(s.network.upBytesPerSecond))"
        if let name = s.network.primaryName { net += "   \(s.network.primaryDisplayName ?? name) (\(name))" } else { net += "   no default route" }
        lines.append(row("Network", net))

        if let boot = s.disk.bootVolume {
            lines.append(row("Disk", "\(Format.diskBytes(boot.totalBytes).text), \(Format.volumeFree(boot))   read \(Text.rate(s.disk.readBytesPerSecond))  write \(Text.rate(s.disk.writeBytesPerSecond))"))
        } else {
            lines.append(row("Disk", "\(Text.dash)   read \(Text.rate(s.disk.readBytesPerSecond))  write \(Text.rate(s.disk.writeBytesPerSecond))"))
        }

        var power = Text.watts(s.battery.systemPowerWatts)
        if s.battery.isPresent {
            power += "   battery \(Text.percent(s.battery.chargeFraction))"
            if let left = s.battery.timeRemainingSeconds.value { power += " · ≈\(Format.duration(seconds: left)) left" }
            if s.battery.isOnACPower.value == true { power += " · on AC" }
            power += "   adapter \(Text.watts(s.battery.adapterWatts))"
            power += "   health \(Text.percent(s.battery.healthFraction)) · \(s.battery.cycleCount.value.map { "\($0) cycles" } ?? Text.dash)"
        }
        lines.append(row("Power", power))

        let fans: String = {
            switch s.thermal.fans {
            case .measured(let f), .estimated(let f):
                let mark = s.thermal.fans.isEstimated ? "≈" : ""
                return f.isEmpty ? "no fans" : "fans " + f.map { mark + Format.grouped(Int($0.rpm.rounded())) }.joined(separator: " · ") + " rpm"
            case .unavailable: return "fans \(Text.dash)"
            }
        }()
        lines.append(row("Thermal", "\(Text.celsius(s.thermal.cpuTemperatureCelsius))   \(fans)   state \(s.thermal.pressure.value?.rawValue ?? Text.dash)"))
        lines.append(row("Itself", "\(Text.bytes(s.selfCost.footprintBytes)) (\(fromApp ? "the running Sightglass app, not this command" : "this command, not the app"))"))
        lines.append("")
        lines.append(String(format: "Rates measured over %.2f s. — unavailable, never shown as zero. ≈ estimated.", interval))
        return lines.joined(separator: "\n")
    }
}

enum TopText {
    static func owners(_ owners: [OwnerUsage], other: OwnerUsage?, attribution: Attribution) -> String {
        var table = TextTable(columns: [
            .init("OWNER", maxWidth: 30), .init("KIND"), .init("CPU", align: .right), .init("MEM", align: .right),
            .init("ENERGY", align: .right), .init("DISK R", align: .right), .init("DISK W", align: .right),
            .init("PROCS", align: .right), .init("TOP PROCESS", maxWidth: 24),
        ])
        for o in owners + (other.map { [$0] } ?? []) {
            let kind: String = o.owner.id.kind == .agentSession && o.sessionCount > 1
                ? "agent ×\(o.sessionCount)" : Commands.kindLabel(o.owner.id.kind)
            table.add([o.owner.name, kind, Text.cpu(o.cpu), Format.bytes(o.memoryBytes).text,
                       Text.watts(o.energyWatts), Text.rate(o.diskReadBytesPerSecond), Text.rate(o.diskWriteBytesPerSecond),
                       String(o.processCount), o.owner.id.kind == .other ? "" : o.topProcessName])
        }
        if let r = attribution.remainder {
            table.add([Remainder.name, "remainder", Text.cpu(r.cpu), Text.bytes(r.memoryBytes),
                       Text.watts(r.energyWatts), Text.dash, Text.dash, String(attribution.unreadableProcessCount), ""])
        }
        return table.render() + "\n\n" + footer(attribution)
    }

    static func worktrees(_ attribution: Attribution) -> String {
        var table = TextTable(columns: [.init("WORKTREE", maxWidth: 40), .init("CPU", align: .right), .init("MEM", align: .right),
                                        .init("ENERGY", align: .right), .init("PROCS", align: .right), .init("OWNERS", maxWidth: 40),
                                        .init("PATH", maxWidth: 60)])
        for w in attribution.worktrees {
            table.add([w.title, Text.cpu(w.cpu), Format.bytes(w.memoryBytes).text, Text.watts(w.energyWatts),
                       String(w.processCount), w.path == nil ? "" : w.ownerNames.prefix(3).joined(separator: ", "),
                       w.path.map(shortenHome) ?? ""])
        }
        // The same remainder row as the owners table, so the rows add up to the machine's total here too.
        if let r = attribution.remainder {
            table.add([Remainder.name, Text.cpu(r.cpu), Text.bytes(r.memoryBytes), Text.watts(r.energyWatts),
                       String(attribution.unreadableProcessCount), "", ""])
        }
        return table.render() + "\n\n" + footer(attribution)
    }

    static func footer(_ a: Attribution) -> String {
        var parts: [String] = []
        if let busy = a.busyCores.value {
            parts.append("busy \(Format.cpuPercent(busy))% (\(Format.fixed(busy, decimals: 2)) cores)")
        }
        if let covered = a.attributedCPUFraction.value {
            parts.append("\(Format.percent(covered))% of CPU activity attributed")
        }
        parts.append("\(a.totalProcessCount) processes, \(a.unreadableProcessCount) not readable without elevated access")
        parts.append(String(format: "window %.2f s", a.elapsedSeconds))
        return parts.joined(separator: " · ")
            + "\nCPU is a share of one core (100% = one core busy). Rows plus the remainder add up to the machine's total."
            + "\nEnergy per row is CPU energy; the remainder's power includes display, GPU and memory."
    }

    static func shortenHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        // On a path-component boundary only: another account's "/Users/dev2" is not "~2".
        guard home.count > 1 else { return path }
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
