import AppKit
import SwiftUI
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// Every option a cell can take, for exhaustive width tests.
@MainActor
enum Options {
    static var all: [ItemOptions] {
        var out: [ItemOptions] = []
        for label in [true, false] {
            for unit in [true, false] {
                for value in [true, false] {
                    for compact in [true, false] {
                        out.append(ItemOptions(showLabel: label, showUnit: unit, showValue: value, compact: compact, colour: .attention))
                    }
                }
            }
        }
        return out
    }

    /// Every metric in every style it offers, with every option.
    static var specs: [CellSpec] {
        ItemMetric.allCases.flatMap { metric in metric.styles.flatMap { style in all.map { CellSpec(metric, style, options: $0) } } }
    }

    static func history() -> MenuBarHistory {
        let h = MenuBarHistory()
        let ramp = (0..<60).map { Double($0) / 59 }
        h.set(.cpu, ramp); h.set(.gpu, ramp); h.set(.memory, ramp)
        h.set(.download, ramp.map { $0 * 9e8 }); h.set(.upload, ramp.map { $0 * 3e8 })
        h.set(.temperature, ramp.map { 30 + $0 * 70 }); h.set(.power, ramp.map { $0 * 90 })
        return h
    }

    static let snapshots: [Snapshot?] = [Fixtures.extreme(), Fixtures.extreme(estimated: true), Fixtures.empty(), Fixtures.typical(), nil]
}

@MainActor
@Suite struct MenuBarItemTests {
    /// The text item of DESIGN.md section 6 keeps its width in the classic layout.
    @Test func textCombinedItemKeepsItsColumns() {
        let spec = StatusItemSpec.make(.overview, cells: [.glyph, CellSpec(.cpu, .value), CellSpec(.memory, .value), CellSpec(.download, .value)], coreCount: 11)
        #expect(spec.widths[0] == Tokens.MenuBar.glyphColumn)
        let legacy = Tokens.MenuBar.padding * 2 + Tokens.MenuBar.glyphColumn
            + [ItemMetric.cpu, .memory, .download].map { StatusItemMetrics.cellWidth(CellSpec($0, .value), label: $0.label, coreCount: 11) + Tokens.MenuBar.gap }.reduce(0, +)
        #expect(spec.width == legacy.rounded(.up))
        #expect(StatusItemSpec.make(.overview, cells: [.glyph]).width == Tokens.MenuBar.glyphOnlyWidth)
    }

