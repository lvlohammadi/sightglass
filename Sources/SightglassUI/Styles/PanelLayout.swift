import Foundation
import SightglassHistory

/// What the combined item's panel shows, as an ordered list of blocks the owner edits
/// (DESIGN.md 16.7). The default reproduces the Overview panel of section 7. Stored with the
/// other style settings, so the settings export carries it.
struct PanelLayout: Codable, Equatable, Sendable {
    var blocks: [PanelBlock]

    static let maxBlocks = 16

    /// Today's Overview panel: four vitals cards in two columns, the essentials line, apps by
    /// CPU, and the own-cost line with Rewind and Why.
    static var standard: PanelLayout {
        PanelLayout(blocks: [
            PanelBlock(.module(.cpu), size: .compact),
            PanelBlock(.module(.memory), size: .compact),
            PanelBlock(.module(.gpu), size: .compact),
            PanelBlock(.module(.network), size: .compact),
            PanelBlock(.essentials),
            PanelBlock(.owners(OwnersBlock())),
            PanelBlock(.selfCost),
        ])
    }

    mutating func add(_ kind: PanelBlock.Kind) {
        guard blocks.count < Self.maxBlocks else { return }
        // A new block goes above the own-cost line, which stays last while it is there.
        let block = PanelBlock(kind, size: kind.sizes.contains(.regular) ? .regular : kind.sizes[0])
        if let last = blocks.last, last.kind == .selfCost { blocks.insert(block, at: blocks.count - 1) } else { blocks.append(block) }
    }

    mutating func remove(_ id: PanelBlock.ID) { blocks.removeAll { $0.id == id } }

    /// Moves a block to sit before `target`, or to the end.
    mutating func move(_ id: PanelBlock.ID, before target: PanelBlock.ID?) {
        guard let from = blocks.firstIndex(where: { $0.id == id }) else { return }
        let block = blocks.remove(at: from)
        let to = target.flatMap { t in blocks.firstIndex { $0.id == t } } ?? blocks.endIndex
        blocks.insert(block, at: to)
    }

    mutating func move(_ id: PanelBlock.ID, by offset: Int) {
        guard let from = blocks.firstIndex(where: { $0.id == id }) else { return }
        let to = min(max(from + offset, 0), blocks.count - 1)
        guard to != from else { return }
        blocks.insert(blocks.remove(at: from), at: to)
    }

    mutating func update(_ block: PanelBlock) {
        guard let i = blocks.firstIndex(where: { $0.id == block.id }) else { return }
        blocks[i] = block.valid
    }

    /// Keeps a stored layout inside what each block offers.
    var valid: PanelLayout { PanelLayout(blocks: Array(blocks.prefix(Self.maxBlocks)).map(\.valid)) }

    /// What the layout reads beyond the snapshot: what an open panel with it costs. A block
    /// that is not in the layout adds nothing here, and its view does not exist to subscribe.
    var demands: Set<PanelDemand> {
        blocks.reduce(into: Set<PanelDemand>()) { $0.formUnion($1.kind.demands) }
    }
}

/// A store or feed a block reads while its panel is open.
enum PanelDemand: String, Hashable, Sendable {
    case processList, historyStore, networkProbe, developerStore, aiStore, insights, deviceBatteries
}

/// The modules a block can summarise.
enum BlockModule: String, CaseIterable, Codable, Sendable {
    case cpu, gpu, memory, network, disk, power, developer, ai

    var title: String {
        switch self {
        case .cpu: String(localized: "CPU")
        case .gpu: String(localized: "GPU")
        case .memory: String(localized: "Memory")
        case .network: String(localized: "Network")
        case .disk: String(localized: "Disk")
        case .power: String(localized: "Power and heat")
        case .developer: String(localized: "Developer")
        case .ai: String(localized: "AI")
        }
    }

    /// The panel a tap opens.
    var module: Module {
        switch self {
        case .cpu, .gpu: .cpu
        case .memory: .memory
        case .network: .network
        case .disk: .disk
        case .power: .power
        case .developer: .developer
        case .ai: .ai
        }
    }

    /// The graphs that belong to this module, for the add picker.
    var series: [GraphSeries] {
        switch self {
        case .cpu: [.cpu]
        case .gpu: [.gpu]
        case .memory: [.memory, .swap]
        case .network: [.download, .upload]
        case .disk: [.diskRead, .diskWrite]
        case .power: [.power, .temperature]
        case .developer, .ai: []
        }
    }
}

/// A series a graph block can draw: the engine's in-memory history for Live and 1 h, the
/// recorded history for longer ranges.
enum GraphSeries: String, CaseIterable, Codable, Sendable {
    case cpu, gpu, memory, swap, download, upload, diskRead, diskWrite, power, temperature

