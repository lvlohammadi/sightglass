import SightglassEngine

/// A plain, aligned text table for terminal output.
public struct TextTable {
    public enum Align { case left, right }

    public struct Column {
        public var title: String
        public var align: Align
        public var maxWidth: Int?
        public init(_ title: String, align: Align = .left, maxWidth: Int? = nil) {
            self.title = title; self.align = align; self.maxWidth = maxWidth
        }
    }

    public var columns: [Column]
    private var rows: [[String]] = []

    public init(columns: [Column]) { self.columns = columns }

    public mutating func add(_ row: [String]) { rows.append(row) }

    /// A cell on one line: a newline, tab, escape or other control character becomes a space
    /// (a process can be named anything, and a line break in its name would break the row).
    static func oneLine(_ text: String) -> String {
        let characters: [Character] = text.map { character in
            character.unicodeScalars.contains { $0.value < 0x20 || ($0.value >= 0x7F && $0.value < 0xA0) } ? " " : character
        }
        return String(characters)
    }

    public func render() -> String {
        func fit(_ cell: String, _ column: Column) -> String {
            let text = TextTable.oneLine(cell)
            guard let limit = column.maxWidth, text.count > limit else { return text }
            return String(text.prefix(limit - 1)) + "…"
        }
        let table = ([columns.map(\.title)] + rows).map { row in
            columns.indices.map { fit($0 < row.count ? row[$0] : "", columns[$0]) }
        }
        let widths = columns.indices.map { c in table.map { $0[c].count }.max() ?? 0 }
        return table.map { row in
            var line = ""
            for (c, cell) in row.enumerated() {
                let pad = String(repeating: " ", count: widths[c] - cell.count)
                line += columns[c].align == .right ? pad + cell : cell + pad
                if c < row.count - 1 { line += "  " }
            }
            while line.hasSuffix(" ") { line.removeLast() }
            return line
        }.joined(separator: "\n")
    }
}

/// Readings as terminal text, with the same three states the app shows.
public enum Text {
    public static let dash = "—"

    static func mark<T>(_ reading: Reading<T>, _ body: (T) -> String) -> String {
        switch reading {
        case .measured(let v): body(v)
        case .estimated(let v): "≈" + body(v)
        case .unavailable: dash
        }
    }

    public static func percent(_ reading: Reading<Double>, decimals: Int = 0) -> String {
        mark(reading) { Format.fixed($0 * 100, decimals: decimals) + "%" }
    }

    /// A CPU share as `Format.cpuPercent` prints it, with the percent sign.
    public static func cpu(_ reading: Reading<Double>) -> String {
        mark(reading) { Format.cpuPercent($0) + "%" }
    }

    public static func bytes(_ reading: Reading<UInt64>) -> String {
        mark(reading) { Format.bytes($0).text }
    }

    public static func rate(_ reading: Reading<Double>) -> String {
        mark(reading) { Format.rate(bytesPerSecond: $0).text }
    }

    public static func watts(_ reading: Reading<Double>) -> String {
        mark(reading) { Format.power($0).text }
    }

    public static func celsius(_ reading: Reading<Double>) -> String {
        mark(reading) { String(Int($0.rounded())) + " °C" }
    }
}
