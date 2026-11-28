import CPrivate
import Foundation
import IOKit

/// One IOReport subscription over one or more (group, subgroup) pairs.
final class IOReportSubscription {
    let subscription: IOReportSubscriptionRef
    let subscribed: CFMutableDictionary
    let channelCount: Int

    /// `keep` filters individual channels (by name) so the kernel only fills what we will read.
    init?(groups: [(String, String?)], keep: ((_ group: String, _ subgroup: String, _ name: String) -> Bool)? = nil) {
        var merged: CFMutableDictionary?
        for (group, subgroup) in groups {
            guard let chans = IOReportCopyChannelsInGroup(group as CFString, subgroup as CFString?, 0, 0, 0) else { continue }
            if let m = merged {
                IOReportMergeChannels(m, chans, nil)
            } else {
                merged = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, chans)
            }
        }
        guard let desired = merged else { return nil }
        if let keep {
            // The dictionary is {"IOReportChannels": [channel dict, ...]}: replace the array with a filtered one.
            let dict = desired as NSMutableDictionary
            let all = (dict["IOReportChannels"] as? [NSDictionary]) ?? []
            dict["IOReportChannels"] = all.filter { ch in
                keep((IOReportChannelGetGroup(ch as CFDictionary) as String?) ?? "",
                     (IOReportChannelGetSubGroup(ch as CFDictionary) as String?) ?? "",
                     (IOReportChannelGetChannelName(ch as CFDictionary) as String?) ?? "")
            }
        }
        channelCount = ((desired as NSDictionary)["IOReportChannels"] as? [Any])?.count ?? 0
        guard channelCount > 0 else { return nil }
        var subbed: Unmanaged<CFMutableDictionary>?
        guard let sub = IOReportCreateSubscription(nil, desired, &subbed, 0, nil), let subbedDict = subbed?.takeRetainedValue() else {
            return nil
        }
        subscription = sub
        subscribed = subbedDict
    }

    func sample() -> CFDictionary? {
        IOReportCreateSamples(subscription, subscribed, nil)
    }
}

struct IOReportChannel {
    let group: String
    let subgroup: String
    let name: String
    let unit: String
    let format: Int32
    let value: Int64                  // simple channels
    let states: [(String, Int64)]     // state channels: name, residency
}

/// Decodes a samples (or delta) dictionary into Swift values.
func decodeIOReport(_ samples: CFDictionary) -> [IOReportChannel] {
    var out: [IOReportChannel] = []
    IOReportIterate(samples) { ch in
        let format = IOReportChannelGetFormat(ch)
        var states: [(String, Int64)] = []
        var value: Int64 = 0
        if format == 2 {
            let n = IOReportStateGetCount(ch)
            states.reserveCapacity(Int(n))
            for i in 0..<n {
                states.append(((IOReportStateGetNameForIndex(ch, i) as String?) ?? "?", IOReportStateGetResidency(ch, i)))
            }
        } else if format == 1 {
            value = IOReportSimpleGetIntegerValue(ch, 0)
        }
        out.append(IOReportChannel(
            group: (IOReportChannelGetGroup(ch) as String?) ?? "",
            subgroup: (IOReportChannelGetSubGroup(ch) as String?) ?? "",
            name: (IOReportChannelGetChannelName(ch) as String?) ?? "",
            unit: ((IOReportChannelGetUnitLabel(ch) as String?) ?? "").trimmingCharacters(in: .whitespaces),
            format: format, value: value, states: states))
        return 0 // kIOReportIterOk
    }
    return out
}

func energyToJoules(_ value: Int64, unit: String) -> Double? {
    switch unit {
    case "mJ": return Double(value) / 1e3
    case "uJ": return Double(value) / 1e6
    case "nJ": return Double(value) / 1e9
    default: return nil
    }
}

/// (frequency Hz, voltage mV) pairs from a pmgr `voltage-states*` property.
func readDVFSTable(_ key: String) -> [(hz: UInt32, mv: UInt32)]? {
    let pmgr = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/arm-io/pmgr")
    guard pmgr != 0 else { return nil }
    defer { IOObjectRelease(pmgr) }
    guard let data = ioProperty(pmgr, key) as? Data, data.count % 8 == 0 else { return nil }
    return data.withUnsafeBytes { raw in
        (0..<(data.count / 8)).map { i in
            (raw.loadUnaligned(fromByteOffset: i * 8, as: UInt32.self), raw.loadUnaligned(fromByteOffset: i * 8 + 4, as: UInt32.self))
        }
    }
}

