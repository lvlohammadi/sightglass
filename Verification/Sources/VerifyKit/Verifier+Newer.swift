import Foundation
import SightglassEngine

/// Checks for numbers added after the first audit: cluster frequency, the per-process rows inside
/// `Attribution`, per-app network bytes, and the recorded history.
extension Verifier {
    // MARK: Cluster frequency

    /// Frequency of each cluster against the cycles and time the kernel counts for this tool's own
    /// busy children on each core type (`proc_pid_rusage` v6: `ri_pcycles`, `ri_user_ptime` …).
    /// A cluster runs at one frequency at a time, so a child that keeps it busy sees the cluster's
    /// frequency; the comparison is meaningful only while the children keep the cluster busy, so
    /// it is made in the load phase. `before`/`after` bracket Sightglass's whole command.
    func frequencyChecks(_ j: JSONValue, before: [Native.CoreCounters], after: [Native.CoreCounters],
                         eBefore: [Native.CoreCounters], eAfter: [Native.CoreCounters]) {
        guard !before.isEmpty else { return }
        let p = Native.frequencies(before: before, after: after).p
        let e = Native.frequencies(before: eBefore, after: eAfter).e
        let ref = "Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters)"
        add(Observation("cpu.performanceFrequencyHz", reference: ref, unit: .count,
                        sightglass: j["cpu"]["performanceFrequencyHz"].reading.map { $0 / 1e6 }, ref: p.map { $0 / 1e6 },
                        tolerance: (p ?? 0) / 1e6 * 0.05, toleranceText: "±5% (MHz)"))
        add(Observation("cpu.efficiencyFrequencyHz", reference: ref + ", background-priority children", unit: .count,
                        sightglass: j["cpu"]["efficiencyFrequencyHz"].reading.map { $0 / 1e6 }, ref: e.map { $0 / 1e6 },
                        tolerance: (e ?? 0) / 1e6 * 0.05, toleranceText: "±5% (MHz)"))
    }

    func loadCoreCounters(_ pids: [Int32]) -> [Native.CoreCounters] { pids.compactMap(Native.coreCounters) }

    // MARK: Per-process rows inside the attribution

