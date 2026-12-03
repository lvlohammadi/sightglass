import AppKit
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// The Developer figure has one label, in a group and in its own item (DESIGN.md 6: "DEV 3").
@MainActor
@Suite struct GroupedDeveloperLabelTests {
    static let cells = [Module.developer.defaultItem]

    @Test func theGroupDrawsTheDeveloperItemsLabel() {
        let grouped = StatusItemSpec.group([(.cpu, [CellSpec(.cpu, .value)]), (.developer, Self.cells)], coreCount: 11,
                                           layout: MenuBarLayout(grouped: true, width: .fixed))
        let separate = StatusItemSpec.make(.developer, cells: Self.cells, coreCount: 11, layout: MenuBarLayout(grouped: false, width: .fixed))
        #expect(grouped.labels.last == Module.developer.menuLabel)
        #expect(grouped.labels.last == separate.labels.last)
        let inGroup = grouped.content(Fixtures.typical(), health: .calm, open: [], history: nil).cells.last
        let alone = separate.content(Fixtures.typical(), health: .calm, open: [], history: nil).cells.last
        #expect(inGroup?.label == Module.developer.menuLabel)
        #expect(inGroup?.label == alone?.label)
        // Every other cell of a group keeps its metric's own label.
        #expect(grouped.labels.first == ItemMetric.cpu.label)
    }

    /// The label the cell draws is the one its width was measured with, so it still fits.
    @Test func theGroupedCellFitsItsMeasuredWidth() {
        let spec = StatusItemSpec.group([(.developer, Self.cells)], coreCount: 11, layout: MenuBarLayout(grouped: true, width: .fixed))
        let content = spec.content(Fixtures.typical(), health: .calm, open: [], history: nil)
        #expect(StatusItemMetrics.drawnWidth(content.cells[0], spec: spec.cells[0], coreCount: 11) <= spec.widths[0] + 0.01)
    }

    @Test func aLabelSwitchedOffStaysOff() {
        let spec = StatusItemSpec.group([(.developer, Self.cells)], coreCount: 11,
                                        layout: MenuBarLayout(grouped: true, width: .fixed, labels: .off))
        #expect(spec.content(Fixtures.typical(), health: .calm, open: [], history: nil).cells[0].label.isEmpty)
    }
}
