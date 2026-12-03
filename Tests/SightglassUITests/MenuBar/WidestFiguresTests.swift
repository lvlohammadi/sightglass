import AppKit
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// A menu bar figure never passes the width its cell is measured with (DESIGN.md 6): a rate
/// keeps three digits in every unit, free space keeps "99.9 TB" as its widest form, and an
/// estimated GPU share at 100% is measured too.
@MainActor
@Suite struct WidestFiguresTests {
    func rate(_ bytesPerSecond: Double) -> String {
        let figure = StatusContentBuilder.menuRate(bytesPerSecond)
        return "\(figure.value) \(figure.unit)"
    }

    func disk(_ bytes: UInt64) -> String {
        let figure = StatusContentBuilder.menuDisk(bytes)
        return "\(figure.value) \(figure.unit)"
    }

    @Test func aRateKeepsThreeDigitsInEveryUnit() {
        #expect(rate(0) == "0 KB/s")
        #expect(rate(512) == "1 KB/s")
        #expect(rate(340_000) == "340 KB/s")
        #expect(rate(999_400) == "999 KB/s")
        // "1000 KB/s" would be one digit wider than the cell.
        #expect(rate(999_600) == "1.0 MB/s")
        #expect(rate(4_204_019) == "4.2 MB/s")
        #expect(rate(999.4e6) == "999 MB/s")
        #expect(rate(999.6e6) == "1.0 GB/s")
        #expect(rate(1.2e9) == "1.2 GB/s")
        #expect(rate(12.34e9) == "12.3 GB/s")
        #expect(StatusContentBuilder.menuRate(.infinity).value == "—")
        #expect(StatusContentBuilder.menuRate(.nan).value == "—")
    }

    /// An estimated rate at every magnitude fits the cell in every style that draws it.
    @Test func anEstimatedRateFitsAtEveryMagnitude() {
        for rate in [0.0, 512.0, 340_000, 999_600, 4_204_019, 99_960_000, 999_400_000, 999_600_000, 1.2e9, 12.34e9, 240e9] {
            var s = Fixtures.typical()
            s.network.downBytesPerSecond = .estimated(rate)
            s.network.upBytesPerSecond = .estimated(rate)
            for spec in [CellSpec(.download, .value), CellSpec(.upload, .value), CellSpec(.download, .graph), CellSpec(.network, .split),
                         CellSpec(.network, .graph)] {
                let cell = StatusContentBuilder.cell(spec, s, history: Options.history())
                #expect(!cell.unit.isEmpty, "rate \(rate)")
                #expect(StatusItemMetrics.drawnWidth(cell, spec: spec, coreCount: 11)
                        <= StatusItemMetrics.cellWidth(spec, label: spec.metric.label, coreCount: 11) + 0.01,
                        "rate \(rate) drew \(cell.value) \(cell.unit)")
            }
        }
    }

    @Test func freeSpaceKeepsItsWidestForm() {
        #expect(disk(68_000_000_000) == "68 GB")
        #expect(disk(999_400_000_000) == "999 GB")
        #expect(disk(999_600_000_000) == "1.0 TB")
        #expect(disk(12_340_000_000_000) == "12.3 TB")
        #expect(disk(99_940_000_000_000) == "99.9 TB")
        // "100.0 TB" would be one digit wider than the cell.
        #expect(disk(99_960_000_000_000) == "100 TB")
        #expect(disk(256_000_000_000_000) == "256 TB")
    }

    /// Free space from a few gigabytes to hundreds of terabytes fits the cell in every style.
    @Test func freeSpaceFitsAtEveryMagnitude() {
        for free: UInt64 in [0, 68_000_000_000, 999_600_000_000, 12_340_000_000_000, 99_940_000_000_000, 99_960_000_000_000, 256_000_000_000_000] {
            var s = Fixtures.typical()
            s.disk.volumes = [VolumeSpace(name: "Macintosh HD", mountPoint: "/", totalBytes: 512_000_000_000_000,
                                          availableBytes: free, purgeableBytes: .measured(0), isBoot: true)]
            for style in ItemMetric.disk.styles {
                let spec = CellSpec(.disk, style)
                let cell = StatusContentBuilder.cell(spec, s, history: Options.history())
                #expect(StatusItemMetrics.drawnWidth(cell, spec: spec, coreCount: 11)
                        <= StatusItemMetrics.cellWidth(spec, label: spec.metric.label, coreCount: 11) + 0.01,
                        "\(free) bytes free drew \(cell.value) \(cell.unit) as \(style)")
            }
        }
    }

    /// GPU use is an estimate on a chip that is not verified; at full load it draws "≈100%".
    @Test func anEstimatedGPUShareAtFullLoadFits() {
        var s = Fixtures.typical()
        s.gpu.utilization = .estimated(1)
        for style in ItemMetric.gpu.styles {
            let spec = CellSpec(.gpu, style)
            let cell = StatusContentBuilder.cell(spec, s, history: Options.history())
            if spec.drawsText { #expect(cell.value == "≈100%") }
            #expect(StatusItemMetrics.drawnWidth(cell, spec: spec, coreCount: 11)
                    <= StatusItemMetrics.cellWidth(spec, label: spec.metric.label, coreCount: 11) + 0.01, "\(style)")
        }
    }
}
