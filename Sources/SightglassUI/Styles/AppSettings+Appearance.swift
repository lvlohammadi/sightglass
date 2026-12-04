import Foundation
import SightglassEngine
import Observation

/// The appearance and menu bar style choices (DESIGN.md 16), stored beside the app's other
/// settings. Kept in its own object so `AppSettings` does not change shape; one instance is
/// active per process and `AppSettings.appearance` returns it.
@MainActor @Observable
final class StyleSettings {
    /// The whole app's look. Setting it updates `Look.current` at once.
    var look: Look { didSet { Look.current = look; save() } }
    /// The combined item's cells, left to right: one to four.
    var combined: [CellSpec] { didSet { save() } }
    /// Each module's own item.
    var modules: [Module: CellSpec] { didSet { save() } }
    /// Grouping, spacing, widths and labels of the menu bar items.
    var layout: MenuBarLayout { didSet { if layout != layout.clamped { layout = layout.clamped } else { save() } } }
    /// The combined item's panel, block by block (DESIGN.md 16.7).
    var panelLayout: PanelLayout { didSet { save() } }
    /// Each module panel's optional sections, in order, shown or hidden.
    var sections: [Module: PanelSections] { didSet { save() } }

    static let maxCells = 4
    /// The combined item (DESIGN.md 16.2): the glyph, CPU core bars, memory composition and a
    /// network graph, each with its number and no label. Value stays a style for every metric.
    static let defaultCombined: [CellSpec] = [
        .glyph,
        CellSpec(.cpu, .bars, options: ItemOptions(showLabel: false, compact: true)),
        CellSpec(.memory, .segments, options: ItemOptions(showLabel: false, compact: true)),
        CellSpec(.network, .graph, options: ItemOptions(showLabel: false, compact: true)),
    ]

    private let defaults: UserDefaults
    private static let lookKey = "appearance.look.v1"
    private static let combinedKey = "menuBar.combined.v1"
    private static let modulesKey = "menuBar.modules.v1"
    private static let layoutKey = "menuBar.layout.v1"
    private static let panelLayoutKey = "panel.layout.v1"
    private static let sectionsKey = "panel.sections.v1"

    /// `legacy` seeds the combined item from the older three-column setting the first time.
    init(defaults: UserDefaults, legacy: [CombinedValue]? = nil) {
        self.defaults = defaults
        // Each stored value is read over its default (StoredSettings): a field added since it was
        // stored, or one this version cannot read, takes the default and the rest is kept.
        let look = StoredSettings.value(Self.lookKey, in: defaults, over: Look.standard)
        self.look = look
        if let cells = StoredSettings.list(Self.combinedKey, in: defaults, element: CellSpec(.cpu)),
           (1...Self.maxCells).contains(cells.count) {
            combined = cells.map(Self.valid)
        } else if let legacy, !legacy.isEmpty, legacy != [.cpu, .memory, .download] {
            // Only a choice the user made carries over; the old default becomes the new one.
            combined = [.glyph] + legacy.prefix(Self.maxCells - 1).map { CellSpec(ItemMetric($0), .value) }
        } else {
            combined = Self.defaultCombined
        }
        var modules: [Module: CellSpec] = [:]
        if let stored = StoredSettings.map(Self.modulesKey, in: defaults, element: CellSpec(.cpu)) {
            for (raw, spec) in stored {
                guard let module = Module(rawValue: raw), module != .overview, module.itemMetrics.contains(spec.metric) else { continue }
                modules[module] = Self.valid(spec)
            }
        }
        self.modules = modules
        layout = StoredSettings.value(Self.layoutKey, in: defaults, over: MenuBarLayout.standard).clamped
        // No saved layout (or one this version cannot read): today's Overview panel.
        panelLayout = StoredSettings.value(Self.panelLayoutKey, in: defaults, over: PanelLayout.standard).valid
        var sections: [Module: PanelSections] = [:]
        // A section this version does not know is left out of its panel's list, not the whole list.
        if let stored = StoredSettings.map(Self.sectionsKey, in: defaults, element: PanelSections(entries: []), repairs: true) {
            for (raw, value) in stored { if let module = Module(rawValue: raw) { sections[module] = value.merged(module) } }
        }
        self.sections = sections
        Look.current = look
    }

    /// A module's item, or its default.
    func item(_ module: Module) -> CellSpec { modules[module] ?? module.defaultItem }

    func setItem(_ module: Module, _ spec: CellSpec) {
        guard module != .overview, module.itemMetrics.contains(spec.metric) else { return }
        modules[module] = Self.valid(spec)
    }

