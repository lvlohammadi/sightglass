import Foundation
import Testing
@testable import SightglassUI

@Suite struct SearchIndexTests {
    private func item(_ title: String, _ kind: SearchItem.Kind = .app, detail: String = "", keywords: String = "") -> SearchItem {
        SearchItem(id: title, kind: kind, title: title, detail: detail, keywords: keywords, actions: [])
    }

    @Test func prefixBeatsWordPrefixBeatsSubstringBeatsScattered() {
        let items = [item("Webkit Docker helper"), item("Docker"), item("redockerize"), item("Dropbox Desktop Kit Extension Runner")]
        let titles = SearchIndex.rank(items, query: "docker").map(\.title)
        #expect(titles == ["Docker", "Webkit Docker helper", "redockerize"])
        #expect(SearchIndex.rank(items, query: "dker").map(\.title).contains("Dropbox Desktop Kit Extension Runner"))
    }

    @Test func caseAndSurroundingSpacesDoNotMatter() {
        #expect(SearchIndex.rank([item("Xcode")], query: "  XCO ").map(\.title) == ["Xcode"])
    }

    @Test func keywordsMatchButRankBelowTitles() {
        let items = [item("Code Helper", keywords: "/Applications/Safari.app"), item("Safari")]
        #expect(SearchIndex.rank(items, query: "safari").map(\.title) == ["Safari", "Code Helper"])
    }

    @Test func noMatchIsLeftOut() {
        #expect(SearchIndex.rank([item("Docker")], query: "zz").isEmpty)
    }

    @Test func emptyQueryShowsTheActionsOnly() {
        let items = [item("Docker"), item("Settings", .action), item("Quit", .action)]
        #expect(SearchIndex.rank(items, query: "").map(\.title) == ["Settings", "Quit"])
    }

    @Test func tiesKeepTheOrderTheyCameIn() {
        let items = [item("node", .process), item("node", .port), item("node", .container)]
        #expect(SearchIndex.rank(items, query: "node").map(\.kind) == [.process, .port, .container])
    }

    @Test func resultsAreCapped() {
        let items = (0..<100).map { item("item \($0)") }
        #expect(SearchIndex.rank(items, query: "item", limit: 30).count == 30)
    }
}

@MainActor @Suite struct KeyComboTests {
    @Test func displaysInMenuOrder() {
        #expect(GlobalShortcut.Name.search.defaultCombo.display == "⌃⌥⌘K")
        #expect(GlobalShortcut.Name.lens.defaultCombo.display == "⌃⌥⌘L")
    }

    @Test func storedComboRoundTrips() {
        let defaults = UserDefaults(suiteName: "sightglass.test.combo.\(UUID().uuidString)")!
        #expect(GlobalShortcut.combo(.lens, defaults: defaults) == GlobalShortcut.Name.lens.defaultCombo)
        let combo = KeyCombo(keyCode: 49, modifiers: 2048)
        GlobalShortcut.store(combo, for: .lens, defaults: defaults)
        #expect(GlobalShortcut.combo(.lens, defaults: defaults) == combo)
    }
}