    /// The engine's own aggregator over two sweeps, with every process listed: each owner's processes
    /// must add up to the owner (CPU, memory, energy, count), every process must belong to a listed
    /// owner, and the load children's rows must match their own counters over the same window.
    func attributionProcessesRound() {
        let source = SystemProcessSource()
        var aggregator = OwnerAggregator()
        aggregator.processLimit = 100_000
        let clock = SystemClock()
        let t0 = Clock.wall()
        _ = aggregator.aggregate(sweep: source.sweep(includeThreads: true), at: clock.now(), systemBusyCores: .unavailable("not needed"))
        Thread.sleep(forTimeInterval: Double(options.topInterval))
        let t1 = Clock.wall()
        guard let a = aggregator.aggregate(sweep: source.sweep(includeThreads: true), at: clock.now(), systemBusyCores: .unavailable("not needed")),
              let processes = a.processes else {
            note("attribution: the aggregator returned no process list")
            return
        }
        add(Observation("attribution.processesOmitted", reference: "every readable process listed when the limit allows", unit: .count,
                        sightglass: Double(a.processesOmitted), ref: 0, tolerance: 0))
        let byOwner = Dictionary(grouping: processes, by: \.ownerID)
        var unowned = 0
        for o in a.owners {
            let rows = byOwner[o.owner.id] ?? []
            let cpu = rows.compactMap(\.cpu.value).reduce(0, +)
            let energy = rows.compactMap(\.energyWatts.value).reduce(0, +)
            let memory = Double(rows.map(\.memoryBytes).reduce(0, +))
            add(Observation("attribution: Σ processes cpu = owner cpu (each owner)", reference: "the same window's process rows", unit: .oneCore,
                            sightglass: o.cpu.value, ref: cpu, tolerance: 1e-6))
            add(Observation("attribution: Σ processes memory = owner memory (each owner)", reference: "the same window's process rows", unit: .bytes,
                            sightglass: Double(o.memoryBytes), ref: memory, tolerance: 0))
            add(Observation("attribution: Σ processes energy = owner energy (each owner)", reference: "the same window's process rows", unit: .watts,
                            sightglass: o.energyWatts.value, ref: o.energyWatts.isAvailable ? energy : nil, tolerance: 1e-6))
            add(Observation("attribution: process count = owner processCount (each owner)", reference: "the same window's process rows", unit: .count,
                            sightglass: Double(o.processCount), ref: Double(rows.count), tolerance: 0))
        }
        let owners = Set(a.owners.map(\.owner.id))
        unowned = processes.filter { !owners.contains($0.ownerID) }.count
        add(Observation("attribution: process rows whose owner is not listed", reference: "every row belongs to one listed owner", unit: .count,
                        sightglass: Double(unowned), ref: 0, tolerance: 0))
        // Load children: their rows against their own counters over the window between the two sweeps.
        for pid in load?.cpuPids ?? [] {
            guard let row = processes.first(where: { $0.pid == pid }) else { continue }
            let v = [(t0, t1), (t0 + 0.05, t1), (t0, t1 - 0.05)].compactMap { recorder.childCPU(pid, from: $0.0, to: $0.1) }
            add(Observation("attribution.processes[].cpu (load child)", reference: "proc_pid_rusage of own child every 10 ms, between the sweeps",
                            unit: .oneCore, sightglass: row.cpu.value, ref: v.first, tolerance: 0.02, toleranceText: "±2 points outside bracket",
                            bracket: v.isEmpty ? nil : v.min()!...v.max()!))
        }
        if let m = load?.memoryPid, let row = processes.first(where: { $0.pid == m }) {
            let f = Footprint.parse(sh("/usr/bin/footprint", "-p", String(m)).output)
            add(Observation("attribution.processes[].memoryBytes (memory child)", reference: "footprint -p (read after)", unit: .bytes,
                            sightglass: Double(row.memoryBytes), ref: f, tolerance: max((f ?? 0) * 0.05, 1_048_576), toleranceText: "±5%"))
        }
    }

    // MARK: Per-app network

    /// `sightglass net apps --scope loopback` while the load child moves a known amount over loopback.
    /// The child's own byte count is not visible from here, so the reference is the loopback interface
    /// counter over the same window, which the child dominates at 50 MiB/s; the app holding the child
    /// must carry at least 90% of it, and no more than all of it.
    func networkAppsRound() {
        guard let child = load?.loopbackPid else { return }
        let r = RunningCommand(options.sightglass, ["net", "apps", "--json", "--scope", "loopback", "--interval", String(options.topInterval),
                                                    "--count", "200"]).wait()
        guard r.status == 0, let j = JSONValue.parse(r.output) else { note("net apps failed: \(r.status) \(r.error.prefix(200))"); return }
        let rows = (j["value"].isNull ? j : j["value"]).array
        let width = Double(options.topInterval)
        let placements = Self.placements(started: r.started, ended: r.ended, interval: width)
        let lo = placements.compactMap { p in recorder.interfaceRateRange("lo0", from: p.start, to: p.end, received: true) }
        guard let low = lo.map(\.lowerBound).min(), let high = lo.map(\.upperBound).max() else { return }
        // Rows carry the app (owner) name, not pids; the child's owner comes from this round's process sweep.
        // The child may be left out of that sweep (500 rows by CPU); it belongs to the same app as this tool.
        let owner = ownerOfPid[child] ?? ownerOfPid[getpid()]
        let row = rows.first { owner != nil && $0["app"]["name"].string == owner }
        let down = row?["rate"]["rxBytesPerSecond"].double
        // Up to 1% over the highest lo0 reading: Sightglass divides by its own measured interval,
        // and a few milliseconds of timing in a 2-s window is about 0.3% (seen at 47 MB/s).
        let accepted = (0.9 * low)...(1.01 * high)
        if let down, !accepted.contains(down) || row == nil {
            note(String(format: "loopback round outside: sightglass %.0f B/s, lo0 %.0f–%.0f B/s over %d placements, window %.2f–%.2f s",
                        down, low, high, lo.count, r.started, r.ended))
        } else if row == nil {
            note("loopback round without a row for \(owner ?? "no owner") (child in sweep: \(ownerOfPid[child] != nil)); apps: \(rows.prefix(5).compactMap { $0["app"]["name"].string })")
        }
        add(Observation("net apps: loopback receive rate of the app holding the load child", reference: "lo0 interface counter over the command's span (bracket)",
                        unit: .bytesPerSecond, sightglass: down, ref: (low + high) / 2, tolerance: 0, toleranceText: "90%–101% of lo0",
                        bracket: accepted, note: row == nil ? "no row for the owner of pid \(child) (\(owner ?? "unknown")) in net apps" : "interface bytes include headers (about 0.4% here)"))
    }

