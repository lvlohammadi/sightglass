import Foundation
import SightglassInsights
import Testing
@testable import SightglassUI

/// Settings stored by an earlier or later version are kept: a field added since, an enum case
/// renamed or removed, or an element this version does not know costs that field or that element,
/// never the user's whole choice.
@MainActor @Suite struct StoredSettingsTests {
    private func suite() -> (UserDefaults, String) {
        let name = "sightglass.test.stored.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    private func object<T: Encodable>(_ value: T) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
    }

    @Test func aFieldAddedSinceTakesItsDefaultAndTheRestIsKept() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var chosen = MenuBarLayout.standard
        chosen.width = .fixed
        chosen.labels = .icon
        var stored = object(chosen)
        stored.removeValue(forKey: "labels")  // as stored by a version before `labels` existed
        defaults.set(json(stored), forKey: "layout")
        let read = StoredSettings.value("layout", in: defaults, over: MenuBarLayout.standard)
        #expect(read.width == .fixed)
        #expect(read.labels == MenuBarLayout.standard.labels)
        // Nothing stored was lost, so nothing is kept aside.
        #expect(defaults.data(forKey: StoredSettings.backupKey("layout")) == nil)
    }

    @Test func aFieldThisVersionCannotReadFallsBackAloneAndTheStoredValueIsKept() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var chosen = MenuBarLayout.standard
        chosen.labels = .icon
        var stored = object(chosen)
        stored["width"] = "elastic"  // a case a later version added
        let data = json(stored)
        defaults.set(data, forKey: "layout")
        let read = StoredSettings.value("layout", in: defaults, over: MenuBarLayout.standard)
        #expect(read.labels == .icon)
        #expect(read.width == MenuBarLayout.standard.width)
        #expect(defaults.data(forKey: StoredSettings.backupKey("layout")) == data)
        // The first unreadable value is the user's older choice: a later one does not replace it.
        defaults.set(json(["width": 3]), forKey: "layout")
        _ = StoredSettings.value("layout", in: defaults, over: MenuBarLayout.standard)
        #expect(defaults.data(forKey: StoredSettings.backupKey("layout")) == data)
    }

    @Test func menuBarItemsKeepTheirOrderWhenOneModuleIsUnknown() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let stored: [[String: Any]] = [
            ["module": "memory", "enabled": true],
            ["module": "satellites", "enabled": true],  // a module a later version added
            ["module": "cpu", "enabled": true],
        ]
        defaults.set(json(stored), forKey: "menuBarItems")
        let settings = AppSettings(defaults: defaults)
        #expect(Array(settings.items.prefix(2).map(\.module)) == [.memory, .cpu])
        #expect(settings.enabledModules == [.memory, .cpu])
    }

    @Test func alertRulesKeepEveryReadableRuleAndFillFieldsAddedSince() throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let rules = AlertStore.defaults()
        var first = object(rules[0])
        first["threshold"] = 0.75
        first.removeValue(forKey: "minimumInterval")  // as if added after this rule was stored
        var unknown = object(rules[1])
        unknown["subject"] = ["satellite": ["id": "x"]]  // a subject this version cannot read
        let data = json([first, unknown, object(rules[2])])
        let read = try #require(StoredSettings.decodeList(data, element: rules[0]))
        #expect(read.values.map(\.id) == [rules[0].id, rules[2].id])
        #expect(read.values[0].threshold == 0.75)
        #expect(read.values[0].minimumInterval == rules[0].minimumInterval)
        #expect(read.values[1].subject == rules[2].subject)
        #expect(!read.complete)
    }

    @Test func aNestedFieldAddedSinceIsFilledWithoutTouchingItsNeighbours() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var chosen = MenuBarLayout.standard
        chosen.width = .fixed
        chosen.gap = 6
        let read = StoredSettings.decode(json(["width": "fixed", "gap": 6]), over: MenuBarLayout.standard)
        #expect(read.value == chosen)
        #expect(read.complete)
    }

    @Test func aPanelKeepsItsSectionsWhenOneIsUnknown() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let standard = PanelSections.standard(.cpu)
        var entries = standard.entries.map { object($0) }
        entries[0]["shown"] = false
        entries.insert(["section": "quantumCores", "shown": true], at: 1)
        defaults.set(json(["cpu": ["entries": entries]]), forKey: "sections")
        let read = StoredSettings.map("sections", in: defaults, element: PanelSections(entries: []), repairs: true)
        let cpu = read?["cpu"]
        #expect(cpu?.entries.map(\.section) == standard.entries.map(\.section))
        #expect(cpu?.entries.first?.shown == false)
    }

    @Test func choicesSurviveARelaunchOfANewBuild() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let before = AppSettings(defaults: defaults)
        before.setEnabled(.cpu, true)
        before.move(.cpu, by: 2)
        before.glyphOnly = true
        before.performanceMode = .detailed
        before.developer.hidesCleanWorktrees = true
        SettingsMigrations.run(defaults)
        // A new copy of the app reads the same preferences file.
        let after = AppSettings(defaults: defaults)
        #expect(after.items == before.items)
        #expect(after.glyphOnly)
        #expect(after.performanceMode == .detailed)
        #expect(after.developer.hidesCleanWorktrees)
    }
}

@Suite struct SettingsMigrationsTests {
    private func suite() -> (UserDefaults, String) {
        let name = "sightglass.test.migrations.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func eachStepRunsOnceInOrder() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let steps: [SettingsMigrations.Step] = [
            .init(version: 2, summary: "rename") { d in
                if let old = d.string(forKey: "old") { d.set(old, forKey: "new"); d.removeObject(forKey: "old") }
            },
            .init(version: 1, summary: "baseline") { _ in },
        ]
        defaults.set("kept", forKey: "old")
        #expect(SettingsMigrations.run(defaults, steps: steps, appVersion: "9.9") == [1, 2])
        #expect(defaults.string(forKey: "new") == "kept")
        #expect(defaults.integer(forKey: SettingsMigrations.versionKey) == 2)
        #expect(SettingsMigrations.run(defaults, steps: steps) == [])
    }

    @Test func anOlderCopyNeverLowersTheVersion() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(7, forKey: SettingsMigrations.versionKey)
        #expect(SettingsMigrations.run(defaults) == [])
        #expect(defaults.integer(forKey: SettingsMigrations.versionKey) == 7)
    }

    @Test func anImportFromBeforeMigrationsIsTreatedAsTheBaseline() throws {
        let file: [String: Any] = ["format": SettingsTransfer.marker, "version": 1, "settings": ["glyphOnly": true]]
        let settings = try SettingsTransfer.settings(from: file)
        #expect(settings[SettingsMigrations.versionKey] as? Int == 1)
        #expect(settings["glyphOnly"] as? Bool == true)
    }
}
