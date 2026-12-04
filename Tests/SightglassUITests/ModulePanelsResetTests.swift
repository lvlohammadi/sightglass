import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// Settings › Panels › Module panels › "Reset panels to default".
@MainActor
@Suite struct ModulePanelsResetTests {
    @Test func resettingTheModulePanelsKeepsTheCombinedPanelsLayout() {
        let name = "sightglass.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        defer { d.removePersistentDomain(forName: name) }
        let styles = StyleSettings(defaults: d)
        let custom = PanelLayoutGallery.custom
        #expect(custom != PanelLayout.standard)
        styles.panelLayout = custom
        var sections = PanelSections.standard(.cpu)
        sections.setShown(.gpu, false)
        styles.sections[.cpu] = sections

        styles.resetPanelLayout()

        #expect(styles.sections(.cpu).visible(.cpu) == PanelSection.sections(of: .cpu))
        #expect(styles.panelLayout == custom)
        // And as stored: the next launch reads the same.
        #expect(StyleSettings(defaults: d).panelLayout == custom)
    }
}
