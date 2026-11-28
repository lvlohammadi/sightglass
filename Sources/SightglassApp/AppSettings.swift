import Foundation
import Observation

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
    var vitalsInterval: Double { didSet { save() } }

    private let defaults: UserDefaults
    private static let itemsKey = "menuBarItems"
    private static let combinedKey = "combinedValues"
    private static let intervalKey = "vitalsInterval"

    static let defaultItems: [Item] = [
        Item(module: .cpu, enabled: false), Item(module: .memory, enabled: false),
        Item(module: .network, enabled: false), Item(module: .disk, enabled: false),
        Item(module: .power, enabled: false), Item(module: .overview, enabled: true),
    ]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var items = Self.defaultItems
        if let data = defaults.data(forKey: Self.itemsKey),
           let stored = try? JSONDecoder().decode([Item].self, from: data) {
            // Keep the stored order, drop unknown modules, append new ones off.
            items = stored.filter { item in Module.allCases.contains(item.module) }
            for module in Module.allCases where !items.contains(where: { $0.module == module }) {
                items.append(Item(module: module, enabled: false))
            }
        }
        self.items = items
        if let raw = defaults.stringArray(forKey: Self.combinedKey) {
            let values = raw.compactMap(CombinedValue.init(rawValue:))
            combinedValues = values.count == 3 ? values : [.cpu, .memory, .download]
        } else {
            combinedValues = [.cpu, .memory, .download]
        }
        let interval = defaults.double(forKey: Self.intervalKey)
        vitalsInterval = (0.5...5).contains(interval) ? interval : 1
    }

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
        defaults.set(vitalsInterval, forKey: Self.intervalKey)
    }
}
