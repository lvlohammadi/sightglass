// Benchmarks for the Sightglass history store. Prints a table.
//
//   swift run -c release sightglass-history-bench            full run (about 8 minutes)
//   swift run -c release sightglass-history-bench --quick    30-second writer run instead of 5 minutes
//
// Everything is written to a temporary folder that is removed at the end.

import Darwin
import Foundation
import SightglassEngine
import SightglassHistory

// MARK: Helpers

struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func seconds(_ d: Duration) -> Double {
    Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
}

func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
    let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
    return user + system
}

func percentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
}

func mb(_ bytes: Int64) -> String { String(format: "%.2f MB", Double(bytes) / 1_048_576) }
func ms(_ s: Double) -> String { String(format: "%.3f ms", s * 1_000) }

var rows: [(String, String, String)] = []
@MainActor func row(_ section: String, _ name: String, _ value: String) {
    rows.append((section, name, value))
    print("  \(name): \(value)")
    fflush(stdout)
}

let quick = CommandLine.arguments.contains("--quick")
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sightglass-history-bench-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }

let seriesList: [SeriesDescriptor] = [.cpuTotal, .cpuUser, .cpuSystem, .memoryUsed, .memoryApp, .memoryWired, .memoryCompressed,
                                      .memoryCached, .swapUsed, .memoryPressure, .networkIn, .networkOut, .diskRead, .diskWrite,
                                      .gpuUtilization, .gpuMemory, .systemEnergy, .cpuTemperature, .gpuTemperature,
                                      .thermalPressure, .batteryCharge, .selfCPU, .selfMemory, .selfEnergy]
    + (0..<11).map { SeriesDescriptor.core($0) }   // 35 series, as on this Mac
let owners = (0..<600).map { Owner(id: OwnerID(kind: .process, key: "proc.\($0)"), name: "Process \($0)") }

func vitals(at time: Date, duration: Int64, rng: inout SplitMix64) -> VitalsSample {
    VitalsSample(time: time, durationNanoseconds: duration, values: seriesList.map { d in
        switch d.kind {
        case .counter: SeriesValue(d, Int64.random(in: 0...(duration * 4), using: &rng))
        case .gauge: SeriesValue(d, Int64.random(in: 0...18_000_000_000, using: &rng))
        }
    })
}

/// 600 processes, each its own owner (the worst case for the top-N reduction).
func usage(at time: Date, duration: Int64, rng: inout SplitMix64) -> UsageSample {
    UsageSample(time: time, durationNanoseconds: duration, owners: owners.enumerated().map { index, owner in
        let weight = Int64(600 - index)
        return OwnerReading(owner: owner, values: [
            .cpuTime: OwnerValue(weight * Int64.random(in: 0...(duration / 600), using: &rng)),
            .energy: OwnerValue(weight * Int64.random(in: 0...(duration / 60), using: &rng)),
            .diskRead: OwnerValue(Int64.random(in: 0...4_000_000, using: &rng)),
            .diskWrite: OwnerValue(Int64.random(in: 0...4_000_000, using: &rng)),
            .memory: OwnerValue(weight * Int64.random(in: 100_000...2_000_000, using: &rng)),
        ])
    })
}

func store(_ name: String) throws -> HistoryStore {
    try HistoryStore(configuration: HistoryConfiguration(fileURL: folder.appendingPathComponent("\(name).sqlite")))
}

let start = Date(timeIntervalSince1970: 1_800_000_000)
print("Sightglass history benchmark. \(ProcessInfo.processInfo.operatingSystemVersionString), \(ProcessInfo.processInfo.activeProcessorCount) cores")

// MARK: 1. Write tick cost

