import Foundation
import Observation
import SightglassEngine

/// The user's choices, stored in the app's defaults.
@MainActor @Observable
final class AppSettings {
    struct Item: Codable, Equatable, Identifiable, Sendable {
        var module: Module
        var enabled: Bool
        var id: Module { module }
    }

    /// Menu bar items from left to right. The combined item is on by default and the
    /// rest are off; every module can be turned on and reordered.
    var items: [Item] { didSet { save() } }
    /// The three values in the combined item, in column order.
    var combinedValues: [CombinedValue] { didSet { save() } }
    /// How often the menu bar items redraw: 1, 2 or 5 seconds. Each redraw costs about
    /// 12 ms in AppKit's status item path on macOS 27.2 (docs/overhead.md).
    var menuBarRefresh: Double { didSet { save() } }
    /// The combined item shows only the health glyph (32 pt), for crowded menu bars.
    var glyphOnly: Bool { didSet { save() } }
    /// How per-owner CPU is shown.
    var cpuScale: CPUScale { didSet { save() } }
    /// How much is read and recorded while nobody is looking (`PerformancePolicy`).
    var performanceMode: PerformanceMode { didSet { save() } }
    /// The Developer module's choices (Settings › Developer): its panel's sections and rows,
    /// the worktree order, and the stale and waiting thresholds.
    var developer: DeveloperSettings { didSet { save() } }

    private let defaults: UserDefaults
    private static let itemsKey = "menuBarItems"
    private static let combinedKey = "combinedValues"
    /// A setting from before performance modes; rates now follow the mode (`PerformancePolicy`).
    private static let retiredIntervalKey = "vitalsInterval"
    private static let refreshKey = "menuBarRefresh"
    /// Two seconds: each status item change costs AppKit about 12 ms of main-thread time on
    /// macOS 27, so 1 s alone is over the menu-bar budget (docs/overhead.md). Panels and the
    /// window still update every second. The owner may change this default.
    static let defaultMenuBarRefresh: Double = 2
    private static let glyphKey = "glyphOnly"
    private static let scaleKey = "cpuScale"
    private static let modeKey = "performanceMode"

    static let defaultItems: [Item] = [
        Item(module: .cpu, enabled: false), Item(module: .memory, enabled: false),
        Item(module: .network, enabled: false), Item(module: .disk, enabled: false),
        Item(module: .power, enabled: false), Item(module: .overview, enabled: true),
    ]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var items = Self.defaultItems
        // Element by element: an item for a module this version does not know is left out, and
        // only it (StoredSettings keeps the stored list if anything was left out).
        if let stored: [Item] = StoredSettings.list(Self.itemsKey, in: defaults) {
            // Keep the stored order and drop unknown modules.
            items = stored.filter { item in Module.allCases.contains(item.module) }
        }
        // Modules missing from the list are appended, off: ones added since the list was stored,
        // and on a first launch the ones `defaultItems` does not name (Developer and AI), which
        // could otherwise not be turned on until something else had been saved and the app restarted.
        for module in Module.allCases where !items.contains(where: { $0.module == module }) {
            items.append(Item(module: module, enabled: false))
        }
        self.items = items
        if let raw = defaults.stringArray(forKey: Self.combinedKey) {
            let values = raw.compactMap(CombinedValue.init(rawValue:))
            combinedValues = values.count == 3 ? values : [.cpu, .memory, .download]
        } else {
            combinedValues = [.cpu, .memory, .download]
        }
        defaults.removeObject(forKey: Self.retiredIntervalKey)
        let refresh = defaults.double(forKey: Self.refreshKey)
        menuBarRefresh = [1, 2, 5].contains(refresh) ? refresh : Self.defaultMenuBarRefresh
        glyphOnly = defaults.bool(forKey: Self.glyphKey)
        cpuScale = defaults.string(forKey: Self.scaleKey).flatMap(CPUScale.init(rawValue:)) ?? .oneCore
        performanceMode = defaults.string(forKey: Self.modeKey).flatMap(PerformanceMode.init(rawValue:)) ?? .efficient
        developer = DeveloperSettings(defaults: defaults)
    }

    /// The refresh the menu bar items actually use: in Efficient mode at least 3 s (owner's
    /// call, PRD §18), otherwise the setting. Each visible change costs AppKit about 12 ms.
    var effectiveMenuBarRefresh: Double {
        performanceMode == .efficient ? max(menuBarRefresh, Self.efficientMenuBarRefresh) : menuBarRefresh
    }
    static let efficientMenuBarRefresh: Double = 3

    var enabledModules: [Module] { items.filter(\.enabled).map(\.module) }

    func isEnabled(_ module: Module) -> Bool { items.first { $0.module == module }?.enabled ?? false }

    func setEnabled(_ module: Module, _ enabled: Bool) {
        guard let index = items.firstIndex(where: { $0.module == module }) else { return }
        // Never leave the menu bar empty: there would be no way back into the app.
        if !enabled, enabledModules == [module] { return }
        items[index].enabled = enabled
    }

    func move(_ module: Module, by offset: Int) {
        guard let index = items.firstIndex(where: { $0.module == module }) else { return }
        let target = index + offset
        guard items.indices.contains(target) else { return }
        items.swapAt(index, target)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: Self.itemsKey) }
        defaults.set(combinedValues.map(\.rawValue), forKey: Self.combinedKey)
        defaults.set(menuBarRefresh, forKey: Self.refreshKey)
        defaults.set(glyphOnly, forKey: Self.glyphKey)
        defaults.set(cpuScale.rawValue, forKey: Self.scaleKey)
        defaults.set(performanceMode.rawValue, forKey: Self.modeKey)
        developer.save(to: defaults)
    }
}
