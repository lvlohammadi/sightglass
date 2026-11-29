import AppKit
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// What each menu bar style costs to build and rasterise, the part of a redraw Sightglass
/// controls (AppKit's own status item update, about 12 ms, comes after; docs/overhead.md).
/// Prints one line per style for the table in docs/overhead.md and fails if any style takes
/// more than 2 ms, a sixth of AppKit's own cost. Hosted CI runners (CI=true) are shared virtual
/// machines that rasterise without a GPU; there the bound is 10 ms, which still catches a style
/// that does work per frame it should not.
@MainActor
@Suite(.serialized) struct MenuBarCostTests {
    @Test func everyStyleDrawsWellUnderAppKitsOwnCost() throws {
        let appearance = try #require(NSAppearance(named: .darkAqua))
        let history = Options.history()
        let snapshot = Fixtures.typical()
        let clock = ContinuousClock()
        var lines: [String] = []
        let budget = ProcessInfo.processInfo.environment["CI"] == "true" ? 10_000.0 : 2_000.0
        for metric in ItemMetric.allCases {
            for style in metric.styles {
                for colour in [ItemColour.attention, .tint] {
                    var spec = CellSpec(metric, style)
                    spec.options.colour = colour
                    let layout = StatusItemSpec.make(.overview, cells: [spec])
                    // Warm the font caches, then time 200 redraws: build the content, rasterise at 2x.
                    for _ in 0..<5 {
                        _ = StatusItemRenderer.image(StatusContentBuilder.item(.overview, snapshot, cells: [spec], health: .calm, isOpen: false, history: history),
                                                     spec: layout, appearance: appearance, scale: 2)
                    }
                    let runs = 200
                    let elapsed = clock.measure {
                        for _ in 0..<runs {
                            let content = StatusContentBuilder.item(.overview, snapshot, cells: [spec], health: .calm, isOpen: false, history: history)
                            _ = StatusItemRenderer.image(content, spec: layout, appearance: appearance, scale: 2)
                        }
                    }
                    let micros = Double(elapsed.components.attoseconds) / 1e12 / Double(runs) + Double(elapsed.components.seconds) * 1e6 / Double(runs)
                    lines.append(String(format: "draw %@ %@ %@: %.0f µs", metric.rawValue, style.rawValue, colour.rawValue, micros))
                    #expect(micros < budget, "\(metric) \(style) \(colour): \(micros) µs (budget \(budget) µs)")
                }
            }
        }
        print(lines.joined(separator: "\n"))
    }
}