print("\n1. Write tick cost")
do {
    let s = try store("ticks")
    var rng = SplitMix64(seed: 1)
    let ticks = 2_000
    let samples = (0..<ticks).map { usage(at: start.addingTimeInterval(Double($0) * 5 + 4.9), duration: 5_000_000_000, rng: &rng) }
    var times: [Double] = []
    let cpu0 = cpuSeconds()
    let wall0 = ContinuousClock.now
    for sample in samples {
        let t0 = ContinuousClock.now
        await s.record(sample)   // includes the flush of the interval it closes
        times.append(seconds(ContinuousClock.now - t0))
    }
    await s.flush()
    let wall = seconds(ContinuousClock.now - wall0)
    let cpu = cpuSeconds() - cpu0
    row("Write", "Owner tick, 600 processes to top 10 + other, 7 measures (mean, incl. commit)", ms(wall / Double(ticks)))
    row("Write", "Owner tick p50 / p95 / max", "\(ms(percentile(times, 0.5))) / \(ms(percentile(times, 0.95))) / \(ms(times.max() ?? 0))")
    row("Write", "Owner tick CPU (mean)", ms(cpu / Double(ticks)))

    var vtimes: [Double] = []
    let vsamples = (0..<20_000).map { vitals(at: start.addingTimeInterval(20_000 + Double($0) + 0.5), duration: 1_000_000_000, rng: &rng) }
    let vcpu0 = cpuSeconds()
    let vwall0 = ContinuousClock.now
    for sample in vsamples {
        let t0 = ContinuousClock.now
        await s.record(sample)
        vtimes.append(seconds(ContinuousClock.now - t0))
    }
    await s.flush()
    let vwall = seconds(ContinuousClock.now - vwall0)
    row("Write", "Vitals tick, 35 series (mean, incl. commit every 5 s)", ms(vwall / Double(vsamples.count)))
    row("Write", "Vitals tick p50 / p95 / max", "\(ms(percentile(vtimes, 0.5))) / \(ms(percentile(vtimes, 0.95))) / \(ms(vtimes.max() ?? 0))")
    row("Write", "Vitals tick CPU (mean)", ms((cpuSeconds() - vcpu0) / Double(vsamples.count)))
}

// MARK: 2. Database size

print("\n2. Database size")
do {
    // One real day at full rate: vitals every second, owners every 5 seconds.
    let s = try store("day")
    var rng = SplitMix64(seed: 2)
    let t0 = ContinuousClock.now
    for second in 0..<86_400 {
        let now = start.addingTimeInterval(Double(second) + 0.9)
        await s.record(vitals(at: now, duration: 1_000_000_000, rng: &rng))
        if second % 5 == 4 { await s.record(usage(at: now, duration: 5_000_000_000, rng: &rng)) }
        if second % 60 == 59 { await s.maintain() }
    }
    await s.flush()
    let report = await s.maintain()
    let counts = try await s.rowCounts()
    await s.close()
    let elapsed = seconds(ContinuousClock.now - t0)
    row("Size", "One day at full rate: file (main + log)", mb(await s.diskBytes()))
    row("Size", "One day: used pages", mb(report.usedBytes))
    row("Size", "One day: rows per tier, vitals / owners", "\(counts.vitals) / \(counts.usage)")
    row("Size", "One day simulated in", String(format: "%.1f s", elapsed))
} catch {
    row("Size", "One day", "failed: \(error)")
}

// Steady state after 90 days: every tier full. Samples older than an hour are written at the
// width of the tier they end up in, so each lands as one row there, exactly as roll-up leaves it.
let steady = try store("steady")
do {
    var rng = SplitMix64(seed: 3)
    let now = start.addingTimeInterval(90 * 86_400)
    func span(_ from: Double, _ to: Double, every step: Double, owners ownerStep: Double) async {
        var t = now.addingTimeInterval(-from)
        while t < now.addingTimeInterval(-to) {
            t = t.addingTimeInterval(step)
            await steady.record(vitals(at: t, duration: Int64(step * 1e9), rng: &rng))
        }
        var u = now.addingTimeInterval(-from)
        while u < now.addingTimeInterval(-to) {
            u = u.addingTimeInterval(ownerStep)
            await steady.record(usage(at: u, duration: Int64(ownerStep * 1e9), rng: &rng))
        }
        await steady.flush()
    }
    let t0 = ContinuousClock.now
    await span(90 * 86_400, 7 * 86_400, every: 900, owners: 3_600)
    await span(7 * 86_400, 86_400, every: 60, owners: 300)
    await span(86_400, 3_600, every: 10, owners: 60)
    await span(3_600, 0, every: 1, owners: 5)
    let report = await steady.maintain()
    let counts = try await steady.rowCounts()
    row("Size", "90-day steady state: file (main + log)", mb(await steady.diskBytes()))
    row("Size", "90-day steady state: used pages", mb(report.usedBytes))
    row("Size", "90-day steady state: rows per tier, vitals / owners", "\(counts.vitals) / \(counts.usage)")
    row("Size", "Built in", String(format: "%.1f s", seconds(ContinuousClock.now - t0)))
}

