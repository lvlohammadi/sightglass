import Foundation

/// How a number is shown in the results table.
public enum Unit: String, Sendable, Codable {
    case percentPoints = "pp"      // values are fractions; shown ×100
    case oneCore = "% of one core" // values in cores; shown ×100
    case bytes = "MiB"
    case bytesPerSecond = "KB/s"
    case watts = "W"
    case celsius = "°C"
    case rpm
    case count = ""
    case seconds = "s"
    case text

    public func show(_ v: Double) -> String {
        switch self {
        case .percentPoints, .oneCore: String(format: "%.2f", v * 100)
        case .bytes: String(format: "%.1f", v / 1_048_576)
        case .bytesPerSecond: String(format: "%.1f", v / 1000)
        case .watts: String(format: "%.2f", v)
        case .celsius, .rpm: String(format: "%.1f", v)
        case .count: v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(format: "%.3f", v)
        case .seconds: String(format: "%.1f", v)
        case .text: String(format: "%g", v)
        }
    }
}

/// One comparison in one round: what Sightglass said, what the reference said.
public struct Observation: Sendable, Codable {
    public var id: String            // "cpu.total"
    public var reference: String     // "host_processor_info, same window"
    public var unit: Unit
    public var sightglass: Double?
    public var referenceValue: Double?
    /// For text comparisons (interface names, addresses) the two strings.
    public var sightglassText: String?
    public var referenceText: String?
    /// Allowed absolute difference, in the value's own unit (a fraction for percentages).
    public var tolerance: Double
    public var toleranceText: String
    /// Set when the reference is a bracket [low, high] taken before and after the window.
    public var bracket: ClosedRange<Double>?
    public var note: String?
    /// The reference covers a different window (its own sampling, or a longer bracket), so the
    /// row is shown for context and never decides pass or fail.
    public var informational = false

    public var difference: Double? {
        guard let s = sightglass, let r = referenceValue else { return nil }
        if let b = bracket {
            if b.contains(s) { return 0 }
            return s < b.lowerBound ? s - b.lowerBound : s - b.upperBound
        }
        return s - r
    }

    public var passed: Bool {
        if unit == .text { return sightglassText == referenceText }
        guard let d = difference else { return false }
        return abs(d) <= tolerance + 1e-12
    }

    public init(_ id: String, reference: String, unit: Unit, sightglass: Double?, ref: Double?, tolerance: Double,
                toleranceText: String? = nil, bracket: ClosedRange<Double>? = nil, note: String? = nil) {
        self.id = id; self.reference = reference; self.unit = unit; self.sightglass = sightglass; self.referenceValue = ref
        self.tolerance = tolerance; self.bracket = bracket; self.note = note
        self.toleranceText = toleranceText ?? "±" + unit.show(tolerance) + (unit == .count ? "" : " " + unit.rawValue)
    }

    /// The same observation, marked as context only.
    public func info() -> Observation { var o = self; o.informational = true; return o }

    public static func text(_ id: String, reference: String, sightglass: String?, ref: String?, note: String? = nil) -> Observation {
        var o = Observation(id, reference: reference, unit: .text, sightglass: nil, ref: nil, tolerance: 0, toleranceText: "exact", note: note)
        o.sightglassText = sightglass ?? "(missing)"
        o.referenceText = ref ?? "(missing)"
        return o
    }
}

/// All rounds of one comparison in one phase.
public struct Summary: Sendable, Codable {
    public var id: String
    public var reference: String
    public var phase: String
    public var unit: Unit
    public var rounds: Int
    public var passedRounds: Int
    public var medianSightglass: String
    public var medianReference: String
    public var medianDifference: Double?
    public var worstDifference: Double?
    public var toleranceText: String
    public var tolerance: Double
    public var note: String?
    public var informational = false

    /// Passes when at least 90% of rounds are inside the tolerance and the median difference is too.
    public var passed: Bool {
        guard rounds > 0 else { return false }
        if informational { return true }
        if unit == .text { return passedRounds == rounds }
        let medianOK = medianDifference.map { abs($0) <= tolerance + 1e-12 } ?? false
        return Double(passedRounds) >= 0.9 * Double(rounds) && medianOK
    }
}

