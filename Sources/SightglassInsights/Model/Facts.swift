import Foundation
import SightglassEngine
import SightglassHistory

/// A stretch of wall-clock time, as the history axis places it.
public struct TimeRange: Sendable, Hashable, Codable {
    /// First instant.
    public var start: Date
    /// End instant (exclusive).
    public var end: Date

    /// Creates a range; `end` before `start` is clamped to `start`.
    public init(start: Date, end: Date) {
        self.start = start
        self.end = max(start, end)
    }

    /// Length in seconds of wall-clock time.
    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// The same range as a `DateInterval`, for history queries.
    public var interval: DateInterval { DateInterval(start: start, end: end) }

    /// True when the two ranges share an instant or touch within `slack` seconds.
    public func touches(_ other: TimeRange, slack: TimeInterval = 0) -> Bool {
        other.start <= end.addingTimeInterval(slack) && start <= other.end.addingTimeInterval(slack)
    }
}

/// The unit a fact's number is in. Every fact keeps its raw number; the unit says how to show it.
public enum FactUnit: String, Sendable, Codable, CaseIterable {
    /// Share of one core: 1.0 is one core fully busy (shown as 114%).
    case shareOfCore
    /// Busy cores out of all cores: 6.2 means six and a bit cores busy.
    case cores
    /// Memory, binary units (Activity Monitor).
    case bytes
    /// Storage, decimal units (Finder).
    case diskBytes
    /// Change of memory per hour, binary units.
    case bytesPerHour
    /// Change of storage per day, decimal units.
    case diskBytesPerDay
    /// Network or disk traffic, decimal units.
    case transferBytes
    /// Network or disk throughput in bytes per second, decimal units ("2.4 MB/s").
    case transferRate
    /// Power.
    case watts
    /// Energy.
    case wattHours
    /// Temperature.
    case celsius
    /// Fan speed.
    case rpm
    /// A fraction of a whole: 0.29 is 29%.
    case fraction
    /// Battery charge change per hour, as a fraction: −0.18 is −18% per hour.
    case fractionPerHour
    /// A length of time.
    case seconds
    /// A short time such as a network round trip, in milliseconds.
    case milliseconds
    /// A plain count.
    case count
    /// An enumerated level (memory pressure 0...2, thermal pressure 0...3).
    case level
    /// A ratio: 2.1 is "2.1×".
    case ratio
    /// A moment; the value is seconds since 1970.
    case date
    /// Minutes of battery, always an estimate.
    case minutes
}

/// One measured number in a finding, a cause chain or a mark: what it is, its value, and the
/// time it holds for. Nothing in a fact is rounded; rounding happens only in `text`.
public struct Fact: Sendable, Hashable, Codable {
    /// What the number is, in a few words ("average", "peak", "grew by").
    public var label: String
    /// The raw number in `unit`.
    public var value: Double
    /// How to read and show the number.
    public var unit: FactUnit
    /// The stretch the number was measured over, when it is not a single moment.
    public var range: TimeRange?
    /// The moment it was measured, for a peak or a reading.
    public var at: Date?
    /// True when the number is derived (a projection, an inference, a difference of two
    /// measurements) rather than read; shown with ≈.
    public var estimated: Bool

    /// Creates a fact.
    public init(_ label: String, _ value: Double, _ unit: FactUnit, range: TimeRange? = nil, at: Date? = nil,
                estimated: Bool = false) {
        self.label = label; self.value = value; self.unit = unit; self.range = range; self.at = at
        self.estimated = estimated
    }

    /// The number with its unit, rounded half up for display only ("114%", "3.2 GB", "≈ 38 min").
    public var text: String { (estimated ? "≈ " : "") + FactFormat.text(value, unit) }
}

/// Formats fact values with the engine's shared formatters, so the CLI and the app agree.
public enum FactFormat {
    /// The value in its unit as shown to a person.
    public static func text(_ value: Double, _ unit: FactUnit) -> String {
        switch unit {
        case .shareOfCore: return Format.cpuPercent(value) + "% of a core"
        case .cores: return Format.fixed(value, decimals: 1) + " cores"
        case .bytes: return signed(value) { Format.bytes($0).text }
        case .diskBytes, .transferBytes: return signed(value) { Format.diskBytes($0).text }
        case .transferRate: return Format.rate(bytesPerSecond: value).text
        case .bytesPerHour: return signed(value) { Format.bytes($0).text } + "/h"
        case .diskBytesPerDay: return signed(value) { Format.diskBytes($0).text } + "/day"
        case .watts: return Format.power(max(0, value)).text
        case .wattHours: return Format.fixed(value, decimals: value < 10 ? 2 : 1) + " Wh"
        case .celsius: return Format.fixed(value, decimals: 0) + " °C"
        case .rpm: return Format.grouped(Int(value.rounded())) + " rpm"
        case .fraction: return Format.percent(value) + "%"
        case .fractionPerHour: return (value < 0 ? "−" : "+") + Format.percent(abs(value)) + "%/h"
        case .seconds: return Format.duration(seconds: value)
        case .milliseconds: return Format.fixed(value, decimals: value < 10 ? 1 : 0) + " ms"
        case .count: return Format.grouped(Int(value.rounded()))
        case .level: return Format.fixed(value, decimals: 0)
        case .ratio: return Format.trimmed(value) + "×"
        case .date: return JSONOutput.timestamp(Date(timeIntervalSince1970: value))
        case .minutes: return Format.duration(seconds: value * 60)
        }
    }

    private static func signed(_ value: Double, _ format: (UInt64) -> String) -> String {
        guard value.isFinite else { return "—" }
        let magnitude = UInt64(min(abs(value).rounded(), 1.8e19))
        return (value < 0 ? "−" : "") + format(magnitude)
    }
}

/// Where in history a finding's support lives: the stretch to open on the Timeline, and the
/// series and owner measures to show there.
public struct Evidence: Sendable, Hashable, Codable {
    /// The stretch of history that supports the finding.
    public var range: TimeRange
    /// System series to draw over the stretch.
    public var series: [SeriesKey]
    /// Owner measures to stack over the stretch.
    public var measures: [OwnerMeasure]

    /// Creates evidence.
    public init(range: TimeRange, series: [SeriesKey] = [], measures: [OwnerMeasure] = []) {
        self.range = range; self.series = series; self.measures = measures
    }
}
