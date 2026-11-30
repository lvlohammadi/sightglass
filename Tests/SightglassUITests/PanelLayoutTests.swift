import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// The combined panel's editable layout and the module panels' sections (DESIGN.md 16.7).
@MainActor
@Suite struct PanelLayoutTests {
    func defaults() -> (UserDefaults, String) {
        let name = "sightglass.tests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name) ?? .standard, name)
    }

    @Test func noSavedLayoutIsTodaysOverview() {
        let (d, name) = defaults()
        defer { d.removePersistentDomain(forName: name) }
        let styles = StyleSettings(defaults: d)
        #expect(styles.panelLayout.blocks.map(\.kind) == PanelLayout.standard.blocks.map(\.kind))
        #expect(PanelBlockRows.rows(styles.panelLayout.blocks).first?.blocks.count == 2)
        // An unreadable stored layout also falls back.
        d.set(Data("not json".utf8), forKey: "panel.layout.v1")
        #expect(StyleSettings(defaults: d).panelLayout.blocks.map(\.kind) == PanelLayout.standard.blocks.map(\.kind))
    }

    @Test func layoutRoundTripsThroughDefaultsAndCoding() throws {
        let (d, name) = defaults()
        defer { d.removePersistentDomain(forName: name) }
        let custom = PanelLayoutGallery.custom
        let a = StyleSettings(defaults: d)
        a.panelLayout = custom
        let b = StyleSettings(defaults: d)
        #expect(b.panelLayout == custom)
        let data = try JSONEncoder().encode(custom)
        #expect(try JSONDecoder().decode(PanelLayout.self, from: data) == custom)
    }

    @Test func layoutIsInTheSettingsExport() {
        let (d, name) = defaults()
        defer { d.removePersistentDomain(forName: name) }
        let styles = StyleSettings(defaults: d)
        styles.panelLayout = PanelLayoutGallery.custom
        let exported = SettingsTransfer.export(d.persistentDomain(forName: name) ?? [:])
        let settings = exported["settings"] as? [String: Any] ?? [:]
        #expect(settings["panel.layout.v1"] != nil)
        #expect(settings["panel.sections.v1"] != nil)
    }

    @Test func addRemoveAndReorder() {
        var layout = PanelLayout.standard
        let count = layout.blocks.count
        layout.add(.graph(GraphBlock(series: .download)))
        #expect(layout.blocks.count == count + 1)
        // New blocks go above the own-cost line.
        #expect(layout.blocks.last?.kind == .selfCost)
        #expect(layout.blocks[count - 1].kind == .graph(GraphBlock(series: .download)))
        let graph = layout.blocks[count - 1].id, first = layout.blocks[0].id
        layout.move(graph, before: first)
        #expect(layout.blocks[0].id == graph)
        layout.move(graph, by: 1)
        #expect(layout.blocks[1].id == graph)
        layout.move(graph, before: nil)
        #expect(layout.blocks.last?.id == graph)
        layout.remove(graph)
        #expect(layout.blocks.count == count && !layout.blocks.contains { $0.id == graph })
        for _ in 0..<40 { layout.add(.finding) }
        #expect(layout.blocks.count == PanelLayout.maxBlocks)
    }

    @Test func storedValuesAreKeptInRange() {
        var block = PanelBlock(.owners(OwnersBlock(rows: 40)), size: .large)
        block = block.valid
        #expect(block.size == .regular)
        #expect(block.kind == .owners(OwnersBlock(rows: 10)))
    }

    /// A block that is not in the layout reads nothing: the layout's demands are exactly its blocks'.
    @Test func removedBlocksDoNotSubscribe() {
        var layout = PanelLayout.standard
        #expect(layout.demands.isEmpty)
        layout.add(.internet)
        layout.add(.facts(.developer))
        layout.add(.graph(GraphBlock(series: .cpu, range: .week)))
        #expect(layout.demands == [.networkProbe, .developerStore, .historyStore])
        for block in layout.blocks where block.kind == .internet || block.kind == .facts(.developer) { layout.remove(block.id) }
        #expect(layout.demands == [.historyStore])
        if let g = layout.blocks.first(where: { if case .graph = $0.kind { true } else { false } }) {
            var live = g
            live.kind = .graph(GraphBlock(series: .cpu, range: .live))
            layout.update(live)
        }
        #expect(layout.demands.isEmpty)
    }

    @Test func pickerOffersEveryModule() {
        for module in BlockModule.allCases {
            let choices = PanelBlock.Kind.choices(for: module)
            #expect(choices.first == .module(module))
            #expect(choices.contains(.facts(module)))
        }
        #expect(PanelBlock.Kind.choices(for: nil).contains(.internet))
    }

    @Test func moduleSectionsHideReorderAndGainNewSections() {
        var sections = PanelSections.standard(.cpu)
        sections.setShown(.gpu, false)
        sections.move(.owners, by: -3)
        #expect(sections.visible(.cpu) == [.owners, .graph, .cores, .facts])
        // A saved layout from before a section existed gets it, shown, at the end.
        let old = PanelSections(entries: [.init(section: .owners), .init(section: .graph)])
        #expect(old.visible(.cpu) == [.owners, .graph, .cores, .facts, .gpu])
        let (d, name) = defaults()
        defer { d.removePersistentDomain(forName: name) }
        let a = StyleSettings(defaults: d)
        a.sections[.cpu] = sections
        #expect(StyleSettings(defaults: d).sections(.cpu).visible(.cpu) == [.owners, .graph, .cores, .facts])
        a.resetPanelLayout()
        #expect(a.sections(.cpu).visible(.cpu) == PanelSection.sections(of: .cpu))
    }

    @Test func networkDeveloperAndAISectionsHideAndReorder() {
        for module in [Module.network, .developer, .ai] {
            let all = PanelSection.sections(of: module)
            #expect(all.count >= 4)
            var sections = PanelSections.standard(module)
            #expect(sections.visible(module) == all)
            sections.setShown(all[0], false)
            sections.move(all[all.count - 1], by: -(all.count - 2))
            #expect(sections.visible(module) == [all[all.count - 1]] + all.dropFirst().dropLast())
        }
    }
}
