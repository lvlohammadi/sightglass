import AppKit
import SwiftUI
import Testing
@testable import SightglassEngine
@testable import SightglassUI
@testable import SightglassHistory

@MainActor
@Suite(.serialized) struct StyleSettingsTests {
    func defaults() -> UserDefaults {
        let name = "sightglass.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func roundTrip() {
        let d = defaults()
        let a = StyleSettings(defaults: d)
        a.look = Look(theme: .solid, palette: .mono, graph: .step, density: .compact, figures: .rounded)
        var cell = CellSpec(.cpu, .bars); cell.options = ItemOptions(showLabel: false, showUnit: false, showValue: true, compact: true, colour: .tint)
        a.combined = [.glyph, cell, CellSpec(.network, .graph)]
        a.setItem(.power, CellSpec(.battery, .segments))
        a.setItem(.disk, CellSpec(.disk, .ring))
        let b = StyleSettings(defaults: d)
        #expect(b.look == a.look)
        #expect(b.combined == a.combined)
        #expect(b.item(.power) == CellSpec(.battery, .segments))
        #expect(b.item(.disk) == CellSpec(.disk, .ring))
        #expect(b.item(.cpu) == Module.cpu.defaultItem)
        Look.current = .standard
    }

    @Test func seedsFromTheOlderSettingOnce() {
        let d = defaults()
        let a = StyleSettings(defaults: d, legacy: [.gpu, .temperature, .upload])
        #expect(a.combined == [.glyph, CellSpec(.gpu, .value), CellSpec(.temperature, .value), CellSpec(.upload, .value)])
        a.removeCell(3)
        #expect(StyleSettings(defaults: d, legacy: [.cpu]).combined.count == 3)
        Look.current = .standard
    }

    @Test func rejectsWhatAMetricDoesNotOffer() {
        let d = defaults()
        let a = StyleSettings(defaults: d)
        a.setItem(.memory, CellSpec(.cpu, .value))          // not a memory metric
        #expect(a.item(.memory) == Module.memory.defaultItem)
        #expect(CellSpec(.download, .ring).style == .value)  // rings are not offered for rates
        a.setCell(0, CellSpec(.pressure, .graph))
        #expect(a.combined[0].style == .level)
        for _ in 0..<6 { a.addCell() }
        #expect(a.combined.count == StyleSettings.maxCells)
        for _ in 0..<6 { a.removeCell(0) }
        #expect(a.combined.count == 1)
        Look.current = .standard
    }

    @Test func glyphOnlyKeepsTheLevelCell() {
        let a = StyleSettings(defaults: defaults())
        #expect(a.cells(for: .overview, glyphOnly: true) == [.glyph])
        #expect(a.cells(for: .overview, glyphOnly: false) == StyleSettings.defaultCombined)
        Look.current = .standard
    }

    @Test func corruptStoredValuesFallBack() {
        let d = defaults()
        d.set(Data("nonsense".utf8), forKey: "appearance.look.v1")
        d.set(Data("[]".utf8), forKey: "menuBar.combined.v1")
        let a = StyleSettings(defaults: d)
        #expect(a.look == .standard)
        #expect(a.combined == StyleSettings.defaultCombined)
    }
}

@MainActor
@Suite(.serialized) struct LookTests {
    @Test func tokensFollowTheCurrentPalette() {
        let saved = Look.current
        defer { Look.current = saved }
        Look.current = Look(palette: .spectrum)
        let spectrum = NSColor(Tokens.Palette.cpu)
        Look.current = Look(palette: .mono)
        let mono = NSColor(Tokens.Palette.memory)
        #expect(Look.current.palette == .mono)
        #expect(spectrum != mono)
        // Heat is semantic: the same in every palette.
        #expect(HuePalette.monoHex[.heat]?.dark == HuePalette.spectrumHex[.heat]?.dark && HuePalette.monoHex[.heat]?.light == HuePalette.spectrumHex[.heat]?.light)
        #expect(HuePalette.nsAccent[.heat] === HuePalette.nsSpectrum[.heat])
    }