// MARK: 3. Query latency

print("\n3. Query latency (90-day database, median / p95 of 30 runs)")
do {
    let reader = try await steady.makeReader()
    let end = start.addingTimeInterval(90 * 86_400)
    let ranges: [(String, TimeInterval, TimeInterval)] = [
        ("Live 2 min @1 s", 120, 1), ("1 h @10 s", 3_600, 10), ("6 h @1 min", 21_600, 60),
        ("24 h @5 min", 86_400, 300), ("7 d @30 min", 604_800, 1_800), ("90 d @1 d", 90 * 86_400, 86_400),
    ]
    func measure(_ name: String, _ body: () async throws -> Void) async throws {
        var times: [Double] = []
        for _ in 0..<30 {
            let t0 = ContinuousClock.now
            try await body()
            times.append(seconds(ContinuousClock.now - t0))
        }
        row("Query", name, "\(ms(percentile(times, 0.5))) / \(ms(percentile(times, 0.95)))")
    }
    for (label, length, step) in ranges {
        let range = DateInterval(start: end.addingTimeInterval(-length), end: end)
        try await measure("\(label): series cpu.total") { _ = try await reader.series(.cpuTotal, in: range, step: step) }
        try await measure("\(label): stacked owners, CPU, top 4") {
            _ = try await reader.stackedOwners(.cpuTime, in: range, step: step, top: 4)
        }
        try await measure("\(label): stretch totals, CPU owners") { _ = try await reader.ownerTotals(.cpuTime, in: range, limit: 5) }
    }
    try await measure("Ranking at one moment, 3 days ago") {
        _ = try await reader.ranking(.cpuTime, at: end.addingTimeInterval(-3 * 86_400), limit: 5)
    }
    try await measure("Same range one period earlier, 24 h") {
        _ = try await reader.previousPeriod(.cpuTotal, in: DateInterval(start: end.addingTimeInterval(-86_400), end: end),
                                            step: 300, period: 86_400)
    }

    print("\n5. Signature features (90-day database)")
    // Rewind: page through an hour at 1 s and a day at 10 s, as the interface would.
    for (label, length, step) in [("last hour @1 s", 3_600.0, 1.0), ("last 24 h @10 s", 86_400.0, 10.0)] {
        var cursor = ReplayCursor(source: reader, range: DateInterval(start: end.addingTimeInterval(-length), end: end),
                                  series: seriesList, measures: [.cpuTime, .memory], top: 5, step: step, pageSeconds: 300 * step)
        var frames = 0, pages: [Double] = []
        let t0 = ContinuousClock.now
        while true {
            let p0 = ContinuousClock.now
            guard let page = try await cursor.next() else { break }
            pages.append(seconds(ContinuousClock.now - p0))
            frames += page.count
        }
        let total = seconds(ContinuousClock.now - t0)
        row("Signature", "Replay \(label), 35 series + 2 rankings: whole range", "\(ms(total)) for \(frames) frames (\(Int(Double(frames) / total)) frames/s)")
        row("Signature", "Replay \(label): one 300-frame page, median / max", "\(ms(percentile(pages, 0.5))) / \(ms(pages.max() ?? 0))")
    }
    let crew: Set<OwnerID> = [owners[0].id, owners[1].id, owners[2].id]
    for (label, length) in [("1 h", 3_600.0), ("24 h", 86_400.0), ("7 d", 604_800.0)] {
        let range = DateInterval(start: end.addingTimeInterval(-length), end: end)
        try await measure("Receipt, 3 owners, \(label), with previous span") { _ = try await reader.receiptComparison(.owners(crew), in: range) }
    }
    for window in [BaselineWindow.week, .month] {
        try await measure("Baseline, one owner's CPU, \(window.rawValue) days") {
            _ = try await reader.baseline(.owner(owners[0].id, .cpuTime), window: window, asOf: end, timeZone: .current)
        }
    }
    try await measure("Baseline, cpu.total series, 30 days") {
        _ = try await reader.baseline(.series(.cpuTotal), window: .month, asOf: end, timeZone: .current)
    }
    try await measure("Sustained run check over 90 days, one owner") {
        _ = try await reader.sustained(.owner(owners[0].id, .cpuTime), above: 0.5, minutes: 10,
                                       in: DateInterval(start: end.addingTimeInterval(-3_600), end: end))
    }
    await steady.close()
    let fm = FileManager.default
    func size(_ suffix: String) -> Int64 {
        (try? fm.attributesOfItem(atPath: steady.configuration.fileURL.path + suffix)[.size] as? NSNumber)?.int64Value ?? 0
    }
    row("Size", "90-day steady state after close: main file / log", "\(mb(size(""))) / \(mb(size("-wal")))")
    let t0 = ContinuousClock.now
    let reopened = try HistoryStore(configuration: steady.configuration)
    let open = seconds(ContinuousClock.now - t0)
    let check = await reopened.openReport.integrityCheckSeconds
    row("Query", "Open 90-day database incl. quick_check", "\(ms(open)) (quick_check \(ms(check)))")
    await reopened.close()
}

