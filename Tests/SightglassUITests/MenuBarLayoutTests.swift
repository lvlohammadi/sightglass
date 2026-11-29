import AppKit
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// Group mode, spacing, widths and labels (DESIGN.md 16.5).
@MainActor
@Suite struct MenuBarLayoutTests {
    static let modules: [(Module, [CellSpec])] = [
        (.overview, StyleSettings.defaultCombined), (.cpu, [CellSpec(.cpu, .value)]), (.memory, [CellSpec(.memory, .value)]),
        (.network, [CellSpec(.download, .value)]), (.disk, [CellSpec(.disk, .value)]), (.power, [CellSpec(.temperature, .value)]),
    ]

    static var layouts: [MenuBarLayout] {
        var out: [MenuBarLayout] = []
        for grouped in [true, false] {
            for gap in [CGFloat(0), MenuBarLayout.tight, MenuBarLayout.regular, MenuBarLayout.wide, 20] {
                for padding in [CGFloat(0), 1, 8] {
                    for width in MenuBarLayout.WidthMode.allCases {
                        for labels in MenuBarLayout.Labels.allCases {
                            out.append(MenuBarLayout(grouped: grouped, gap: gap, padding: padding, width: width, labels: labels))
                        }
                    }
                }
            }
        }
        return out
    }

    func specs(_ layout: MenuBarLayout) -> [StatusItemSpec] {
        layout.grouped ? [StatusItemSpec.group(Self.modules.map { ($0.0, $0.1) }, coreCount: 11, layout: layout)]
            : Self.modules.map { StatusItemSpec.make($0.0, cells: $0.1, coreCount: 11, layout: layout) }
    }

    /// Every combination with worst-case values: a fitted item is never wider than its fixed
    /// width, the width adds up from the parts, and what each cell draws fits inside its span.
    @Test func everyCombinationFitsWithWorstCaseValues() {
        for layout in Self.layouts {
            for spec in specs(layout) {
                for snapshot in Options.snapshots {
                    let content = spec.content(snapshot, health: .calm, open: [], history: Options.history())
                    let fitted = spec.fitted(to: content)
                    #expect(fitted.width <= spec.width)
                    let parts = fitted.padding * 2 + fitted.widths.reduce(0, +) + fitted.gap * CGFloat(max(fitted.widths.count - 1, 0))
                    #expect(fitted.width == parts.rounded(.up))
                    for (index, cell) in content.cells.enumerated() {
                        var dressed = cell
                        StatusItemMetrics.dress(&dressed, metric: spec.cells[index].metric, labels: layout.labels)
                        let drawn = StatusItemMetrics.drawnWidth(dressed, spec: spec.cells[index], coreCount: 11)
                        #expect(drawn + 2 * layout.padding <= fitted.widths[index] + 0.01,
                                "\(layout) cell \(index) drew \(drawn) in \(fitted.widths[index])")
                        if layout.width == .fixed { #expect(fitted.widths[index] == spec.widths[index]) }
                    }
                }
            }
        }
    }

    /// The default is grouped, tight and fit to the value, and the group is tighter than the
    /// same modules as separate items plus the system's gap.
    @Test func defaultGroupIsTighterThanSeparateItems() {
        let layout = MenuBarLayout.standard
        #expect(layout.grouped && layout.gap == MenuBarLayout.tight && layout.width == .fit)
        let group = specs(layout)[0]
        let separate = specs(MenuBarLayout(grouped: false))
        let separateTotal = separate.map(\.width).reduce(0, +) + MenuBarPreview.systemGap * CGFloat(separate.count - 1)
        #expect(group.width < separateTotal)
    }

    /// With tabular digits a one-digit change moves the cells to its right by at most one digit.
    @Test func oneDigitMovesNeighboursByAtMostOneDigit() {
        let spec = StatusItemSpec.group([(.cpu, [CellSpec(.cpu, .value)]), (.memory, [CellSpec(.memory, .value)])], coreCount: 11,
                                        layout: .standard)
        var a = Fixtures.typical(), b = Fixtures.typical()
        a.cpu.total = .measured(0.09); b.cpu.total = .measured(0.10)
        let wa = spec.fitted(to: spec.content(a, health: .calm, open: [], history: nil)).widths[0]
        let wb = spec.fitted(to: spec.content(b, health: .calm, open: [], history: nil)).widths[0]
        let digit = StatusItemRenderer.width(of: "0", font: StatusItemRenderer.valueFont)
        #expect(wb - wa <= digit.rounded(.up) + 0.01)
        #expect(wb >= wa)
    }

