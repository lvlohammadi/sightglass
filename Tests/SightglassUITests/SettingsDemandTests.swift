import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// What the performance controller asks of the engine for the menu bar (AGENTS.md rule 10).
@MainActor
@Suite(.serialized) struct SettingsDemandTests {
    private func settings() -> (AppSettings, StyleSettings, UserDefaults, String) {
        let name = "sightglass.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        let settings = AppSettings(defaults: defaults)
        let styles = StyleSettings(defaults: defaults)
        StyleSettings.register(styles, for: settings)
        return (settings, styles, defaults, name)
    }

    /// The older three-value setting still holds CPU, memory and download; it is not what the
    /// combined item shows.
    @Test func aValueRemovedFromTheCombinedItemIsNoLongerDemanded() {
        let (settings, styles, defaults, name) = settings()
        defer { defaults.removePersistentDomain(forName: name); Look.current = .standard }
        #expect(settings.combinedValues == [.cpu, .memory, .download])
        #expect(ScreenDemand.demand(settings, openPanels: [], windowShowing: false).menuBar == [.cpu, .memory, .network])
        styles.combined = [.glyph, CellSpec(.cpu, .bars), CellSpec(.memory, .segments)]
        let demand = ScreenDemand.demand(settings, openPanels: [], windowShowing: false)
        #expect(demand.menuBar == [.cpu, .memory])
        #expect(demand.visible.isEmpty)
    }

    @Test func theRestOfTheDemandIsUnchanged() {
        let (settings, _, defaults, name) = settings()
        defer { defaults.removePersistentDomain(forName: name); Look.current = .standard }
        settings.setEnabled(.disk, true)
        let demand = ScreenDemand.demand(settings, openPanels: [.cpu], windowShowing: false)
        #expect(demand.menuBar == [.cpu, .memory, .network, .diskSpace])
        #expect(demand.visible == [.cpu, .processes])
        #expect(demand.showsThreads)
        #expect(demand.menuBarRefresh == settings.effectiveMenuBarRefresh)
    }
}