// MARK: 4. Writer CPU over a real-time run

let runSeconds = quick ? 30 : 300
print("\n4. Writer CPU over a \(runSeconds)-second real-time run (vitals 1 Hz, 600 owners every 5 s, maintenance every 60 s)")
do {
    let s = try store("run")
    var rng = SplitMix64(seed: 4)
    let cpu0 = cpuSeconds()
    let wall0 = ContinuousClock.now
    var maintenance: [Double] = []
    var generation = 0.0
    for second in 0..<runSeconds {
        let target = wall0 + .seconds(second + 1)
        let now = Date()
        // Generating the samples is the engine's job; its CPU is measured and taken out.
        let before = cpuSeconds()
        let v = vitals(at: now, duration: 1_000_000_000, rng: &rng)
        let u = second % 5 == 4 ? usage(at: now, duration: 5_000_000_000, rng: &rng) : nil
        generation += cpuSeconds() - before
        await s.record(v)
        if let u { await s.record(u) }
        if second % 60 == 59 {
            let t0 = ContinuousClock.now
            await s.maintain()
            maintenance.append(seconds(ContinuousClock.now - t0))
        }
        try await Task.sleep(until: target, clock: .continuous)
    }
    await s.flush()
    let cpu = cpuSeconds() - cpu0
    let wall = seconds(ContinuousClock.now - wall0)
    row("Writer", "Process CPU over the run, all", String(format: "%.3f s in %.0f s = %.3f%% of one core", cpu, wall, cpu / wall * 100))
    row("Writer", "Writer CPU (all minus sample generation)",
        String(format: "%.3f s = %.3f%% of one core", cpu - generation, (cpu - generation) / wall * 100))
    row("Writer", "Maintenance pass (max)", ms(maintenance.max() ?? 0))
    if let error = await s.lastError { row("Writer", "Last error", error.description) }
}

// MARK: Table

print("\n| Section | Measure | Result |\n|---|---|---|")
for (section, name, value) in rows { print("| \(section) | \(name) | \(value) |") }
