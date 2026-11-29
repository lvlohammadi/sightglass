import AppKit
import SwiftUI
import Testing
@testable import SightglassEngine
@testable import SightglassUI

@MainActor
@Suite struct MenuBarItemTests {
    /// Every combination of three values the user can pick.
    static var valueSets: [[CombinedValue]] {
        let all = CombinedValue.allCases
        return all.flatMap { a in all.flatMap { b in all.map { c in [a, b, c] } } }
    }

    @Test func everyWorstCaseFitsItsColumnWithLabelAndUnit() {
        for value in CombinedValue.allCases {
            let column = StatusItemMetrics.columnWidth(value)
            for cell in StatusItemMetrics.worstCases(value) {
                #expect(StatusItemRenderer.cellWidth(cell) <= column, "\(value) \(cell.value) \(cell.unit)")
            }
        }
        for module in Module.allCases where module != .overview {
            let content = StatusItemMetrics.moduleWidth(module) - 2 * Tokens.MenuBar.modulePadding
            for cell in StatusItemMetrics.worstCases(module) {
                #expect(StatusItemRenderer.cellWidth(cell) <= content, "\(module) \(cell.value)")
            }
        }
    }

    /// Real content built from extreme and odd snapshots must fit the fixed columns, keep
    /// its label and unit, and never print a zero for an unavailable reading.
    @Test func realContentFitsForExtremeSnapshots() {
        let snapshots = [Fixtures.extreme(), Fixtures.extreme(estimated: true), Fixtures.empty(), Fixtures.typical(), nil]
        for snapshot in snapshots {
            for values in [[CombinedValue.cpu, .memory, .download], [.temperature, .power, .upload], [.gpu, .download, .upload]] {
                let content = StatusContentBuilder.combined(snapshot, values: values, health: .calm, isOpen: false)
                let columns = StatusItemMetrics.columns(values)
                for (cell, column) in zip(content.cells, columns) {
                    #expect(StatusItemRenderer.cellWidth(cell) <= column, "\(values) \(cell)")
                    if cell.tone == .unavailable { #expect(!cell.value.contains("0"), "unavailable shown as a number: \(cell)") }
                    if [.cpu, .memory, .gpu, .temperature, .power].contains(values[content.cells.firstIndex(of: cell) ?? 0]) {
                        #expect(!cell.label.isEmpty)
                    }
                }
            }
            for module in Module.allCases where module != .overview {
                let cell = StatusContentBuilder.module(module, snapshot, isOpen: false).cells[0]
                #expect(cell.label == module.menuLabel)
                if module == .network, cell.tone != .unavailable { #expect(!cell.unit.isEmpty, "the NET item keeps its unit") }
                #expect(StatusItemRenderer.cellWidth(cell) <= StatusItemMetrics.moduleWidth(module) - 2 * Tokens.MenuBar.modulePadding,
                        "\(module) \(cell)")
            }
        }
    }

    @Test func ratesKeepTheirUnitAtEveryMagnitude() {
        for rate in [0.0, 512.0, 340_000, 4_204_019, 99_400_000, 999_400_000, 1.2e9] {
            var s = Fixtures.typical()
            s.network.downBytesPerSecond = .measured(rate)
            let cell = StatusContentBuilder.combined(s, values: [.download], health: .calm, isOpen: false).cells[0]
            #expect(!cell.unit.isEmpty, "rate \(rate)")
            #expect(StatusItemRenderer.cellWidth(cell) <= StatusItemMetrics.columnWidth(.download))
        }
    }

    @Test func widthDependsOnlyOnSettings() {
        for values in Self.valueSets {
            let spec = StatusItemSpec.make(.overview, values: values, glyphOnly: false)
            #expect(spec.width == StatusItemMetrics.combinedWidth(values))
            #expect(spec.width <= 270)   // three rate columns, the widest choice
        }
        #expect(StatusItemSpec.make(.overview, values: [.cpu, .memory, .download], glyphOnly: true).width == Tokens.MenuBar.glyphOnlyWidth)
    }

    /// Renders the glyph with the liquid low and high and compares where the ink sits: a
    /// bitmap drawn upside down or at half size (the 6c3069b fault) fails here.
    @Test(arguments: [1.0, 2.0])
    func glyphIsDrawnUprightAndFullSize(scale: Double) throws {
        func ink(level: Int) throws -> (top: Double, height: Double, rep: NSBitmapImageRep) {
            var content = StatusContent(health: .calm, cells: [], isOpen: false)
            content.level = level
            let spec = StatusItemSpec.make(.overview, values: [], glyphOnly: true)
            let image = StatusItemRenderer.image(content, layout: spec.layout, width: spec.width,
                                                 appearance: try #require(NSAppearance(named: .aqua)), scale: scale)
            let rep = try #require(image.representations.first as? NSBitmapImageRep)
            var top = 0.0, minY = Int.max, maxY = Int.min
            for y in 0..<rep.pixelsHigh {             // y = 0 is the top row
                for x in 0..<rep.pixelsWide {
                    let alpha = rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
                    guard alpha > 0.2 else { continue }
                    if y < rep.pixelsHigh / 2 { top += alpha }
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            return (top, Double(maxY - minY + 1) / scale, rep)
        }
        let low = try ink(level: 1), high = try ink(level: GlyphLevel.steps)
        let spec = StatusItemSpec.make(.overview, values: [], glyphOnly: true)
        #expect(low.rep.pixelsWide == Int((spec.width * scale).rounded(.up)))
        #expect(low.rep.pixelsHigh == Int((Tokens.MenuBar.height * scale).rounded(.up)))
        // Raising the liquid adds ink to the top half. Drawn upside down, the low level would
        // already fill the top and the comparison would invert.
        #expect(high.top > low.top * 1.25, "top-half ink: low \(low.top), high \(high.top)")
        // The ring is 17/24 of the 14 pt glyph box plus its stroke: about 11 pt tall.
        #expect(low.height > 9 && low.height < 13, "glyph ink height \(low.height) pt")
    }

    @Test func templateUnlessAttention() throws {
        let appearance = try #require(NSAppearance(named: .darkAqua))
        let spec = StatusItemSpec.make(.memory, values: [], glyphOnly: false)
        let calm = StatusContentBuilder.module(.memory, Fixtures.typical(), isOpen: false)
        #expect(StatusItemRenderer.image(calm, layout: spec.layout, width: spec.width, appearance: appearance, scale: 2).isTemplate)
        let hot = StatusContentBuilder.module(.memory, Fixtures.extreme(), isOpen: false)
        #expect(hot.cells[0].tone == .crit)
        #expect(!StatusItemRenderer.image(hot, layout: spec.layout, width: spec.width, appearance: appearance, scale: 2).isTemplate)
    }
}

@Suite struct GlyphLevelTests {
    @Test func pressureIsTheHighestComponent() {
        #expect(GlyphLevel.pressure(cpu: 0.1, memory: .normal, thermal: .nominal) == 0.25)
        #expect(GlyphLevel.pressure(cpu: 0.9, memory: .normal, thermal: .nominal) == 0.9)
        #expect(GlyphLevel.pressure(cpu: 0.1, memory: .warning, thermal: .nominal) == 0.7)
        #expect(GlyphLevel.pressure(cpu: 0.1, memory: .normal, thermal: .critical) == 1)
        #expect(GlyphLevel.pressure(cpu: nil, memory: nil, thermal: nil) == 0)
        #expect(GlyphLevel.pressure(cpu: 7, memory: nil, thermal: nil) == 1)
    }

    @Test func stepsAreBoundedAndMonotonic() {
        var previous = 0
        for i in 0...100 {
            let step = GlyphLevel.step(Double(i) / 100)
            #expect(step >= 1 && step <= GlyphLevel.steps)
            #expect(step >= previous)
            previous = step
        }
        #expect(GlyphLevel.step(.nan) == 1)
        #expect(GlyphLevel.step(-3) == 1)
        #expect(GlyphLevel.step(1) == GlyphLevel.steps)
    }

    @Test func waveFollowsActivity() {
        #expect(GlyphLevel.wave(cpu: nil) == 0)
        #expect(GlyphLevel.wave(cpu: 0.02) == 0)
        #expect(GlyphLevel.wave(cpu: 0.2) == 1)
        #expect(GlyphLevel.wave(cpu: 0.8) == 2)
    }
}

/// Audit D4 in the menu bar: tiny readings show as "<1", never as a zero.
@MainActor
@Suite struct MenuBarNonZeroTests {
    static func tiny() -> Snapshot {
        var s = Fixtures.typical()
        s.network.downBytesPerSecond = .measured(300)
        s.battery.systemPowerWatts = .measured(0.03)
        // The typical fixture has no volume; take the extreme one's and leave it 0.2 GB free.
        if var boot = Fixtures.extreme().disk.bootVolume {
            boot.availableBytes = 200_000_000
            s.disk.volumes = [boot]
        }
        return s
    }

    @Test func smallValuesAreNotZero() {
        let s = Self.tiny()
        let cells = StatusContentBuilder.combined(s, values: [.download, .power], health: .calm, isOpen: false).cells
        #expect(cells.map(\.value) == ["↓ <1", "<0.1"])
        let disk = StatusContentBuilder.module(.disk, s, isOpen: false).cells.first?.value
        #expect(disk == "<1 G")
    }

    @Test func powerHasOneDecimalBelowTenWatts() {
        #expect(StatusContentBuilder.menuWatts(4.26) == "4.3")
        #expect(StatusContentBuilder.menuWatts(14.3) == "14")
        #expect(StatusContentBuilder.menuWatts(9.96) == "10")
        #expect(StatusContentBuilder.menuWatts(0) == "0.0")
    }

    /// The worst cases the widths are sized for still cover the new forms.
    @Test func newFormsFitTheMeasuredColumns() {
        for value in [CombinedValue.download, .power] {
            let width = StatusItemMetrics.columnWidth(value)
            for cell in StatusContentBuilder.combined(Self.tiny(), values: [value], health: .calm, isOpen: false).cells {
                #expect(StatusItemRenderer.cellWidth(cell) <= width)
            }
        }
    }
}

@MainActor
@Suite struct WindowCostTests {
    /// The main window's hosting view must not ask SwiftUI for the whole tree's size on every
    /// update: that was most of the window's 12.8% CPU (docs/overhead.md).
    @Test func mainWindowHostingViewDoesNotResizeToContent() {
        let hosting = AppDelegate.hostingView(Text("x"))
        #expect(hosting.sizingOptions.isEmpty)
    }

    @Test func menuBarRefreshDefaultsToTwoSeconds() {
        let defaults = UserDefaults(suiteName: "sightglass-tests-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        #expect(settings.menuBarRefresh == 2)
        #expect(AppSettings.defaultMenuBarRefresh == 2)
    }
}
