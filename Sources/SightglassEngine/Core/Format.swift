import Foundation

/// Text formatting shared by the command-line tool and the app, so both show
/// the same number the same way. No locale-dependent grouping: these are
/// short technical values.
public enum Format {
    public struct Quantity: Sendable, Equatable {
        public var value: String
        public var unit: String
        public init(value: String, unit: String) { self.value = value; self.unit = unit }
        public var text: String { "\(value) \(unit)" }
    }

    /// 0.234 -> "23". The caller adds the percent sign.
    public static func percent(_ fraction: Double) -> String {
        guard fraction.isFinite else { return "—" }
        return String(Int((fraction * 100).rounded()))
    }

    /// Memory and storage, binary units to match Activity Monitor.
    public static func bytes(_ bytes: UInt64) -> Quantity {
        let b = Double(bytes)
        let kb = 1024.0, mb = kb * 1024, gb = mb * 1024, tb = gb * 1024
        if b >= tb { return Quantity(value: trimmed(b / tb), unit: "TB") }
        if b >= gb { return Quantity(value: trimmed(b / gb), unit: "GB") }
        if b >= mb { return Quantity(value: String(Int((b / mb).rounded())), unit: "MB") }
        if b >= kb { return Quantity(value: String(Int((b / kb).rounded())), unit: "KB") }
        return Quantity(value: String(bytes), unit: "B")
    }

    /// Storage capacity, decimal units as Finder reports them (1 GB = 10⁹ bytes).
    public static func diskBytes(_ bytes: UInt64) -> Quantity {
        let b = Double(bytes)
        if b >= 1e12 { return Quantity(value: trimmed(b / 1e12), unit: "TB") }
        if b >= 1e9 { return Quantity(value: trimmed(b / 1e9), unit: "GB") }
        if b >= 1e6 { return Quantity(value: String(Int((b / 1e6).rounded())), unit: "MB") }
        if b >= 1e3 { return Quantity(value: String(Int((b / 1e3).rounded())), unit: "KB") }
        return Quantity(value: String(bytes), unit: "B")
    }

    /// Throughput, decimal units as network tools report them.
    public static func rate(bytesPerSecond: Double) -> Quantity {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 0 else { return Quantity(value: "—", unit: "") }
        if bytesPerSecond >= 1e9 { return Quantity(value: trimmed(bytesPerSecond / 1e9), unit: "GB/s") }
        if bytesPerSecond >= 1e6 { return Quantity(value: trimmed(bytesPerSecond / 1e6), unit: "MB/s") }
        return Quantity(value: String(Int((bytesPerSecond / 1e3).rounded())), unit: "KB/s")
    }

    /// Megabytes per second with one decimal, for fixed-width places.
    public static func megabytesPerSecond(_ bytesPerSecond: Double) -> String {
        let v = bytesPerSecond / 1e6
        return v >= 100 ? String(Int(v.rounded())) : String(format: "%.1f", v)
    }

    /// 18_600 -> "5 h 10 m". Two units at most.
    public static func duration(seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let total = Int(seconds.rounded())
        let d = total / 86_400, h = (total % 86_400) / 3_600, m = (total % 3_600) / 60, s = total % 60
        if d > 0 { return "\(d) d \(h) h" }
        if h > 0 { return "\(h) h \(m) m" }
        if m > 0 { return "\(m) m" }
        return "\(s) s"
    }

    /// One decimal below 100, none from 100 up, and no trailing ".0".
    public static func trimmed(_ value: Double) -> String {
        if value >= 100 { return String(Int(value.rounded())) }
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    /// Power: one decimal in watts from 1 W, whole milliwatts below (a busy efficiency core
    /// draws a few hundredths of a watt, which one decimal would round to a false 0.0 W).
    public static func power(_ watts: Double) -> Quantity {
        guard watts.isFinite, watts >= 0 else { return Quantity(value: "—", unit: "") }
        if watts >= 100 { return Quantity(value: String(Int(watts.rounded())), unit: "W") }
        if watts >= 1 { return Quantity(value: String(format: "%.1f", watts), unit: "W") }
        return Quantity(value: String(Int((watts * 1000).rounded())), unit: "mW")
    }

    public static func watts(_ watts: Double) -> String { String(format: "%.1f", watts) }

    /// 1820 -> "1,820".
    public static func grouped(_ value: Int) -> String {
        var digits = String(abs(value))
        var out = ""
        while digits.count > 3 {
            out = "," + digits.suffix(3) + out
            digits.removeLast(3)
        }
        return (value < 0 ? "-" : "") + digits + out
    }
}