    /// The cells an item draws. The combined item honours "glyph only".
    func cells(for module: Module, glyphOnly: Bool) -> [CellSpec] {
        guard module == .overview else { return [item(module)] }
        if glyphOnly { return [combined.first { $0.style == .level } ?? .glyph] }
        return combined
    }

    func setCell(_ index: Int, _ spec: CellSpec) {
        guard combined.indices.contains(index) else { return }
        combined[index] = Self.valid(spec)
    }

    func addCell() {
        guard combined.count < Self.maxCells else { return }
        let used = Set(combined.map(\.metric))
        let next = [ItemMetric.cpu, .memory, .download, .upload, .gpu, .temperature, .power, .battery, .disk].first { !used.contains($0) } ?? .cpu
        combined.append(CellSpec(next))
    }

    func removeCell(_ index: Int) {
        guard combined.count > 1, combined.indices.contains(index) else { return }
        combined.remove(at: index)
    }

    /// A module panel's sections, or its default.
    func sections(_ module: Module) -> PanelSections { (sections[module] ?? .standard(module)).merged(module) }

    /// The module panels' sections back to their defaults. The combined panel's layout is
    /// composed in its own group, with its own reset.
    func resetPanelLayout() {
        sections = [:]
    }

    func resetMenuBar() {
        combined = Self.defaultCombined
        modules = [:]
        layout = .standard
    }

    /// Keeps a stored spec inside what its metric offers.
    private static func valid(_ spec: CellSpec) -> CellSpec { CellSpec(spec.metric, spec.style, options: spec.options) }

    private func save() {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(look) { defaults.set(data, forKey: Self.lookKey) }
        if let data = try? encoder.encode(combined) { defaults.set(data, forKey: Self.combinedKey) }
        let byName = Dictionary(uniqueKeysWithValues: modules.map { ($0.key.rawValue, $0.value) })
        if let data = try? encoder.encode(byName) { defaults.set(data, forKey: Self.modulesKey) }
        if let data = try? encoder.encode(layout) { defaults.set(data, forKey: Self.layoutKey) }
        if let data = try? encoder.encode(panelLayout) { defaults.set(data, forKey: Self.panelLayoutKey) }
        let sectionsByName = Dictionary(uniqueKeysWithValues: sections.map { ($0.key.rawValue, $0.value) })
        if let data = try? encoder.encode(sectionsByName) { defaults.set(data, forKey: Self.sectionsKey) }
    }

    // MARK: The active instance

    private static var instances: [ObjectIdentifier: StyleSettings] = [:]

    /// The style settings that belong to an `AppSettings`, created on first use from the
    /// standard defaults (or registered beforehand by the screenshot tool and tests).
    static func of(_ settings: AppSettings) -> StyleSettings {
        if let hit = instances[ObjectIdentifier(settings)] { return hit }
        let made = StyleSettings(defaults: .standard, legacy: settings.combinedValues)
        instances[ObjectIdentifier(settings)] = made
        return made
    }

    /// Binds a specific instance to an `AppSettings` (screenshot tool, tests).
    static func register(_ styles: StyleSettings, for settings: AppSettings) {
        instances[ObjectIdentifier(settings)] = styles
        Look.current = styles.look
    }
}

extension AppSettings {
    /// Appearance and menu bar styles (DESIGN.md 16).
    var appearance: StyleSettings { StyleSettings.of(self) }
}

extension ScreenDemand {
    /// The engine feeds behind one menu bar metric.
    static func feeds(for metric: ItemMetric) -> Set<Feed> {
        switch metric {
        // The glyph follows CPU, memory pressure and the thermal state. The thermal state is
        // slow and comes with the quiet sensor read; demanding .sensors here read every SMC
        // sensor every 5 s just for the glyph (most of the menu-bar-only engine cost).
        case .pressure: [.cpu, .memory]
        case .cpu: [.cpu]
        case .gpu: [.gpu]
        case .memory: [.memory]
        case .download, .upload, .network: [.network]
        case .disk: [.diskSpace]
        case .temperature: [.sensors]
        case .power, .battery: [.battery]
        // Read from the developer store, which the status bar activates for this cell.
        case .agents: []
        // From the AI store's latest read and the developer store.
        case .aiUsage: []
        }
    }

    /// What the styled menu bar items read: every cell of every enabled item. The performance
    /// policy adds these to its menu bar demand, so a cell the older three-value setting does
    /// not name (battery, disk, a network graph, GPU on the CPU item) is still kept current.
    @MainActor static func styleFeeds(_ settings: AppSettings) -> Set<Feed> {
        let styles = settings.appearance
        var out = Set<Feed>()
        for module in settings.enabledModules {
            for cell in styles.cells(for: module, glyphOnly: settings.glyphOnly) { out.formUnion(feeds(for: cell.metric)) }
        }
        return out
    }
}
