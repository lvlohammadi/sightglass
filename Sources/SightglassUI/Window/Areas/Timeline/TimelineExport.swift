import AppKit
import Foundation
import SightglassEngine
import SightglassInsights

/// Export of a selected stretch (PRD 7.3): one row per step with every lane's average, in the
/// units of the column name. A step a lane has no value for is empty in CSV and null in JSON,
/// never 0. Times are ISO 8601 UTC, as the command-line tool writes them.
enum TimelineExport {
    enum Format: String, CaseIterable, Sendable { case json, csv }

    static let columns: [(key: String, lane: Lane.Kind, secondary: Bool)] = [
        ("cpu_cores", .cpu, false), ("memory_bytes", .memory, false), ("swap_bytes", .memory, true),
        ("power_watts", .energy, false), ("network_bytes_per_second", .network, false), ("cpu_temperature_celsius", .temperature, false),
    ]

    struct Row: Equatable {
        var start: Date
        var seconds: Double
        var values: [Double?]
    }

    /// Rows for the steps that start inside `range`, in time order.
    static func rows(_ data: TimelineData, range: TimeRange) -> [Row] {
        var starts: [Date: Double] = [:]
        var lookup: [Int: [Date: Double]] = [:]
        for (i, column) in columns.enumerated() {
            guard let lane = data.lanes.first(where: { $0.kind == column.lane }) else { continue }
            let points = column.secondary ? lane.secondary : lane.points
            var byStart: [Date: Double] = [:]
            for p in points where p.start >= range.start && p.start < range.end {
                byStart[p.start] = p.value
                starts[p.start] = max(starts[p.start] ?? 0, p.width)
            }
            lookup[i] = byStart
        }
        return starts.keys.sorted().map { start in
            Row(start: start, seconds: starts[start] ?? data.step, values: columns.indices.map { lookup[$0]?[start] })
        }
    }

    static func csv(_ data: TimelineData, range: TimeRange) -> String {
        var lines = [(["start", "seconds"] + columns.map(\.key)).joined(separator: ",")]
        for row in rows(data, range: range) {
            let cells = [JSONOutput.timestamp(row.start), number(row.seconds)] + row.values.map { $0.map(number) ?? "" }
            lines.append(cells.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func json(_ data: TimelineData, range: TimeRange) throws -> Data {
        let rows = rows(data, range: range).map { row -> [String: Any] in
            var object: [String: Any] = ["start": JSONOutput.timestamp(row.start), "seconds": row.seconds]
            for (i, column) in columns.enumerated() { object[column.key] = row.values[i] ?? NSNull() }
            return object
        }
        let document: [String: Any] = ["start": JSONOutput.timestamp(range.start), "end": JSONOutput.timestamp(range.end),
                                       "step_seconds": data.step, "rows": rows,
                                       "note": "Averages per step; null where nothing was recorded."]
        return try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
    }

    /// Full precision, no exponent for ordinary values, "." as the decimal point.
    static func number(_ v: Double) -> String {
        v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v)
    }

    /// Asks where to save, then writes. Returns the place written, or nil if cancelled.
    @MainActor @discardableResult
    static func save(_ data: TimelineData, range: TimeRange, format: Format) throws -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Sightglass \(ShareMomentModel.fileStamp.string(from: range.start)).\(format.rawValue)"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let bytes = format == .csv ? Data(csv(data, range: range).utf8) : try json(data, range: range)
        try bytes.write(to: url, options: .atomic)
        return url
    }
}