    var title: String {
        switch self {
        case .cpu: String(localized: "CPU use")
        case .gpu: String(localized: "GPU use")
        case .memory: String(localized: "Memory in use")
        case .swap: String(localized: "Swap")
        case .download: String(localized: "Download")
        case .upload: String(localized: "Upload")
        case .diskRead: String(localized: "Disk reads")
        case .diskWrite: String(localized: "Disk writes")
        case .power: String(localized: "System power")
        case .temperature: String(localized: "CPU temperature")
        }
    }

    var module: BlockModule {
        switch self {
        case .cpu: .cpu
        case .gpu: .gpu
        case .memory, .swap: .memory
        case .download, .upload: .network
        case .diskRead, .diskWrite: .disk
        case .power, .temperature: .power
        }
    }

    var descriptor: SeriesDescriptor {
        switch self {
        case .cpu: .cpuTotal
        case .gpu: .gpuUtilization
        case .memory: .memoryUsed
        case .swap: .swapUsed
        case .download: .networkIn
        case .upload: .networkOut
        case .diskRead: .diskRead
        case .diskWrite: .diskWrite
        case .power: .systemEnergy
        case .temperature: .cpuTemperature
        }
    }
}

struct GraphBlock: Codable, Equatable, Hashable, Sendable {
    var series: GraphSeries = .cpu
    /// Nil follows the app's graph style (Settings › Appearance).
    var style: Look.GraphStyle? = nil
    var range: GraphRange = .live
}

/// What an owner list ranks by.
enum OwnerMeasureKind: String, CaseIterable, Codable, Sendable {
    case cpu, memory, network, energy

    var title: String {
        switch self {
        case .cpu: String(localized: "CPU")
        case .memory: String(localized: "Memory")
        case .network: String(localized: "Network")
        case .energy: String(localized: "Energy")
        }
    }
}

struct OwnersBlock: Codable, Equatable, Hashable, Sendable {
    var measure: OwnerMeasureKind = .cpu
    var processes = false
    var rows = 3

    static let rowRange = 3...10
}

struct PanelBlock: Codable, Equatable, Hashable, Identifiable, Sendable {
    enum Kind: Codable, Equatable, Hashable, Sendable {
        case module(BlockModule)
        case graph(GraphBlock)
        case owners(OwnersBlock)
        case facts(BlockModule)
        case finding
        case internet
        case devices
        case essentials
        case selfCost
    }

    enum Size: String, CaseIterable, Codable, Sendable {
        case compact, regular, large
        var title: String {
            switch self {
            case .compact: String(localized: "Compact")
            case .regular: String(localized: "Regular")
            case .large: String(localized: "Large")
            }
        }
        /// One letter for the size control.
        var short: String {
            switch self {
            case .compact: String(localized: "S", comment: "Small block size")
            case .regular: String(localized: "M", comment: "Medium block size")
            case .large: String(localized: "L", comment: "Large block size")
            }
        }
    }

    var id: UUID
    var kind: Kind
    var size: Size

    init(_ kind: Kind, size: Size = .regular, id: UUID = UUID()) {
        self.id = id
        self.kind = kind
        self.size = kind.sizes.contains(size) ? size : kind.sizes[0]
    }

    var valid: PanelBlock {
        var out = self
        if !kind.sizes.contains(size) { out.size = kind.sizes[0] }
        if case .owners(var o) = kind {
            o.rows = min(max(o.rows, OwnersBlock.rowRange.lowerBound), OwnersBlock.rowRange.upperBound)
            out.kind = .owners(o)
        }
        return out
    }
}

extension PanelBlock.Kind {
    /// The sizes a block offers; the first is used when a stored size is not one of them.
    var sizes: [PanelBlock.Size] {
        switch self {
        case .module: [.compact, .regular, .large]
        case .graph: [.compact, .regular, .large]
        case .owners, .facts, .finding, .internet, .devices, .essentials, .selfCost: [.regular]
        }
    }

    var title: String {
        switch self {
        case .module(let m): m.title
        case .graph(let g): g.series.title
        case .owners(let o): o.processes ? String(localized: "Processes by \(o.measure.title)") : String(localized: "Apps by \(o.measure.title)")
        case .facts(let m): String(localized: "\(m.title) facts")
        case .finding: String(localized: "Current finding")
        case .internet: String(localized: "Internet quality")
        case .devices: String(localized: "Device batteries")
        case .essentials: String(localized: "Temperature, power, battery, disk")
        case .selfCost: String(localized: "Sightglass itself")
        }
    }

    var demands: Set<PanelDemand> {
        switch self {
        case .graph(let g): g.range.isRecorded ? [.historyStore] : []
        case .owners(let o): o.processes ? [.processList] : (o.measure == .network ? [.networkProbe] : [])
        case .facts(.developer): [.developerStore]
        case .facts(.ai): [.aiStore]
        case .facts(.network): [.networkProbe]
        case .internet: [.networkProbe]
        case .devices: [.deviceBatteries]
        case .finding: [.insights]
        case .module, .facts, .essentials, .selfCost: []
        }
    }

