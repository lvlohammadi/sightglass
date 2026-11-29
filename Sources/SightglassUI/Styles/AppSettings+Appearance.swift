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

    static let maxCells = 4
    /// The combined item of DESIGN.md section 6: glyph, then CPU, memory and download values.
    static let defaultCombined: [CellSpec] = [.glyph, CellSpec(.cpu, .value), CellSpec(.memory, .value), CellSpec(.download, .value)]

    private let defaults: UserDefaults
    private static let lookKey = "appearance.look.v1"
    private static let combinedKey = "menuBar.combined.v1"
    private static let modulesKey = "menuBar.modules.v1"

    /// `legacy` seeds the combined item from the older three-column setting the first time.
    init(defaults: UserDefaults, legacy: [CombinedValue]? = nil) {
        self.defaults = defaults
        let decoder = JSONDecoder()
        let look = defaults.data(forKey: Self.lookKey).flatMap { try? decoder.decode(Look.self, from: $0) } ?? .standard
        self.look = look
        if let data = defaults.data(forKey: Self.combinedKey), let cells = try? decoder.decode([CellSpec].self, from: data),
           (1...Self.maxCells).contains(cells.count) {
            combined = cells.map(Self.valid)
        } else if let legacy, !legacy.isEmpty {
            combined = [.glyph] + legacy.prefix(Self.maxCells - 1).map { CellSpec(ItemMetric($0), .value) }
        } else {
            combined = Self.defaultCombined
        }
        var modules: [Module: CellSpec] = [:]
        if let data = defaults.data(forKey: Self.modulesKey),
           let stored = try? decoder.decode([String: CellSpec].self, from: data) {
            for (raw, spec) in stored {
                guard let module = Module(rawValue: raw), module != .overview, module.itemMetrics.contains(spec.metric) else { continue }
                modules[module] = Self.valid(spec)
            }
        }
        self.modules = modules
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

    func resetMenuBar() {
        combined = Self.defaultCombined
        modules = [:]
    }

    /// Keeps a stored spec inside what its metric offers.
    private static func valid(_ spec: CellSpec) -> CellSpec { CellSpec(spec.metric, spec.style, options: spec.options) }

    private func save() {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(look) { defaults.set(data, forKey: Self.lookKey) }
        if let data = try? encoder.encode(combined) { defaults.set(data, forKey: Self.combinedKey) }
        let byName = Dictionary(uniqueKeysWithValues: modules.map { ($0.key.rawValue, $0.value) })
        if let data = try? encoder.encode(byName) { defaults.set(data, forKey: Self.modulesKey) }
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
        case .pressure: [.cpu, .memory, .sensors]
        case .cpu: [.cpu]
        case .gpu: [.gpu]
        case .memory: [.memory]
        case .download, .upload, .network: [.network]
        case .disk: [.diskSpace]
        case .temperature: [.sensors]
        case .power, .battery: [.battery]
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
