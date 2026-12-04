import AppKit
import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// ⌘K search, driven through the same action the shortcut, the window's ⌘K, the menu item and
/// `--search` all call.
@MainActor
@Suite(.serialized) struct SearchActionTests {
    final class Actions: AppActions {
        let model: AppModel
        var opened: [WindowArea] = []
        init(model: AppModel) { self.model = model }
        func openWindow(_ area: WindowArea) { opened.append(area) }
        func openSettings() {}
        func toggleSearch() { SearchPaletteController.shared.toggle(model: model, actions: self) }
    }

    static func model() -> AppModel {
        let defaults = TestDefaults.suite("sightglass.test.search-\(UUID().uuidString)")!
        return AppModel(settings: AppSettings(defaults: defaults),
                        sampler: Sampler(sources: EngineSources(machine: MachineInfo.current())))
    }

    @Test func theActionOpensThePaletteWithResultsAndClosesIt() {
        let actions = Actions(model: Self.model())
        let search = SearchPaletteController.shared
        search.close()
        actions.toggleSearch()
        #expect(search.isOpen)
        #expect(!search.items.isEmpty)
        let found = SearchIndex.rank(search.items, query: "timeline")
        #expect(found.first.map { $0.title.localizedCaseInsensitiveContains("timeline") } == true)
        // Running the first result does what it says.
        found.first?.actions.first?.run()
        #expect(actions.opened == [.timeline])
        actions.toggleSearch()
        #expect(!search.isOpen)
    }
}
