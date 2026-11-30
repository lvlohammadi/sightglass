import Foundation
import SightglassEngine

/// Values printed by `sightglass vitals` (text), keyed by what they are.
public struct VitalsTextValues: Sendable, Equatable {
    public var values: [String: String] = [:]

    public static func parse(_ text: String) -> VitalsTextValues {
        var v = VitalsTextValues()
        func grab(_ pattern: String, _ names: [String]) {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return }
            for (i, name) in names.enumerated() {
                if let r = Range(m.range(at: i + 1), in: text) { v.values[name] = String(text[r]) }
            }
        }
        grab(#"CPU\s+(\S+)%\s+user (\S+)%\s+system (\S+)%"#, ["cpu.total", "cpu.user", "cpu.system"])
        grab(#"performance (\S+)%\s+efficiency (\S+)%"#, ["cpu.performance", "cpu.efficiency"])
        grab(#"Memory\s+(\S+)%\s+(\S+ \S+) of (\S+ \S+)\s+pressure (\S+)\s+swap (\S+ \S+)"#,
             ["memory.percent", "memory.used", "memory.total", "memory.pressure", "memory.swap"])
        grab(#"app (\S+ \S+)\s+wired (\S+ \S+)\s+compressed (\S+ \S+)\s+cached (\S+ \S+)"#,
             ["memory.app", "memory.wired", "memory.compressed", "memory.cached"])
        grab(#"GPU\s+(\S+)%\s+(\S+ \S+) in use"#, ["gpu.percent", "gpu.memory"])
        // "Disk      494 GB, free 12.8 GB · ≈ 3.3 GB more can be purged": free now, then what macOS can purge.
        grab(#"Disk\s+(\S+ \S+), free (\S+ \S+)(?: · ≈\s?(\S+ \S+) more can be purged)?"#, ["disk.total", "disk.free", "disk.purgeable"])
        grab(#"Power\s+(\S+) W"#, ["power.watts"])
        grab(#"battery (\S+)%"#, ["battery.percent"])
        grab(#"adapter (\S+) W"#, ["battery.adapter"])
        grab(#"health (\S+)% · (\S+) cycles"#, ["battery.health", "battery.cycles"])
        grab(#"Thermal\s+(\S+) °C"#, ["thermal.cpu"])
        return v
    }
}

/// Parses "14.6 GB", "460 GB", "512 MB" back into bytes (binary, as Sightglass prints them).
func bytesFromText(_ s: String?) -> Double? {
    guard let s else { return nil }
    let parts = s.split(separator: " ")
    guard parts.count == 2, let v = Double(parts[0]) else { return nil }
    let m: [Substring: Double] = ["B": 1, "KB": 1024, "MB": 1_048_576, "GB": 1_073_741_824, "TB": 1_099_511_627_776]
    return m[parts[1]].map { v * $0 }
}

/// Parses "69.4 GB" back into bytes with decimal units, as storage is printed.
func decimalBytesFromText(_ s: String?) -> Double? {
    guard let s else { return nil }
    let parts = s.split(separator: " ")
    guard parts.count == 2, let v = Double(parts[0]) else { return nil }
    let m: [Substring: Double] = ["B": 1, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12]
    return m[parts[1]].map { v * $0 }
}

extension Verifier {
    /// The text and JSON commands sample the same seconds side by side. Values that do not move
    /// must print identically; moving values must agree to within the window offset.
    func textVersusJSON(text: String, json j: JSONValue) {
        let t = VitalsTextValues.parse(text)
        let ref = "same value in --json, formatted with the engine's Format"
        func pct(_ key: String, _ reading: Double?, tol: Double) {
            add(Observation("text: \(key)", reference: ref, unit: .count, sightglass: t.values[key].flatMap(Double.init),
                            ref: reading.map { Double(Format.percent($0)) ?? .nan }, tolerance: tol, toleranceText: "±\(Int(tol)) printed point(s)"))
        }
        pct("cpu.total", j["cpu"]["total"].reading, tol: 5)
        pct("memory.percent", j["memory"]["usedFraction"].reading, tol: 1)
        pct("battery.percent", j["battery"]["chargeFraction"].reading, tol: 0)
        pct("battery.health", j["battery"]["healthFraction"].reading, tol: 0)

        func exact(_ key: String, _ expected: String?) {
            add(.text("text: \(key)", reference: ref, sightglass: t.values[key], ref: expected))
        }
        exact("memory.total", Format.bytes(UInt64(j["memory"]["totalBytes"].double ?? 0)).text)
        exact("memory.pressure", j["memory"]["pressure"].readingString)
        exact("battery.cycles", j["battery"]["cycleCount"].reading.map { String(Int($0)) })
        exact("battery.adapter", j["battery"]["adapterWatts"].reading.map(Format.watts))
        let boot = j["disk"]["volumes"].array.first { $0["isBoot"].bool == true }
        // Storage is printed in decimal units, as Finder shows it (memory stays binary).
        exact("disk.total", boot?["totalBytes"].double.map { Format.diskBytes(UInt64($0)).text })

        func bytes(_ key: String, _ reading: Double?, tolMiB: Double) {
            add(Observation("text: \(key)", reference: ref, unit: .bytes, sightglass: bytesFromText(t.values[key]), ref: reading,
                            tolerance: tolMiB * 1_048_576, toleranceText: "±\(Int(tolMiB)) MiB (rounding + window)"))
        }
        bytes("memory.used", j["memory"]["usedBytes"].reading, tolMiB: 160)
        bytes("memory.swap", j["memory"]["swapUsedBytes"].reading, tolMiB: 80)
        // The text shows the space free now; what macOS could purge is printed after it.
        add(Observation("text: disk.free", reference: ref, unit: .bytes, sightglass: decimalBytesFromText(t.values["disk.free"]),
                        ref: boot?["freeBytes"].double, tolerance: 160 * 1_048_576, toleranceText: "±160 MiB (rounding + window)"))
    }

    /// Checks of the formatting and aggregation code itself, and of units against the system's
    /// own apps. These do not depend on load; each fails now if the defect is present.
    func presentationChecks() {
        // Disk sizes: Finder reports decimal gigabytes.
        let text = Shell.run(options.sightglass, ["vitals", "--sample", "--interval", "0.2"]).output
        let t = VitalsTextValues.parse(text)
        if let v = Native.volume("/") {
            // Finder's figure includes what macOS can purge: free now plus the purgeable part shown after it.
            let shownPurgeable = t.values["disk.purgeable"].flatMap(Self.decimalGB) ?? 0
            let shownFree = t.values["disk.free"].flatMap(Self.decimalGB).map { $0 + shownPurgeable }
            let shownTotal = t.values["disk.total"].flatMap { Double($0.split(separator: " ").first ?? "") }
            add(Observation("presentation: disk free + purgeable, numbers shown in GB", reference: "Finder: decimal GB of volumeAvailableCapacityForImportantUsage",
                            unit: .count, sightglass: shownFree, ref: v.important.map { $0 / 1e9 }, tolerance: 0.5, toleranceText: "±0.5 GB",
                            note: "text: \(t.values["disk.total"] ?? "?"), free \(t.values["disk.free"] ?? "?") · ≈\(t.values["disk.purgeable"] ?? "0") purgeable"))
            add(Observation("presentation: disk total, number shown in GB", reference: "Finder: decimal GB of volumeTotalCapacity",
                            unit: .count, sightglass: shownTotal, ref: v.total / 1e9, tolerance: 0.5, toleranceText: "±0.5 GB"))
        }
        // Memory: Activity Monitor uses binary gigabytes labelled GB.
        if let total = t.values["memory.total"].flatMap({ Double($0.split(separator: " ").first ?? "") }) {
            add(Observation("presentation: memory total, number shown in GB", reference: "Activity Monitor: binary GB of hw.memsize",
                            unit: .count, sightglass: total, ref: (memsize / 1_073_741_824).rounded(), tolerance: 0.05, toleranceText: "±0.05 GB"))
        }

        // A measured non-zero value must not print as zero.
        let watts = Format.watts(0.03)
        add(.text("presentation: 0.03 W prints as", reference: "a non-zero measured value is not shown as zero", sightglass: watts,
                  ref: Double(watts) == 0 ? "a non-zero figure (e.g. 0.03 or <0.1)" : watts))
        let rate = Format.rate(bytesPerSecond: 300).text
        add(.text("presentation: 300 B/s prints as", reference: "a non-zero measured value is not shown as zero", sightglass: rate,
                  ref: rate.hasPrefix("0 ") ? "a non-zero figure (e.g. 0.3 KB/s)" : rate))

        // A sum that silently skips an unavailable part must not be labelled measured.
        var a = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: "a"), name: "A"))
        a.cpu = .measured(0.5)
        var b = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: "b"), name: "B"))
        b.cpu = .unavailable("Waiting for a second sample")
        let other = TopN.top([a, b], count: 0).other
        let state: String = switch other?.cpu { case .measured: "measured"; case .estimated: "estimated"; case .unavailable: "unavailable"; case nil: "none" }
        add(.text("presentation: Other row = measured 0.5 + unavailable", reference: "a partial sum is estimated or unavailable",
                  sightglass: state, ref: state == "measured" ? "estimated" : state))

        // A core whose counter went backwards is dropped from the total, which should then not claim to be measured.
        let before = (0..<4).map { _ in CoreTicks(user: 100, system: 100, idle: 100, nice: 0) }
        var after = before.map { CoreTicks(user: $0.user + 50, system: $0.system, idle: $0.idle + 50, nice: 0) }
        after[3] = CoreTicks(user: 0, system: 0, idle: 0, nice: 0)
        let v = CPUCalculator.vitals(previous: before, current: after, kinds: Array(repeating: .performance, count: 4), load: [])
        let totalState = v.total.isEstimated ? "estimated" : (v.total.isAvailable ? "measured" : "unavailable")
        add(.text("presentation: CPU total with one core reset", reference: "total over 3 of 4 cores is estimated", sightglass: totalState,
                  ref: totalState == "measured" ? "estimated" : totalState))

        // Timestamps in the JSON: a 1 Hz series needs sub-second resolution.
        let json = Shell.run(options.sightglass, ["vitals", "--sample", "--json", "--interval", "0.2"]).output
        let stamp = JSONValue.parse(json)?["timestamp"].string ?? ""
        add(.text("presentation: JSON timestamp resolution", reference: "fractional seconds present", sightglass: stamp.contains(".") ? "sub-second" : "whole seconds (\(stamp))",
                  ref: "sub-second"))
    }
}

extension Verifier {
    /// "12.8 GB", "482 MB", "1.2 TB" as decimal gigabytes, the unit Finder shows.
    static func decimalGB(_ text: String) -> Double? {
        let parts = text.split(separator: " ")
        guard parts.count == 2, let value = Double(parts[0]) else { return nil }
        switch parts[1] {
        case "TB": return value * 1_000
        case "GB": return value
        case "MB": return value / 1_000
        case "KB": return value / 1_000_000
        default: return nil
        }
    }
}