    /// Every style, every option, every value state: what a cell draws never exceeds its fixed width.
    @Test func everyStyleFitsItsWidthWithWorstCaseValues() {
        let history = Options.history()
        for spec in Options.specs {
            for module in [Module.overview, .cpu] where module == .overview || module.itemMetrics.contains(spec.metric) {
                let label = StatusItemMetrics.label(spec, module: module)
                let width = StatusItemMetrics.cellWidth(spec, label: label, coreCount: 11)
                for snapshot in Options.snapshots {
                    let cell = StatusContentBuilder.cell(spec, snapshot, history: history, moduleLabel: module == .overview ? nil : module.menuLabel)
                    #expect(StatusItemMetrics.drawnWidth(cell, spec: spec, coreCount: 11) <= width + 0.01,
                            "\(spec.metric) \(spec.style) \(spec.options) \(cell.value) \(cell.unit)")
                }
            }
        }
    }

    /// Rates at every magnitude keep their unit and fit, in every style that draws them.
    @Test func ratesKeepTheirUnitAtEveryMagnitude() {
        for rate in [0.0, 512.0, 340_000, 4_204_019, 99_400_000, 999_400_000, 1.2e9] {
            var s = Fixtures.typical()
            s.network.downBytesPerSecond = .measured(rate)
            s.network.upBytesPerSecond = .measured(rate)
            for spec in [CellSpec(.download, .value), CellSpec(.download, .graph), CellSpec(.network, .split), CellSpec(.network, .graph)] {
                let cell = StatusContentBuilder.cell(spec, s, history: Options.history())
                #expect(!cell.unit.isEmpty, "rate \(rate)")
                #expect(StatusItemMetrics.drawnWidth(cell, spec: spec, coreCount: 11) <= StatusItemMetrics.cellWidth(spec, label: spec.metric.label, coreCount: 11) + 0.01)
            }
        }
    }

    /// The width depends only on the settings, never on what is shown.
    @Test func widthDependsOnlyOnSettings() {
        for spec in Options.specs {
            let a = StatusItemSpec.make(.overview, cells: [spec, CellSpec(.cpu)])
            let b = StatusItemSpec.make(.overview, cells: [spec, CellSpec(.cpu)])
            #expect(a.width == b.width)
            #expect(a.width <= 300, "\(spec.metric) \(spec.style) \(a.width)")
        }
        // Four of the widest cells still fit a crowded menu bar's worst case.
        let wide = Array(repeating: CellSpec(.network, .graph), count: 4)
        #expect(StatusItemSpec.make(.overview, cells: wide).width < 640)
    }

    /// An unavailable reading draws as a dash or an empty track, never as a number or a filled graphic.
    @Test func unavailableIsNeverDrawnAsZero() {
        for spec in Options.specs {
            for snapshot in [Fixtures.empty(), nil] {
                let cell = StatusContentBuilder.cell(spec, snapshot, history: MenuBarHistory())
                if spec.metric == .aiUsage {
                    // With nothing known the AI item is the glyph alone: no number, no dash.
                    #expect(cell.value.isEmpty, "\(spec.style): \(cell.value)")
                } else if spec.metric != .pressure, spec.drawsText {
                    #expect(cell.value.contains("—") || spec.style == .split, "\(spec.metric) \(spec.style): \(cell.value)")
                }
                #expect(!cell.value.contains("0"), "unavailable shown as a number: \(cell)")
                if spec.metric != .pressure {
                    #expect(cell.level == nil, "\(spec.metric) \(spec.style) level \(String(describing: cell.level))")
                }
                #expect(cell.series.allSatisfy { $0 == nil })
                #expect(cell.parts.isEmpty)
            }
        }
    }

    /// An estimate keeps its ≈ in the number and marks the graphic.
    @Test func estimatesAreMarked() {
        let s = Gallery.estimated(Fixtures.typical())
        for metric in [ItemMetric.cpu, .gpu, .memory, .download, .upload, .temperature, .power, .battery] {
            for style in metric.styles where style != .split {
                let cell = StatusContentBuilder.cell(CellSpec(metric, style), s, history: Options.history())
                #expect(cell.estimated, "\(metric) \(style)")
                if CellSpec(metric, style).drawsText { #expect(cell.value.contains("≈"), "\(metric) \(style) \(cell.value)") }
            }
        }
    }

    @Test func templateUnlessTintedOrAttention() throws {
        let appearance = try #require(NSAppearance(named: .darkAqua))
        func image(_ spec: CellSpec, _ s: Snapshot) -> NSImage {
            let layout = StatusItemSpec.make(.memory, cells: [spec])
            return StatusItemRenderer.image(StatusContentBuilder.item(.memory, s, cells: [spec], health: .calm, isOpen: false),
                                            spec: layout, appearance: appearance, scale: 2)
        }
        #expect(image(CellSpec(.memory), Fixtures.typical()).isTemplate)
        #expect(!image(CellSpec(.memory), Fixtures.extreme()).isTemplate)
        var mono = CellSpec(.memory); mono.options.colour = .monochrome
        #expect(image(mono, Fixtures.extreme()).isTemplate)
        var tint = CellSpec(.memory, .ring); tint.options.colour = .tint
        #expect(!image(tint, Fixtures.typical()).isTemplate)
    }
}

