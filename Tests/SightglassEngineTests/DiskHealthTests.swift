import CSightglassPrivate
import Foundation
import Testing
@testable import SightglassEngine

@Suite("Disk health (NVMe SMART)")
struct DiskHealthTests {
    @Test func rawLogBecomesFigures() {
        var raw = sg_nvme_health()
        raw.temperature_kelvin = 310
        raw.available_spare = 100
        raw.available_spare_threshold = 99
        raw.percentage_used = 3
        raw.data_units_written = 1_000
        raw.power_on_hours = 1_234
        raw.critical_warning = 0
        let health = DiskHealth(model: "Example SSD", raw: raw)
        #expect(health.wearFraction == 0.03)
        #expect(health.spareFraction == 1)
        #expect(abs((health.temperatureCelsius ?? 0) - 36.85) < 0.001)
        #expect(health.bytesWritten == 512_000_000)
        #expect(health.powerOnHours == 1_234)
        #expect(health.isHealthy)
    }

    @Test func warningsAndMissingTemperature() {
        var raw = sg_nvme_health()
        raw.critical_warning = 0x01 | 0x08
        raw.available_spare = 5
        raw.available_spare_threshold = 10
        let health = DiskHealth(model: nil, raw: raw)
        #expect(health.temperatureCelsius == nil)
        #expect(health.criticalWarnings == ["Spare capacity is below the drive's threshold", "The drive is read-only"])
        #expect(!health.isHealthy)
    }

    @Test func liveReadIsMeasuredOrExplained() {
        let reading = DiskHealthReader.read()
        switch reading {
        case .measured(let h):
            #expect(h.spareFraction > 0)
            print("disk health on this Mac: wear \(h.wearFraction), spare \(h.spareFraction), \(h.powerOnHours) h, \(h.temperatureCelsius ?? -1) °C")
        case .unavailable(let reason):
            #expect(!reason.isEmpty)
            print("disk health on this Mac: unavailable: \(reason)")
        case .estimated: Issue.record("health is never estimated")
        }
    }
}