    /// The add picker's groups: each module's blocks, then the general ones.
    static func choices(for module: BlockModule?) -> [PanelBlock.Kind] {
        guard let module else { return [.essentials, .finding, .internet, .devices, .selfCost] }
        var out: [PanelBlock.Kind] = [.module(module)]
        out += module.series.map { .graph(GraphBlock(series: $0)) }
        switch module {
        case .cpu: out += [.owners(OwnersBlock(measure: .cpu)), .owners(OwnersBlock(measure: .cpu, processes: true))]
        case .memory: out += [.owners(OwnersBlock(measure: .memory)), .owners(OwnersBlock(measure: .memory, processes: true))]
        case .network: out += [.owners(OwnersBlock(measure: .network))]
        case .power: out += [.owners(OwnersBlock(measure: .energy))]
        case .gpu, .disk, .developer, .ai: break
        }
        out.append(.facts(module))
        return out
    }
}

extension GraphRange: Codable {}

/// The optional sections of a module's own panel, in order, each shown or hidden (DESIGN.md
/// 16.7). The header figure is not a section: it always shows.
struct PanelSections: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Hashable, Sendable {
        var section: PanelSection
        var shown = true
    }

    var entries: [Entry]

    static func standard(_ module: Module) -> PanelSections {
        PanelSections(entries: PanelSection.sections(of: module).map { Entry(section: $0, shown: !$0.isOptIn) })
    }

    /// The shown sections in order; sections the app gained since the layout was saved are added.
    func visible(_ module: Module) -> [PanelSection] {
        merged(module).entries.filter(\.shown).map(\.section)
    }

    func merged(_ module: Module) -> PanelSections {
        let known = PanelSection.sections(of: module)
        var out = entries.filter { known.contains($0.section) }
        for section in known where !out.contains(where: { $0.section == section }) { out.append(Entry(section: section, shown: !section.isOptIn)) }
        return PanelSections(entries: out)
    }

    mutating func move(_ section: PanelSection, by offset: Int) {
        guard let from = entries.firstIndex(where: { $0.section == section }) else { return }
        let to = min(max(from + offset, 0), entries.count - 1)
        if to != from { entries.insert(entries.remove(at: from), at: to) }
    }

    mutating func setShown(_ section: PanelSection, _ shown: Bool) {
        guard let i = entries.firstIndex(where: { $0.section == section }) else { return }
        entries[i].shown = shown
    }
}

enum PanelSection: String, Codable, CaseIterable, Sendable {
    case graph, cores, facts, owners, gpu, volumes, activity, battery, temperatures, devices, health
    // Network, Developer and AI.
    case quality, usage, interfaces, agents, worktrees, containers, ports, tools, models, servers, providers
    /// Memory: what would free memory.
    case relief

    static func sections(of module: Module) -> [PanelSection] {
        switch module {
        case .cpu: [.graph, .cores, .facts, .owners, .gpu]
        case .memory: [.graph, .facts, .owners, .relief]
        case .disk: [.volumes, .activity, .owners, .health]
        case .power: [.battery, .graph, .temperatures, .owners, .devices]
        case .network: [.graph, .quality, .owners, .usage, .facts, .interfaces]
        case .developer: [.agents, .worktrees, .containers, .ports]
        case .ai: [.tools, .models, .servers, .agents, .providers]
        case .overview: []
        }
    }

    /// Off until turned on in Settings › Menu bar › Module panels.
    var isOptIn: Bool { self == .devices }

    var title: String {
        switch self {
        case .graph: String(localized: "Graph")
        case .cores: String(localized: "Cores")
        case .facts: String(localized: "Facts")
        case .owners: String(localized: "Apps and processes")
        case .gpu: String(localized: "GPU")
        case .volumes: String(localized: "Volumes")
        case .activity: String(localized: "Activity")
        case .battery: String(localized: "Battery")
        case .temperatures: String(localized: "Temperatures")
        case .devices: String(localized: "Device batteries")
        case .health: String(localized: "Drive health")
        case .quality: String(localized: "Quality and speed")
        case .usage: String(localized: "Usage")
        case .interfaces: String(localized: "Interfaces")
        case .agents: String(localized: "Agents")
        case .worktrees: String(localized: "Worktrees")
        case .containers: String(localized: "Containers")
        case .ports: String(localized: "Listening ports")
        case .tools: String(localized: "Coding tools")
        case .models: String(localized: "Local models")
        case .servers: String(localized: "Model servers")
        case .providers: String(localized: "Provider status")
        case .relief: String(localized: "What would free memory")
        }
    }
}

/// The running app's model and panels, for previews outside a panel (Settings). Set by the
/// status bar when it starts; nil in tests and the screenshot tool until set.
@MainActor
final class PanelPreviewSource {
    static let shared = PanelPreviewSource()
    weak var model: AppModel?
    weak var coordinator: PanelCoordinator?
}