/// Renders every style and checks where its ink lands: an image drawn upside down, mirrored,
/// at half size or in a corner (the 6c3069b fault) fails here.
@MainActor
@Suite struct MenuBarRenderingTests {
    struct Ink { var rep: NSBitmapImageRep; var scale: Double
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        /// Ink in a rectangle given in points, y down, counting only pixels above `threshold`.
        func sum(x0: Double, x1: Double, y0: Double, y1: Double, threshold: CGFloat = 0.5) -> Double {
            var total = 0.0
            for y in Int(y0 * scale)..<min(Int(y1 * scale), rep.pixelsHigh) {
                for x in Int(x0 * scale)..<min(Int(x1 * scale), rep.pixelsWide) where alpha(x, y) > threshold { total += Double(alpha(x, y)) }
            }
            return total
        }
        var bounds: (minY: Double, maxY: Double)? {
            var minY = Int.max, maxY = Int.min
            for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide where alpha(x, y) > 0.2 { minY = min(minY, y); maxY = max(maxY, y) } }
            return minY == Int.max ? nil : (Double(minY) / scale, Double(maxY + 1) / scale)
        }
    }

    func render(_ spec: CellSpec, _ s: Snapshot?, history: MenuBarHistory = Options.history(), scale: Double, health: Health = .calm,
                coreCount: Int = StatusItemMetrics.coreCount) throws -> (Ink, StatusItemSpec) {
        let layout = StatusItemSpec.make(.overview, cells: [spec], coreCount: coreCount)
        let content = StatusContentBuilder.item(.overview, s, cells: [spec], health: health, isOpen: false, history: history)
        let image = StatusItemRenderer.image(content, spec: layout, appearance: try #require(NSAppearance(named: .aqua)), scale: scale)
        let rep = try #require(image.representations.first as? NSBitmapImageRep)
        return (Ink(rep: rep, scale: scale), layout)
    }

    /// Every style at scale 1 and 2: the bitmap has the item's size in pixels, something is
    /// drawn, and the drawing sits inside the 22 pt bar, centred.
    @Test(arguments: [1.0, 2.0])
    func everyStyleRendersAtFullSizeAndCentred(scale: Double) throws {
        for metric in ItemMetric.allCases {
            for style in metric.styles {
                for snapshot in [Fixtures.typical(), Gallery.estimated(Fixtures.typical()), Fixtures.empty()] {
                    let (ink, layout) = try render(CellSpec(metric, style), snapshot, scale: scale)
                    #expect(ink.rep.pixelsWide == Int((layout.width * scale).rounded(.up)))
                    #expect(ink.rep.pixelsHigh == Int((Tokens.MenuBar.height * scale).rounded(.up)))
                    let bounds = try #require(ink.bounds, "\(metric) \(style) drew nothing")
                    #expect(bounds.minY >= 1 && bounds.maxY <= 21, "\(metric) \(style) ink \(bounds)")
                    #expect(abs((bounds.minY + bounds.maxY) / 2 - 11) < 3.5, "\(metric) \(style) not centred: \(bounds)")
                }
            }
        }
    }

    /// A rising graph has its newest, highest samples at the top right.
    @Test(arguments: [1.0, 2.0])
    func graphIsUprightAndFillsFromTheRight(scale: Double) throws {
        var spec = CellSpec(.cpu, .graph); spec.options.showLabel = false; spec.options.showValue = false
        let (ink, layout) = try render(spec, Fixtures.typical(), scale: scale)
        let left = layout.padding, right = layout.padding + layout.widths[0], mid = (left + right) / 2
        let topRight = ink.sum(x0: mid, x1: right, y0: 3, y1: 11), topLeft = ink.sum(x0: left, x1: mid, y0: 3, y1: 11)
        #expect(topRight > topLeft * 1.5, "top right \(topRight), top left \(topLeft)")
    }

    /// A ring at a quarter fills the top right quadrant, not the bottom left.
    @Test(arguments: [1.0, 2.0])
    func ringRunsClockwiseFromTheTop(scale: Double) throws {
        var s = Fixtures.typical(); s.cpu.total = .measured(0.25)
        var spec = CellSpec(.cpu, .ring); spec.options.showLabel = false; spec.options.showValue = false
        let (ink, layout) = try render(spec, s, scale: scale)
        let cx = layout.padding + layout.widths[0] / 2
        let topRight = ink.sum(x0: cx, x1: cx + 9, y0: 2, y1: 11), bottomLeft = ink.sum(x0: cx - 9, x1: cx, y0: 11, y1: 20)
        #expect(topRight > 0 && topRight > bottomLeft * 3, "top right \(topRight), bottom left \(bottomLeft)")
    }

    /// Busy performance cores sit on the left and their bars grow from the bottom. The layout
    /// takes the fixture's 11 cores, not this Mac's: a hosted runner has 3.
    @Test(arguments: [1.0, 2.0])
    func coreBarsArePerformanceFirstAndGrowUp(scale: Double) throws {
        var s = Fixtures.typical()
        s.cpu.cores = (0..<11).map { CoreUsage(index: $0, kind: $0 < 6 ? .efficiency : .performance, usage: .measured($0 < 6 ? 0 : 0.5)) }
        var spec = CellSpec(.cpu, .bars); spec.options.showLabel = false; spec.options.showValue = false
        let (ink, layout) = try render(spec, s, scale: scale, coreCount: 11)
        let left = layout.padding, right = layout.padding + layout.widths[0], mid = (left + right) / 2
        #expect(ink.sum(x0: left, x1: mid, y0: 4, y1: 18) > ink.sum(x0: mid, x1: right, y0: 4, y1: 18) * 2)
        #expect(ink.sum(x0: left, x1: mid, y0: 11, y1: 18) > ink.sum(x0: left, x1: mid, y0: 4, y1: 10) * 2)
    }

    /// The glyph's liquid rises with pressure; drawn upside down the comparison inverts.
    @Test(arguments: [1.0, 2.0])
    func glyphIsDrawnUprightAndFullSize(scale: Double) throws {
        func ink(level: Int) throws -> (top: Double, height: Double) {
            var content = StatusContent(health: .calm, cells: [StatusContentBuilder.cell(.glyph, Fixtures.typical(), history: nil)], isOpen: false)
            content.level = level
            let spec = StatusItemSpec.make(.overview, cells: [.glyph])
            let image = StatusItemRenderer.image(content, spec: spec, appearance: try #require(NSAppearance(named: .aqua)), scale: scale)
            let rep = try #require(image.representations.first as? NSBitmapImageRep)
            let i = Ink(rep: rep, scale: scale)
            let bounds = try #require(i.bounds)
            return (i.sum(x0: 0, x1: spec.width, y0: 0, y1: 11, threshold: 0.2), bounds.maxY - bounds.minY)
        }
        let low = try ink(level: 1), high = try ink(level: GlyphLevel.steps)
        #expect(high.top > low.top * 1.25, "top-half ink: low \(low.top), high \(high.top)")
        #expect(low.height > 9 && low.height < 13, "glyph ink height \(low.height) pt")
    }

    /// A battery charges from the left.
    @Test func batteryFillsFromTheLeft() throws {
        var s = Fixtures.typical(); s.battery.chargeFraction = .measured(0.3); s.battery.isCharging = .measured(false)
        var spec = CellSpec(.battery, .segments); spec.options.showLabel = false; spec.options.showValue = false
        let (ink, layout) = try render(spec, s, scale: 2)
        let left = layout.padding, w = layout.widths[0]
        #expect(ink.sum(x0: left + 2, x1: left + w * 0.35, y0: 8, y1: 14) > ink.sum(x0: left + w * 0.5, x1: left + w * 0.85, y0: 8, y1: 14) * 3)
    }
}

/// The text of every number is what it was before styles existed.
@MainActor
@Suite struct MenuBarTextTests {
    @Test func numbersAreUnchanged() {
        let s = Fixtures.typical()
        let expected: [(ItemMetric, String, String, String)] = [
            (.cpu, "CPU", "23%", ""), (.memory, "MEM", "71%", ""), (.gpu, "GPU", "8%", ""),
            (.download, "", "↓ 4.2", "MB/s"), (.upload, "", "↑ 300", "KB/s"),
            (.temperature, "TMP", "62°", ""), (.power, "PWR", "14", "W"), (.disk, "SSD", "68 G", ""), (.battery, "BAT", "64%", ""),
        ]
        for (metric, label, value, unit) in expected {
            let cell = StatusContentBuilder.cell(CellSpec(metric, .value), s, history: nil)
            #expect(cell.label == label && cell.value == value && cell.unit == unit, "\(metric): \(cell.label) \(cell.value) \(cell.unit)")
            // Every style shows the same number.
            for style in metric.styles where style != .split && CellSpec(metric, style).drawsText {
                #expect(StatusContentBuilder.cell(CellSpec(metric, style), s, history: nil).value == value, "\(metric) \(style)")
            }
        }
    }

    @Test func optionsOnlyHideTheUnitAndLabel() {
        var spec = CellSpec(.cpu, .value)
        spec.options.showUnit = false; spec.options.showLabel = false
        let cell = StatusContentBuilder.cell(spec, Fixtures.typical(), history: nil)
        #expect(cell.label.isEmpty && cell.value == "23" && cell.unit.isEmpty)
    }

    @Test func moduleItemsKeepTheirShortLabels() {
        for module in Module.allCases where module != .overview {
            let content = StatusContentBuilder.item(module, Fixtures.typical(), cells: [module.defaultItem], health: .calm, isOpen: false)
            #expect(content.cells[0].label == module.menuLabel)
        }
    }

    @Test func spokenSentence() {
        let sentence = StatusContentBuilder.spoken(.overview, Fixtures.typical(), cells: [.glyph, CellSpec(.cpu), CellSpec(.memory), CellSpec(.download)])
        #expect(sentence == "Sightglass: calm, CPU 23 percent, memory 71 percent, download 4.2 megabytes per second")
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
        let cells = StatusContentBuilder.item(.overview, s, cells: [CellSpec(.download, .value), CellSpec(.power, .value)], health: .calm, isOpen: false).cells
        #expect(cells.map(\.value) == ["↓ <1", "<0.1"])
        let disk = StatusContentBuilder.item(.disk, s, cells: [Module.disk.defaultItem], health: .calm, isOpen: false).cells.first?.value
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
        for metric in [ItemMetric.download, .power] {
            for style in metric.styles {
                let spec = CellSpec(metric, style)
                let width = StatusItemMetrics.cellWidth(spec, label: metric.label, coreCount: 11)
                for cell in StatusContentBuilder.item(.overview, Self.tiny(), cells: [spec], health: .calm, isOpen: false).cells {
                    #expect(StatusItemMetrics.drawnWidth(cell, spec: spec, coreCount: 11) <= width)
                }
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
