import Foundation

/// The one JSON encoder every command uses, so dates and key order are the same everywhere.
public enum JSONOutput {
    /// Pretty-printed, sorted keys, dates as ISO 8601 in UTC with microseconds.
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(timestamp(date))
        }
        return encoder
    }

    /// "2026-11-29T05:46:06.123456Z". Whole seconds would make a 1 Hz series impossible to place
    /// from its own timestamps and would truncate the boot time by up to a second.
    public static func timestamp(_ date: Date) -> String {
        let t = date.timeIntervalSince1970
        var whole = t.rounded(.down)
        var micro = Int(((t - whole) * 1e6).rounded())
        if micro >= 1_000_000 { micro -= 1_000_000; whole += 1 }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let base = formatter.string(from: Date(timeIntervalSince1970: whole))
        return String(base.dropLast()) + String(format: ".%06dZ", micro)
    }

    /// Reads a timestamp written by `timestamp(_:)`, or one with whole seconds.
    public static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let dot = text.firstIndex(of: "."), text.hasSuffix("Z") else { return formatter.date(from: text) }
        let digits = text[text.index(after: dot)..<text.index(before: text.endIndex)]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let base = formatter.date(from: String(text[..<dot]) + "Z"),
              let fraction = Double("0." + digits) else { return nil }
        return base.addingTimeInterval(fraction)
    }
}