    /// Mono tells resources apart by lightness: every pair differs by a clear step.
    @Test func monoResourcesDifferInLightness() throws {
        for dark in [true, false] {
            let lightness = try HuePalette.monoHex.filter { $0.key != .heat }.map { _, hex -> Double in
                let c = try #require(Tokens.nsRGB(dark ? hex.dark : hex.light).usingColorSpace(.sRGB))
                func lin(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                let y = 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
                return y > 0.008856 ? 116 * pow(y, 1.0 / 3) - 16 : 903.3 * y
            }.sorted()
            for (a, b) in zip(lightness, lightness.dropFirst()) { #expect(b - a >= 6, "L* \(lightness)") }
        }
    }

    @Test func densityAndFiguresChangeMeasuresNotNumbers() {
        #expect(Look(density: .compact).panelPadding < Look.standard.panelPadding)
        #expect(Look(density: .compact).ownerRows == 4)
        #expect(Look(figures: .monospaced).fontDesign == .monospaced)
        // The figure font changes widths, so the menu bar item is re-measured; the text is the same.
        let saved = Look.current
        defer { Look.current = saved }
        let text = StatusContentBuilder.cell(CellSpec(.cpu), Fixtures.typical(), history: nil).value
        Look.current = Look(figures: .monospaced)
        #expect(StatusContentBuilder.cell(CellSpec(.cpu), Fixtures.typical(), history: nil).value == text)
        for spec in Options.specs.prefix(200) {
            let cell = StatusContentBuilder.cell(spec, Fixtures.extreme(), history: Options.history())
            #expect(StatusItemMetrics.drawnWidth(cell, spec: spec, coreCount: 11)
                    <= StatusItemMetrics.cellWidth(spec, label: spec.metric.label, coreCount: 11) + 0.01)
        }
    }
}

@MainActor
@Suite struct DetailComponentTests {
    @Test func ownerTrendsAreBounded() {
        let trends = OwnerTrends()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let owners = (0..<60).map { i -> OwnerUsage in
            var o = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: "app\(i)"), name: "App \(i)", bundlePath: nil))
            o.cpu = .measured(Double(i) / 10)
            o.memoryBytes = UInt64(i) << 20
            return o
        }
        for step in 0..<100 { trends.record(owners, at: start.addingTimeInterval(Double(step) * 2)) }
        for resource in OwnerTrends.Resource.allCases {
            let table = trends.points[resource] ?? [:]
            #expect(table.count <= OwnerTrends.ownersPerResource)
            for (_, points) in table { #expect(points.count <= 31) }
        }
        #expect(trends.trend(.cpu, OwnerID(kind: .app, key: "app59")).count == 31)
        #expect(trends.trend(.cpu, OwnerID(kind: .app, key: "app0")).isEmpty)
    }

    @Test func miniTrendKeepsGapsAndHoldsShortHoles() {
        let t0 = Date(timeIntervalSince1970: 0)
        let points = [0, 5, 10, 40, 45].map { OwnerTrends.Point(time: t0.addingTimeInterval(Double($0)), value: Double($0)) }
        let slots = MiniTrend.slots(points)
        #expect(slots.count == 30)
        #expect(slots.last == 45)
        // 10 s to 40 s has no sweep: a real gap, not a line.
        #expect(slots[14] == nil)
        // A 5 s sweep cadence reads as a line.
        #expect(slots[27] != nil)
    }

    @Test func segmentedRingNeverExceedsOneTurn() {
        let parts = [0.5, 0.4, 0.3].map { RingPart(name: "\($0)", fraction: $0, color: .red) }
        let spans = SegmentedRing<EmptyView>.spans(parts)
        #expect(spans.last?.end == 1)
        #expect(spans.allSatisfy { $0.end >= $0.start })
    }

    @Test func heatStripScale() {
        #expect(HeatStrip.fraction(20) == 0)
        #expect(HeatStrip.fraction(100) == 1)
        #expect(HeatStrip.fraction(-5) == 0)
        #expect(abs(HeatStrip.fraction(60) - 0.5) < 1e-9)
    }

    @Test func scrubberFindsTheSampleUnderThePointer() {
        let values: [Double?] = (0..<60).map { Double($0) }
        #expect(SeriesLayout.index(atX: 400, count: 60, slots: 120, width: 400) == 59)
        #expect(SeriesLayout.index(atX: 0, count: 60, slots: 120, width: 400) == nil)
        let rect = CGRect(x: 0, y: 0, width: 400, height: 64)
        let p = SeriesLayout.point(at: 59, values, slots: 120, ceiling: nil, in: rect)
        let run = SeriesLayout.runs(values, slots: 120, ceiling: nil, in: rect).last?.last
        #expect(p == run)
        #expect(SeriesLayout.point(at: 3, [1, nil, 2, nil], slots: 4, ceiling: 1, in: rect) == nil)
    }

    @Test func barsKeepGaps() {
        let path = SeriesBars(values: [1, nil, nil, nil, 1], slots: 5, ceiling: 1, maxBars: 5).path(in: CGRect(x: 0, y: 0, width: 50, height: 10))
        // Two bars, no bar for the missing samples.
        #expect(path.boundingRect.width > 40)
        var rects = 0
        path.forEach { if case .closeSubpath = $0 { rects += 1 } }
        #expect(rects == 2)
    }
}