private func startBusyThreads(_ n: Int, seconds: Double, qos: QualityOfService) -> DispatchGroup {
    let group = DispatchGroup()
    for _ in 0..<n {
        group.enter()
        let t = Thread {
            let end = Date().addingTimeInterval(seconds)
            var x: UInt64 = 1
            while Date() < end { for _ in 0..<20_000 { x = x &* 6364136223846793005 &+ 1442695040888963407 } }
            if x == 0 { print("") }
            group.leave()
        }
        t.qualityOfService = qos
        t.start()
    }
    return group
}

/// Average frequency over the non-idle residency, mapping the LAST table.count states onto the table.
private func averageFrequency(states: [(String, Int64)], table: [(hz: UInt32, mv: UInt32)]) -> (activeShare: Double, hz: Double)? {
    let total = states.reduce(Int64(0)) { $0 + $1.1 }
    guard total > 0, states.count >= table.count, !table.isEmpty else { return nil }
    let active = Array(states.suffix(table.count))
    let activeTotal = active.reduce(Int64(0)) { $0 + $1.1 }
    guard activeTotal > 0 else { return (0, 0) }
    var hz = 0.0
    for (i, s) in active.enumerated() { hz += Double(table[i].hz) * Double(s.1) / Double(activeTotal) }
    return (Double(activeTotal) / Double(total), hz)
}