    /// A click opens the panel of the cell under the pointer; between cells, the nearer one.
    @Test func hitTestFindsTheCellsModule() {
        let spec = StatusItemSpec.group(Self.modules.map { ($0.0, $0.1) }, coreCount: 11, layout: MenuBarLayout(gap: 8, width: .fixed))
        for (index, span) in spec.spans.enumerated() {
            #expect(spec.owner(atX: (span.lowerBound + span.upperBound) / 2) == spec.owners[index])
        }
        #expect(spec.owner(atX: -5) == .overview)
        #expect(spec.owner(atX: spec.width + 5) == .power)
        let cpuEnd = spec.span(of: .cpu)?.upperBound ?? 0
        #expect(spec.owner(atX: cpuEnd + 3) == .cpu)
        #expect(spec.owner(atX: cpuEnd + 5) == .memory)
    }

    /// Labels off draw no label; icons take the symbol's square, not the text.
    @Test func labelModesChangeOnlyTheLabel() {
        let cell = [CellSpec(.cpu, .value)]
        let short = StatusItemSpec.group([(.cpu, cell)], coreCount: 11, layout: MenuBarLayout(width: .fixed, labels: .short))
        let off = StatusItemSpec.group([(.cpu, cell)], coreCount: 11, layout: MenuBarLayout(width: .fixed, labels: .off))
        let icon = StatusItemSpec.group([(.cpu, cell)], coreCount: 11, layout: MenuBarLayout(width: .fixed, labels: .icon))
        let labelWidth = StatusItemRenderer.width(of: "CPU", font: StatusItemRenderer.labelFont)
        #expect(abs((short.widths[0] - off.widths[0]) - (labelWidth + StatusItemRenderer.labelGap)) <= 1)
        #expect(abs((icon.widths[0] - off.widths[0]) - (StatusItemRenderer.iconWidth + StatusItemRenderer.labelGap)) <= 1)
        let content = icon.content(Fixtures.typical(), health: .calm, open: [], history: nil)
        var dressed = content.cells[0]
        StatusItemMetrics.dress(&dressed, metric: .cpu, labels: .icon)
        #expect(dressed.label.isEmpty && dressed.icon == "cpu")
        #expect(NSImage(systemSymbolName: dressed.icon, accessibilityDescription: nil) != nil)
        for metric in ItemMetric.allCases where metric != .pressure {
            #expect(NSImage(systemSymbolName: metric.icon, accessibilityDescription: nil) != nil, "\(metric.icon)")
        }
    }

    /// An open module's cells are highlighted, and only in a group.
    @Test func openModuleHighlightsItsCells() throws {
        let spec = StatusItemSpec.group([(.overview, [.glyph]), (.cpu, [CellSpec(.cpu, .value)]), (.memory, [CellSpec(.memory, .value)])],
                                        coreCount: 11, layout: MenuBarLayout(gap: 8, width: .fixed))
        let content = spec.content(Fixtures.typical(), health: .calm, open: [.memory, .network], history: nil)
        #expect(content.openModules == [.memory])
        let image = StatusItemRenderer.image(content, spec: spec, appearance: try #require(NSAppearance(named: .aqua)), scale: 2)
        let rep = try #require(image.representations.first as? NSBitmapImageRep)
        let ink = MenuBarRenderingTests.Ink(rep: rep, scale: 2)
        let cpu = try #require(spec.span(of: .cpu)), memory = try #require(spec.span(of: .memory))
        // The highlight's outline crosses the top rows over memory, not over CPU.
        let overMemory: Double = ink.sum(x0: memory.lowerBound + 2, x1: memory.upperBound - 2, y0: 0, y1: 2, threshold: 0.02)
        let overCPU: Double = ink.sum(x0: cpu.lowerBound + 2, x1: cpu.upperBound - 2, y0: 0, y1: 2, threshold: 0.02)
        #expect(overMemory > overCPU + 1, "memory \(overMemory), cpu \(overCPU)")
    }

    /// The layout round-trips through the defaults and out-of-range values are clamped.
    @Test func layoutRoundTripsAndClamps() {
        let name = "sightglass.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defer { defaults.removePersistentDomain(forName: name) }
        let a = StyleSettings(defaults: defaults)
        #expect(a.layout == .standard)
        a.layout = MenuBarLayout(grouped: false, gap: 99, padding: -3, width: .fixed, labels: .icon)
        #expect(a.layout.gap == MenuBarLayout.gapRange.upperBound && a.layout.padding == 0)
        let b = StyleSettings(defaults: defaults)
        #expect(b.layout == a.layout)
        b.resetMenuBar()
        #expect(b.layout == .standard)
    }

    /// The default combined item is graphic: the glyph, CPU bars, memory segments and a network graph.
    @Test func defaultItemIsAMixOfStyles() {
        #expect(StyleSettings.defaultCombined.map(\.style) == [.level, .bars, .segments, .graph])
        let name = "sightglass.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(StyleSettings(defaults: defaults, legacy: [.cpu, .memory, .download]).combined == StyleSettings.defaultCombined)
        #expect(StyleSettings(defaults: defaults, legacy: [.gpu, .memory, .upload]).combined.map(\.metric) == [.pressure, .gpu, .memory, .upload])
    }
}