@MainActor
@Suite(.serialized) struct StyleDemandTests {
    /// Every metric a styled cell shows is read by the engine even when the older three-value
    /// setting does not name it.
    @Test func styledCellsAddTheirFeedsToTheMenuBarDemand() {
        let name = "sightglass.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        let settings = AppSettings(defaults: defaults)
        let styles = StyleSettings(defaults: defaults)
        StyleSettings.register(styles, for: settings)
        styles.combined = [.glyph, CellSpec(.battery, .segments), CellSpec(.disk, .ring)]
        settings.setEnabled(.cpu, true)
        styles.setItem(.cpu, CellSpec(.gpu, .ring))
        let feeds = ScreenDemand.styleFeeds(settings)
        #expect(feeds.isSuperset(of: [.battery, .diskSpace, .gpu, .cpu, .memory]))
        // Agents and AI usage come from the developer and AI stores, not an engine feed.
        for metric in ItemMetric.allCases where metric != .agents && metric != .aiUsage { #expect(!ScreenDemand.feeds(for: metric).isEmpty) }
        Look.current = .standard
    }
}

/// Recorded history laid out for the long ranges (DESIGN.md 7.1.1).
@Suite struct RecordedSeriesTests {
    func point(_ start: Double, width: Double, _ value: Double) -> SeriesPoint {
        SeriesPoint(start: Date(timeIntervalSince1970: start), width: width, average: value, minimum: value, maximum: value,
                    maximumAt: Date(timeIntervalSince1970: start), sampleCount: 1, coveredSeconds: width, estimated: false)
    }

    @Test func pointsLandInTheirBucketsAndGapsStayNil() {
        let interval = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 1_800)
        let out = RecordedSeries.bucket([point(0, width: 10, 1), point(25, width: 10, 3), point(1_790, width: 10, 5)], in: interval, slots: 180)
        #expect(out.count == 180)
        #expect(out[0] == 1)
        #expect(out[1] == nil)
        #expect(out[2] == 3 && out[3] == 3)
        #expect(out[179] == 5)
        #expect(out.compactMap { $0 }.count == 4)
    }

    @Test func widerPointsFillEveryBucketTheyCover() {
        let interval = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 180)
        let out = RecordedSeries.bucket([point(30, width: 30, 2)], in: interval, slots: 18)
        #expect(out[3...5].allSatisfy { $0 == 2 })
        #expect(out[2] == nil && out[6] == nil)
    }

    @Test func everyRangeHasItsSpanAndSlots() {
        #expect(GraphRange.allCases.map(\.label) == ["Live", "1 h", "6 h", "24 h", "7 d"])
        #expect(GraphRange.allCases.filter(\.isRecorded) == [.sixHours, .day, .week])
        let values: [Double?] = (0..<180).map { Double($0) }
        #expect(GraphRange.week.slice(values) == values)
    }
}