public enum Stats {
    public static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    public static func summarize(_ observations: [Observation], phase: String) -> [Summary] {
        var order: [String] = []
        var groups: [String: [Observation]] = [:]
        for o in observations {
            let key = o.id + "\u{1}" + o.reference
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(o)
        }
        return order.map { key in
            let g = groups[key]!
            let first = g[0]
            let diffs = g.compactMap(\.difference)
            let worst = diffs.max { abs($0) < abs($1) }
            let medianAbs = median(diffs.map(abs))
            // Keep the sign of the typical error: median of signed differences, magnitude of the median absolute.
            let signedMedian = median(diffs).map { $0 < 0 ? -(medianAbs ?? 0) : (medianAbs ?? 0) }
            let sgText: String, refText: String
            if first.unit == .text {
                sgText = mostCommon(g.compactMap(\.sightglassText)); refText = mostCommon(g.compactMap(\.referenceText))
            } else {
                sgText = median(g.compactMap(\.sightglass)).map(first.unit.show) ?? "unavailable"
                refText = median(g.compactMap(\.referenceValue)).map(first.unit.show) ?? "unavailable"
            }
            return Summary(id: first.id, reference: first.reference, phase: phase, unit: first.unit, rounds: g.count,
                           passedRounds: g.filter(\.passed).count, medianSightglass: sgText, medianReference: refText,
                           medianDifference: first.unit == .text ? nil : signedMedian, worstDifference: worst,
                           toleranceText: first.toleranceText, tolerance: first.tolerance, note: g.compactMap(\.note).last,
                           informational: first.informational)
        }
    }

    static func mostCommon(_ v: [String]) -> String {
        var counts: [String: Int] = [:]
        for s in v { counts[s, default: 0] += 1 }
        return counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? ""
    }
}

public enum Report {
    public static func markdown(_ summaries: [Summary]) -> String {
        var out = "| Number | Reference | Phase | Sightglass (median) | Reference (median) | Difference, median | Difference, worst | Tolerance | Rounds in tolerance | Result |\n"
        out += "|---|---|---|---|---|---|---|---|---|---|\n"
        for s in summaries {
            let unit = s.unit == .text || s.unit == .count ? "" : " " + s.unit.rawValue
            let md = s.medianDifference.map { signed($0, s.unit) + unit } ?? "—"
            let wd = s.unit == .text ? "—" : (s.worstDifference.map { signed($0, s.unit) + unit } ?? "—")
            out += "| `\(s.id)` | \(s.reference) | \(s.phase) | \(s.medianSightglass)\(s.unit == .text ? "" : unit) | \(s.medianReference)\(s.unit == .text ? "" : unit) | \(md) | \(wd) | \(s.toleranceText) | \(s.passedRounds)/\(s.rounds) | \(s.informational ? "info" : (s.passed ? "pass" : "**FAIL**")) |\n"
        }
        return out
    }

    static func signed(_ v: Double, _ unit: Unit) -> String {
        let s = unit.show(abs(v))
        return (v < 0 && s.contains(where: { $0 != "0" && $0 != "." }) ? "−" : (v > 0 ? "+" : "")) + s
    }

    public static func terminal(_ summaries: [Summary]) -> String {
        var rows: [[String]] = [["NUMBER", "REFERENCE", "PHASE", "SIGHTGLASS", "REFERENCE", "DIFF MED", "DIFF WORST", "TOLERANCE", "IN TOL", "RESULT"]]
        for s in summaries {
            rows.append([s.id, String(s.reference.prefix(34)), s.phase, s.medianSightglass, s.medianReference,
                         s.medianDifference.map { signed($0, s.unit) } ?? "—",
                         s.unit == .text ? "—" : (s.worstDifference.map { signed($0, s.unit) } ?? "—"),
                         s.toleranceText, "\(s.passedRounds)/\(s.rounds)", s.informational ? "info" : (s.passed ? "pass" : "FAIL")])
        }
        let widths = rows[0].indices.map { c in rows.map { $0[c].count }.max() ?? 0 }
        return rows.map { r in r.indices.map { r[$0].padding(toLength: widths[$0], withPad: " ", startingAt: 0) }.joined(separator: "  ") }
            .joined(separator: "\n")
    }
}
