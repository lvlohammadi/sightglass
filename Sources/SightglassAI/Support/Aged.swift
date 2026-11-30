import Foundation
import SightglassEngine

/// Wall-clock time for the AI module. Injected so tests can stand at any instant,
/// on either side of midnight and in any time zone.
public protocol AIClock: Sendable {
    /// The current wall-clock time.
    func now() -> Date
}

/// The Mac's wall clock.
public struct SystemAIClock: AIClock {
    /// The system clock.
    public init() {}
    /// `Date()`.
    public func now() -> Date { Date() }
}

/// A figure together with how old it is.
///
/// Coding-tool figures come from files another program writes when it feels like it,
/// so a number can be days old. `current` holds the figure only while it is fresh;
/// once it is older than the allowed age, or a read failed, `current` becomes
/// unavailable, `staleSince` says when it was last known to be true, and the old
/// number moves to `lastKnown`. No consumer can show an old number as current by accident.
public struct Aged<Value: Sendable & Codable & Equatable>: Sendable, Codable, Equatable {
    /// The figure as it stands now. Unavailable while stale.
    public var current: Reading<Value>
    /// When the source produced the figure (the tool's own timestamp), if known.
    public var asOf: Date?
    /// Seconds from `asOf` to the read; nil when `asOf` is unknown.
    public var ageSeconds: Double?
    /// Set when the figure is not current: the time it was last known to be true.
    public var staleSince: Date?
    /// Why the figure is stale, in plain words.
    public var staleReason: String?
    /// The last known figure, only while stale, for display at reduced opacity. Never current.
    public var lastKnown: Reading<Value>?

    /// A figure with no value at all.
    public static func unavailable(_ reason: String) -> Aged {
        Aged(current: .unavailable(reason), asOf: nil, ageSeconds: nil, staleSince: nil, staleReason: nil, lastKnown: nil)
    }

    /// True while the figure is stale.
    public var isStale: Bool { staleSince != nil }

    /// Judges `reading`, produced at `asOf`, at time `now`.
    ///
    /// It is current when its age is at most `maxAge` and `validUntil` (the end of the
    /// window it describes) has not passed. A reading whose window has ended is not kept
    /// even as `lastKnown`: it describes a window that no longer exists.
    public static func judge(_ reading: Reading<Value>, asOf: Date?, now: Date, maxAge: TimeInterval,
                             validUntil: Date? = nil) -> Aged {
        let age = asOf.map { max(0, now.timeIntervalSince($0)) }
        if let validUntil, validUntil <= now {
            let reason = "The window ended at \(AITime.clock(validUntil)); nothing newer was written locally"
            return Aged(current: .unavailable(reason), asOf: asOf, ageSeconds: age, staleSince: asOf ?? validUntil,
                        staleReason: reason, lastKnown: nil)
        }
        guard reading.isAvailable else {
            return Aged(current: reading, asOf: asOf, ageSeconds: age, staleSince: nil, staleReason: nil, lastKnown: nil)
        }
        guard let asOf else {
            // Without a timestamp the age cannot be shown, so the figure cannot be current.
            let reason = "The source gives no time for this figure"
            return Aged(current: .unavailable(reason), asOf: nil, ageSeconds: nil, staleSince: now, staleReason: reason,
                        lastKnown: reading)
        }
        if let age, age > maxAge {
            let reason = "Last written locally \(AITime.duration(age)) ago"
            return Aged(current: .unavailable(String(localized: "Stale since \(AITime.clock(asOf)): \(reason.lowercasedFirst)", bundle: .sightglass)), asOf: asOf,
                        ageSeconds: age, staleSince: asOf, staleReason: reason, lastKnown: reading)
        }
        return Aged(current: reading, asOf: asOf, ageSeconds: age, staleSince: nil, staleReason: nil, lastKnown: nil)
    }

    /// This figure after a failed read at `now`: the old value becomes `lastKnown`.
    public func failed(_ reason: String, now: Date) -> Aged {
        let known = current.isAvailable ? current : lastKnown
        let since = staleSince ?? asOf ?? now
        return Aged(current: .unavailable(String(localized: "Stale since \(AITime.clock(since)): \(reason.lowercasedFirst)", bundle: .sightglass)), asOf: asOf,
                    ageSeconds: asOf.map { max(0, now.timeIntervalSince($0)) }, staleSince: since, staleReason: reason,
                    lastKnown: known)
    }
}

/// Time formatting and parsing shared by the module.
public enum AITime {
    /// "14:48" in the given time zone (the Mac's by default).
    public static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// "2 h 14 m", "3 d 4 h", "42 s" (DESIGN 12). Rounded down, so a countdown never overstates.
    public static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–" }
        let s = Int(max(0, seconds).rounded(.down))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) m" }
        if s < 86_400 { return "\(s / 3600) h \(s % 3600 / 60) m" }
        return "\(s / 86_400) d \(s % 86_400 / 3600) h"
    }

    /// Parses ISO 8601 with any number of fractional digits and a `Z` or `±hh:mm` offset:
    /// "2026-11-17T20:10:00.969579+00:00", "2024-06-04T14:38:31.83753-07:00", "2026-11-29T06:35:16.984Z".
    /// Foundation's formatter accepts only up to three fractional digits.
    public static func parseISO8601(_ text: String) -> Date? {
        let bytes = Array(text.utf8)
        guard bytes.count >= 19 else { return nil }
        func number(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= bytes.count else { return nil }
            var n = 0
            for b in bytes[from..<from + count] {
                guard b >= 48, b <= 57 else { return nil }
                n = n * 10 + Int(b - 48)
            }
            return n
        }
        guard let year = number(0, 4), bytes[4] == 45, let month = number(5, 2), bytes[7] == 45, let day = number(8, 2),
              bytes[10] == 84 || bytes[10] == 32, let hour = number(11, 2), bytes[13] == 58, let minute = number(14, 2),
              bytes[16] == 58, let second = number(17, 2) else { return nil }
        var i = 19
        var fraction = 0.0
        if i < bytes.count, bytes[i] == 46 {
            i += 1
            var scale = 0.1
            while i < bytes.count, bytes[i] >= 48, bytes[i] <= 57 {
                fraction += Double(bytes[i] - 48) * scale
                scale /= 10
                i += 1
            }
        }
        var offset = 0
        if i < bytes.count {
            switch bytes[i] {
            case 90, 122: i += 1                                   // Z
            case 43, 45:                                            // + or -
                let sign = bytes[i] == 45 ? -1 : 1
                guard let h = number(i + 1, 2) else { return nil }
                var m = 0
                if i + 3 < bytes.count {
                    let at = bytes[i + 3] == 58 ? i + 4 : i + 3
                    guard let mm = number(at, 2) else { return nil }
                    m = mm
                    i = at + 2
                } else {
                    i += 3
                }
                offset = sign * (h * 3600 + m * 60)
            default: return nil
            }
        }
        guard i == bytes.count, (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61 else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(identifier: "UTC") else { return nil }
        calendar.timeZone = utc
        guard let base = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute,
                                                            second: second)) else { return nil }
        return base.addingTimeInterval(fraction - Double(offset))
    }
}

extension String {
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
