import Foundation

/// Orders rows by a value without letting them jump on every sample, and without ever
/// showing one row above another that is clearly larger.
///
/// Values are mapped to bands on a scale that is relative for large values and linear
/// near zero: `t = log2(value + floor)`, cut into bands of `width`. Rows in a higher band
/// always come first. Inside one band, rows keep the order they had before. A row keeps
/// its band until its value leaves it by more than a quarter band, so a value hovering at
/// an edge does not flip back and forth. The worst inversion is therefore about one and a
/// half bands; with the default width of 0.25 that is a factor of about 1.3 between two
/// values close to each other, and never a large value below a small one.
public struct BandedRanking<Key: Hashable & Sendable>: Sendable {
    /// Width of a band on the log2 scale.
    public let width: Double
    /// Below this, values are close to linear: small values do not flicker as ratios.
    public let floor: Double

    private var bands: [Key: Int] = [:]
    private var previous: [Key: Int] = [:]

    public init(width: Double = 0.25, floor: Double) {
        self.width = width
        self.floor = floor
    }

    func scaled(_ value: Double) -> Double {
        log2(max(value, 0) + floor)
    }

    /// The rows in display order.
    public mutating func order(_ rows: [(key: Key, value: Double)]) -> [Key] {
        var nextBands: [Key: Int] = [:]
        nextBands.reserveCapacity(rows.count)
        for row in rows {
            // log2(0) with a floor of 0 is minus infinity, and a width of 0 divides by zero:
            // neither converts to a band, so both sit in the lowest one.
            let raw = scaled(row.value.isFinite ? row.value : 0) / width
            let t = raw.isFinite ? min(max(raw, -1_000_000), 1_000_000) : -1_000_000
            let fresh = Int(t.rounded(.down))
            if let band = bands[row.key], t >= Double(band) - 0.25, t < Double(band) + 1.25 {
                nextBands[row.key] = band
            } else {
                nextBands[row.key] = fresh
            }
        }
        let values = Dictionary(rows.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        let order = rows.map(\.key).sorted { a, b in
            let ba = nextBands[a] ?? 0, bb = nextBands[b] ?? 0
            if ba != bb { return ba > bb }
            switch (previous[a], previous[b]) {
            case let (pa?, pb?): return pa < pb
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return (values[a] ?? 0) > (values[b] ?? 0)
            }
        }
        bands = nextBands
        // A key listed twice keeps its first place instead of stopping the app.
        previous = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return order
    }
}
