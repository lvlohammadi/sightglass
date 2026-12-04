import Foundation
import Testing
@testable import SightglassUI

@MainActor @Suite struct FreshInstallItemsTests {
    /// With nothing stored yet, every module is in the list, so each can be turned on at once.
    @Test func everyModuleCanBeTurnedOnBeforeAnythingWasSaved() {
        let name = "sightglass.test.fresh-items.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let settings = AppSettings(defaults: defaults)
        #expect(Set(settings.items.map(\.module)) == Set(Module.allCases))
        #expect(settings.items.count == Module.allCases.count)
        #expect(settings.enabledModules == [.overview])
        settings.setEnabled(.developer, true)
        #expect(settings.isEnabled(.developer))
        defaults.removePersistentDomain(forName: name)
    }
}
