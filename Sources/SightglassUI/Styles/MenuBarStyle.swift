import Foundation

/// What one menu bar cell measures (DESIGN.md 16.2).
enum ItemMetric: String, CaseIterable, Codable, Sendable {
    case pressure, cpu, gpu, memory, download, upload, network, disk, temperature, power, battery

    /// The short label drawn in the cell.
    var label: String {
        switch self {
        case .pressure: ""
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .download, .upload: ""
        case .network: "NET"
        case .disk: "SSD"
        case .temperature: "TMP"
        case .power: "PWR"
        case .battery: "BAT"
        }
    }

    var title: String {
        switch self {
        case .pressure: "Overall"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .download: "Download"
        case .upload: "Upload"
        case .network: "Network"
        case .disk: "Free disk"
        case .temperature: "Temperature"
        case .power: "Power"
        case .battery: "Battery"
        }
    }

    var resource: Resource? {
        switch self {
        case .pressure: nil
        case .cpu: .cpu
        case .gpu: .gpu
        case .memory: .memory
        case .download, .upload, .network: .network
        case .disk: .disk
        case .temperature: .heat
        case .power, .battery: .power
        }
    }

    /// The styles that make sense for this metric, the default first.
    var styles: [ItemStyle] {
        switch self {
        case .pressure: [.level, .dot]
        case .cpu: [.value, .graph, .bars, .ring, .level, .dot]
        case .gpu: [.value, .graph, .ring, .level, .dot]
        case .memory: [.value, .graph, .bars, .ring, .segments, .level, .dot]
        case .download, .upload: [.value, .graph, .dot]
        case .network: [.split, .graph, .dot]
        case .disk: [.value, .bars, .ring, .dot]
        case .temperature: [.value, .graph, .dot]
        case .power: [.value, .graph, .dot]
        case .battery: [.value, .segments, .ring, .dot]
        }
    }

    /// Maps the older combined-item setting onto a metric.
    init(_ value: CombinedValue) {
        switch value {
        case .cpu: self = .cpu
        case .memory: self = .memory
        case .download: self = .download
        case .upload: self = .upload
        case .gpu: self = .gpu
        case .temperature: self = .temperature
        case .power: self = .power
        }
    }
}

/// How a cell draws its metric.
enum ItemStyle: String, CaseIterable, Codable, Sendable {
    case value, graph, bars, ring, split, segments, level, dot

    var title: String {
        switch self {
        case .value: "Value"
        case .graph: "Graph"
        case .bars: "Bars"
        case .ring: "Ring"
        case .split: "Split"
        case .segments: "Segments"
        case .level: "Level"
        case .dot: "Dot"
        }
    }

    /// Styles whose graphic stands alone, so the number can be switched off.
    var numberIsOptional: Bool { self != .value && self != .split }
}

/// When a cell is drawn in colour.
enum ItemColour: String, CaseIterable, Codable, Sendable {
    /// Always a template image: macOS tints it for each menu bar.
    case monochrome
    /// The graphic in its resource hue; text in the menu bar's label colour.
    case tint
    /// A template until something needs attention (the default).
    case attention

    var title: String {
        switch self {
        case .monochrome: "Mono"
        case .tint: "Tint"
        case .attention: "Alerts"
        }
    }
}

struct ItemOptions: Codable, Equatable, Sendable {
    var showLabel = true
    var showUnit = true
    /// For graphic styles: whether the number is drawn beside the graphic.
    var showValue = true
    var compact = false
    var colour: ItemColour = .attention
}

/// One cell: a metric drawn in a style with its options.
struct CellSpec: Codable, Equatable, Sendable {
    var metric: ItemMetric
    var style: ItemStyle
    var options = ItemOptions()

    init(_ metric: ItemMetric, _ style: ItemStyle? = nil, options: ItemOptions = ItemOptions()) {
        self.metric = metric
        let chosen = style ?? metric.styles[0]
        self.style = metric.styles.contains(chosen) ? chosen : metric.styles[0]
        self.options = options
    }

    /// The glyph as the combined item's first column, without a number.
    static let glyph = CellSpec(.pressure, .level, options: ItemOptions(showLabel: false, showUnit: false, showValue: false))

    /// Whether this cell draws a number at all.
    var drawsText: Bool {
        switch style {
        case .value, .split: true
        case .level where metric == .pressure: false
        default: options.showValue
        }
    }
}

extension Module {
    /// The metrics a module's own item can show, its default first.
    var itemMetrics: [ItemMetric] {
        switch self {
        case .overview: ItemMetric.allCases
        case .cpu: [.cpu, .gpu]
        case .memory: [.memory]
        case .network: [.download, .network, .upload]
        case .disk: [.disk]
        case .power: [.temperature, .power, .battery]
        // Placeholder until the Developer and AI items get metrics of their own.
        case .developer, .ai: [.cpu]
        }
    }

    /// The default style of a module's own item: the text item of section 6.
    var defaultItem: CellSpec { CellSpec(itemMetrics[0], .value) }
}
