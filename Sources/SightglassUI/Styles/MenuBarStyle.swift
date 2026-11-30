import Foundation

/// What one menu bar cell measures (DESIGN.md 16.2).
enum ItemMetric: String, CaseIterable, Codable, Sendable {
    case pressure, cpu, gpu, memory, download, upload, network, disk, temperature, power, battery
    /// Running coding-agent sessions, marked when one waits for the user (the Developer item).
    case agents
    /// The nearest coding-tool limit's used share, else running agents (the AI item).
    case aiUsage

    /// The short label drawn in the cell.
    var label: String {
        switch self {
        case .pressure: ""
        case .cpu: String(localized: "CPU")
        case .gpu: String(localized: "GPU")
        case .memory: String(localized: "MEM")
        case .download, .upload: ""
        case .network: String(localized: "NET")
        case .disk: String(localized: "SSD")
        case .temperature: String(localized: "TMP")
        case .power: String(localized: "PWR")
        case .battery: String(localized: "BAT")
        case .agents: String(localized: "AGT")
        case .aiUsage: String(localized: "AI")
        }
    }

    /// Whether the cell keeps this metric's label inside a module's own item: true for a
    /// figure that is not the module's own measure, so "61°" reads TMP and never PWR.
    var keepsOwnLabel: Bool {
        switch self {
        case .temperature, .gpu, .battery: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .pressure: String(localized: "Overall")
        case .cpu: String(localized: "CPU")
        case .gpu: String(localized: "GPU")
        case .memory: String(localized: "Memory")
        case .download: String(localized: "Download")
        case .upload: String(localized: "Upload")
        case .network: String(localized: "Network")
        case .disk: String(localized: "Free disk")
        case .temperature: String(localized: "Temperature")
        case .power: String(localized: "Power")
        case .battery: String(localized: "Battery")
        case .agents: String(localized: "Agents")
        case .aiUsage: String(localized: "AI usage")
        }
    }

    var resource: Resource? {
        switch self {
        case .pressure, .agents, .aiUsage: nil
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
        case .agents: [.value]
        case .aiUsage: [.value, .ring, .dot]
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
        case .value: String(localized: "Value")
        case .graph: String(localized: "Graph")
        case .bars: String(localized: "Bars")
        case .ring: String(localized: "Ring")
        case .split: String(localized: "Split")
        case .segments: String(localized: "Segments")
        case .level: String(localized: "Level")
        case .dot: String(localized: "Dot")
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
        case .monochrome: String(localized: "Mono")
        case .tint: String(localized: "Tint")
        case .attention: String(localized: "Alerts")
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
        case .developer: [.agents]
        case .ai: [.aiUsage]
        }
    }

    /// The default style of a module's own item: the text item of section 6.
    var defaultItem: CellSpec { CellSpec(itemMetrics[0], .value) }
}