func probeIOReport() {
    section("7. IOReport")

    // ---- what groups exist at all
    if let all = IOReportCopyAllChannels(0, 0), let list = (all as NSDictionary)["IOReportChannels"] as? [NSDictionary] {
        var groups: [String: Int] = [:]
        for ch in list {
            let g = (IOReportChannelGetGroup(ch as CFDictionary) as String?) ?? "?"
            let sg = (IOReportChannelGetSubGroup(ch as CFDictionary) as String?) ?? ""
            groups["\(g) / \(sg)", default: 0] += 1
        }
        print("  IOReportCopyAllChannels: \(list.count) channels in \(groups.count) group/subgroup pairs")
        for k in groups.keys.sorted() where k.hasPrefix("Energy Model") || k.hasPrefix("CPU Stats") || k.hasPrefix("GPU Stats") || k.hasPrefix("PMP") || k.hasPrefix("AMC Stats") {
            print("    \(k): \(groups[k]!)")
        }
    } else {
        unavailable("IOReportCopyAllChannels", "returned nil")
    }

    // ---- frequency tables
    var tables: [String: [(hz: UInt32, mv: UInt32)]] = [:]
    for key in ["voltage-states1-sram", "voltage-states5-sram", "voltage-states9", "voltage-states9-sram", "voltage-states1", "voltage-states5", "voltage-states8"] {
        if let t = readDVFSTable(key) {
            tables[key] = t
            print("  pmgr \(key) (\(t.count) entries): " + t.map { "\($0.hz)/\($0.mv)" }.joined(separator: " "))
        } else {
            print("  pmgr \(key): absent")
        }
    }

    // ---- Energy Model
    guard let energy = IOReportSubscription(groups: [("Energy Model", nil)]) else {
        unavailable("IOReport Energy Model subscription", "IOReportCopyChannelsInGroup/IOReportCreateSubscription returned nil")
        return
    }
    print("  Energy Model: subscribed to \(energy.channelCount) channels")
    let clock = ContinuousClock()

    func energyRun(label: String, busyThreads: Int) {
        guard let s0 = energy.sample() else {
            unavailable("IOReportCreateSamples", "nil")
            return
        }
        let t0 = clock.now
        if busyThreads > 0 {
            startBusyThreads(busyThreads, seconds: 2.0, qos: .userInteractive).wait()
        } else {
            usleep(2_000_000)
        }
        guard let s1 = energy.sample() else { return }
        let dt = durationUs(clock.now - t0) / 1e6
        guard let delta = IOReportCreateSamplesDelta(s0, s1, nil) else {
            unavailable("IOReportCreateSamplesDelta", "nil")
            return
        }
        let a = decodeIOReport(s0), b = decodeIOReport(s1), d = decodeIOReport(delta)
        print(String(format: "  -- Energy Model, %@, dt=%.3f s (raw t0 → raw t1, delta, watts)", label, dt))
        var frozen: [String] = [], advancing: [String] = []
        let headline: Set<String> = ["CPU Energy", "GPU Energy", "GPU", "ANE", "DRAM", "ECPU", "PCPU", "ECPU0", "PCPU0", "GPU SRAM", "DISP", "DCS", "AMCC"]
        for i in d.indices {
            let ch = d[i]
            let raw0 = i < a.count ? a[i].value : -1, raw1 = i < b.count ? b[i].value : -1
            let watts = energyToJoules(ch.value, unit: ch.unit).map { $0 / dt }
            if ch.value != 0 || headline.contains(ch.name) {
                print("    " + pad(ch.name, 14) + pad("[\(ch.unit)]", 6) + "\(raw0) → \(raw1)  Δ=\(ch.value)  " + (watts.map { String(format: "%.3f W", $0) } ?? "-"))
            }
            if ch.value == 0 { frozen.append(ch.name) } else { advancing.append(ch.name) }
        }
        let nonZeroRaw = b.filter { $0.value != 0 }.count
        print("    ADVANCING (\(advancing.count)): \(advancing.joined(separator: ", "))")
        print("    ZERO DELTA: \(frozen.count) of \(d.count) channels (\(nonZeroRaw) channels hold a non-zero absolute value, so they were counted once and then stopped)")
    }
    energyRun(label: "idle", busyThreads: 0)
    energyRun(label: "4 busy threads (userInteractive)", busyThreads: 4)

    // ---- CPU Stats
    if let cpu = IOReportSubscription(groups: [("CPU Stats", "CPU Core Performance States"), ("CPU Stats", "CPU Complex Performance States")]) {
        print("  CPU Stats: subscribed to \(cpu.channelCount) channels")
        func cpuRun(label: String, busyThreads: Int) {
            guard let s0 = cpu.sample() else { return }
            if busyThreads > 0 { startBusyThreads(busyThreads, seconds: 2.0, qos: .userInteractive).wait() } else { usleep(2_000_000) }
            guard let s1 = cpu.sample(), let delta = IOReportCreateSamplesDelta(s0, s1, nil) else { return }
            print("  -- CPU Stats, \(label)")
            for ch in decodeIOReport(delta) {
                let total = ch.states.reduce(Int64(0)) { $0 + $1.1 }
                let line = ch.states.filter { $0.1 > 0 }.map { String(format: "%@=%.1f%%", $0.0, total > 0 ? 100 * Double($0.1) / Double(total) : 0) }.joined(separator: " ")
                let table = ch.name.hasPrefix("E") ? tables["voltage-states1-sram"] : tables["voltage-states5-sram"]
                var freq = ""
                if let table, let f = averageFrequency(states: ch.states, table: table) {
                    freq = String(format: " → active %.1f%%, avg active freq %.0f MHz", f.activeShare * 100, f.hz / 1e6)
                }
                print("    [\(ch.subgroup)] \(ch.name) unit='\(ch.unit)' states=\(ch.states.count) (\(ch.states.map(\.0).joined(separator: ","))) total=\(total)")
                print("        \(line)\(freq)")
            }
        }
        cpuRun(label: "idle", busyThreads: 0)
        cpuRun(label: "4 busy threads (userInteractive)", busyThreads: 4)
        bench("IOReport CPU Stats: CreateSamples (\(cpu.channelCount) ch)") { _ = cpu.sample() }
        if let s0 = cpu.sample(), let s1 = cpu.sample() {
            bench("IOReport CPU Stats: SamplesDelta + decode") {
                if let d = IOReportCreateSamplesDelta(s0, s1, nil) { _ = decodeIOReport(d) }
            }
        }
    } else {
        unavailable("IOReport CPU Stats subscription", "nil")
    }

    // ---- GPU Stats
    if let gpu = IOReportSubscription(groups: [("GPU Stats", "GPU Performance States")]) {
        print("  GPU Stats / GPU Performance States: subscribed to \(gpu.channelCount) channels")
        for round in 0..<3 {
            guard let s0 = gpu.sample() else { break }
            usleep(1_000_000)
            guard let s1 = gpu.sample(), let delta = IOReportCreateSamplesDelta(s0, s1, nil) else { break }
            for ch in decodeIOReport(delta) {
                let total = ch.states.reduce(Int64(0)) { $0 + $1.1 }
                let line = ch.states.filter { $0.1 > 0 }.map { String(format: "%@=%.1f%%", $0.0, total > 0 ? 100 * Double($0.1) / Double(total) : 0) }.joined(separator: " ")
                if round == 0 {
                    print("    channel \(ch.name) unit='\(ch.unit)' states=\(ch.states.count) (\(ch.states.map(\.0).joined(separator: ","))) total=\(total)")
                }
                // P1...P13 map onto the 13 non-zero entries of voltage-states9 (sgx "gpu-num-perf-states" = 13).
                // IOReport lists P14 and P15 as well; they stay at zero residency on this machine.
                var extra = ""
                if let t = tables["voltage-states9"] {
                    let table = t.filter { $0.hz > 0 }
                    let active = ch.states.filter { $0.0 != "OFF" && $0.0 != "IDLE" }
                    let activeTotal = active.reduce(Int64(0)) { $0 + $1.1 }
                    var hz = 0.0
                    if activeTotal > 0 {
                        for (i, s) in active.enumerated() where i < table.count { hz += Double(table[i].hz) * Double(s.1) / Double(activeTotal) }
                    }
                    let beyond = active.dropFirst(table.count).reduce(Int64(0)) { $0 + $1.1 }
                    extra = String(format: " → GPU active %.1f%%, avg active freq %.0f MHz (residency in states beyond the table: %lld)",
                                   total > 0 ? 100 * Double(activeTotal) / Double(total) : 0, hz / 1e6, beyond)
                }
                print("    1 s delta \(ch.name): \(line)\(extra)")
            }
            let acc = ioService(matchingClass: "IOAccelerator")
            if acc != 0 {
                if let g = readGPUStats(acc) { print("      (IOAccelerator Device Utilization % at the same moment: \(g.deviceUtilization))") }
                IOObjectRelease(acc)
            }
        }
        bench("IOReport GPU Performance States: CreateSamples (\(gpu.channelCount) ch)") { _ = gpu.sample() }
    } else {
        unavailable("IOReport GPU Stats subscription", "nil")
    }

    bench("IOReport Energy Model: CreateSamples (\(energy.channelCount) ch)") { _ = energy.sample() }
    if let s0 = energy.sample(), let s1 = energy.sample() {
        bench("IOReport Energy Model: SamplesDelta + decode") {
            if let d = IOReportCreateSamplesDelta(s0, s1, nil) { _ = decodeIOReport(d) }
        }
    }
    if let all = IOReportSubscription(groups: [("Energy Model", nil), ("CPU Stats", "CPU Core Performance States"), ("CPU Stats", "CPU Complex Performance States"), ("GPU Stats", "GPU Performance States")]) {
        var prev = all.sample()
        bench("IOReport ALL (energy+cpu+gpu, \(all.channelCount) ch): sample + delta + decode") {
            guard let cur = all.sample() else { return }
            if let p = prev, let d = IOReportCreateSamplesDelta(p, cur, nil) { _ = decodeIOReport(d) }
            prev = cur
        }
        bench("IOReport ALL: sample + delta + decode", iterations: 200, gapMs: 50) {
            guard let cur = all.sample() else { return }
            if let p = prev, let d = IOReportCreateSamplesDelta(p, cur, nil) { _ = decodeIOReport(d) }
            prev = cur
        }
    }
    // What the engine actually needs once the frozen channels are dropped.
    if let lean = IOReportSubscription(
        groups: [("Energy Model", nil), ("CPU Stats", "CPU Core Performance States"), ("CPU Stats", "CPU Complex Performance States"), ("GPU Stats", "GPU Performance States")],
        keep: { group, _, name in group != "Energy Model" || name == "GPU Energy" }) {
        var prev = lean.sample()
        bench("IOReport LEAN (GPU Energy + CPU residency + GPUPH, \(lean.channelCount) ch): sample + delta + decode") {
            guard let cur = lean.sample() else { return }
            if let p = prev, let d = IOReportCreateSamplesDelta(p, cur, nil) { _ = decodeIOReport(d) }
            prev = cur
        }
        bench("IOReport LEAN: sample + delta + decode", iterations: 200, gapMs: 50) {
            guard let cur = lean.sample() else { return }
            if let p = prev, let d = IOReportCreateSamplesDelta(p, cur, nil) { _ = decodeIOReport(d) }
            prev = cur
        }
    }
    if let tiny = IOReportSubscription(
        groups: [("Energy Model", nil), ("CPU Stats", "CPU Complex Performance States"), ("GPU Stats", "GPU Performance States")],
        keep: { group, _, name in group == "Energy Model" ? name == "GPU Energy" : (name == "ECPU" || name == "PCPU" || name == "GPUPH") }) {
        var prev = tiny.sample()
        bench("IOReport TINY (GPU Energy + ECPU + PCPU + GPUPH, \(tiny.channelCount) ch): sample + delta + decode") {
            guard let cur = tiny.sample() else { return }
            if let p = prev, let d = IOReportCreateSamplesDelta(p, cur, nil) { _ = decodeIOReport(d) }
            prev = cur
        }
        bench("IOReport TINY: sample + delta + decode", iterations: 200, gapMs: 50) {
            guard let cur = tiny.sample() else { return }
            if let p = prev, let d = IOReportCreateSamplesDelta(p, cur, nil) { _ = decodeIOReport(d) }
            prev = cur
        }
    }
    bench("IOReport subscription setup, Energy Model (one-off)", iterations: 50) { _ = IOReportSubscription(groups: [("Energy Model", nil)]) }
}