    // MARK: Recorded history

    /// The app's recorded history must show the load the tool is making, at the right time and size.
    /// Reads the database the owner's running app writes (read only). The span is 40 s of whole buckets
    /// ending 45–50 s ago, inside the load phase, so the recorder has written it. It is right only while
    /// one copy of the app records that database (see `RecorderLock` in SightglassHistory).
    func historyRound() {
        // Whole 5-second buckets (the store's finest owner tier), ending at least 45 s ago so they are
        // written: the history sums exactly these buckets, and the reference covers the same span.
        // A sample is written when its sweep ends, and with no window open the app sweeps processes
        // every 30 s, so a span ending 10 s ago often lacked its newest buckets (the 1.0.2 audit's
        // "about 84%"): 45 s is one sweep, one flush (5 s) and a margin.
        let end = ((Clock.wall() - 45) / 5).rounded(.down) * 5, start = end - 40
        let iso = ISO8601DateFormatter()
        // `history --from/--to` accepts whole seconds only (its own JSON prints fractions).
        iso.formatOptions = [.withInternetDateTime]
        let r = Shell.run(options.sightglass, ["history", "--from", iso.string(from: Date(timeIntervalSince1970: start)),
                                               "--to", iso.string(from: Date(timeIntervalSince1970: end)), "--count", "50", "--json"]
                                              + (options.historyDB.map { ["--db", $0] } ?? []))
        guard r.status == 0, let j = JSONValue.parse(r.output) else {
            note("history: nothing to check (\(r.error.prefix(160).trimmingCharacters(in: .whitespacesAndNewlines))); the app must be recording")
            return
        }
        // Nothing recorded at all in the span (only its range comes back): no copy of the app is
        // recording to this file, which is a setup to fix, not a reading to judge.
        if j["totals"].isNull, j["processes"].isNull {
            note("history: nothing was recorded in the span; run a copy of the app that records to \(options.historyDB ?? "the app's history file") (see --history-db)")
            return
        }
        let recorded = j["totals"]["cpu.total"]["average"].double
        if let ticks = recorder.shares(from: start, to: end) {
            add(Observation("history: cpu.total average over a load span", reference: "host_processor_info busy cores, same span", unit: .count,
                            sightglass: recorded, ref: ticks.busyCores, tolerance: 0.3, toleranceText: "±0.3 cores"))
        }
        let rows = j["processes"].array
        for pid in load?.cpuPids ?? [] {
            let row = rows.first { $0["pid"].double == Double(pid) }
            let reference = recorder.childCPU(pid, from: start, to: end).map { $0 * (end - start) }
            add(Observation("history: load child core-seconds", reference: "proc_pid_rusage of the child over the same span", unit: .seconds,
                            sightglass: row?["coreSeconds"].double ?? (row == nil ? 0 : nil), ref: reference,
                            tolerance: max((reference ?? 0) * 0.1, 0.5), toleranceText: "±max(10%, 0.5 s)",
                            note: row == nil ? "pid \(pid) not among the recorded processes" : nil))
        }
    }
}
