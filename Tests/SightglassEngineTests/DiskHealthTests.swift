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

    static func healthy(_ model: String) -> DiskHealth {
        var raw = sg_nvme_health()
        raw.available_spare = 100
        raw.available_spare_threshold = 10
        return DiskHealth(model: model, raw: raw)
    }

    typealias Device = DiskHealthReader.Device

    @Test func everyInternalDriveIsReadNotOnlyTheFirst() {
        let drives = DiskHealthReader.drives(from: [
            Device(id: "1", productName: "Example SSD A", location: "Internal", interconnect: "Apple Fabric", smartCapable: true, hasMedia: true,
                   log: (0, Self.healthy("Example SSD A"))),
            Device(id: "2", productName: "Example SSD B", location: "Internal", interconnect: "PCI-Express", smartCapable: true, hasMedia: true,
                   log: (0, Self.healthy("Example SSD B"))),
        ])
        #expect(drives.map(\.name) == ["Example SSD A", "Example SSD B"])
        #expect(drives.allSatisfy { $0.health.value != nil })
    }

    @Test func aFailingDriveDoesNotHideTheOthers() {
        let drives = DiskHealthReader.drives(from: [
            Device(id: "1", productName: "Example SSD A", location: "Internal", interconnect: "Apple Fabric", smartCapable: true, hasMedia: true,
                   log: (-536870212, nil)),
            Device(id: "2", productName: "Example SSD B", location: "Internal", interconnect: "PCI-Express", smartCapable: true, hasMedia: true,
                   log: (0, Self.healthy("Example SSD B"))),
        ])
        #expect(drives.count == 2)
        #expect(drives[0].health.reason?.contains("could not be read (error 0xe00002bc)") == true)
        #expect(drives[1].health.value != nil)
    }

    @Test func externalDrivesShowWithTheirReasonOrHealth() {
        let drives = DiskHealthReader.drives(from: [
            Device(id: "9", productName: "Example USB Disk", location: "External", interconnect: "USB", smartCapable: false, hasMedia: true, log: nil),
            Device(id: "1", productName: "Example SSD", location: "Internal", interconnect: "Apple Fabric", smartCapable: true, hasMedia: true,
                   log: (0, Self.healthy("Example SSD"))),
            Device(id: "7", productName: "Example TB SSD", location: "External", interconnect: "Thunderbolt", smartCapable: true, hasMedia: true,
                   log: (0, Self.healthy("Example TB SSD"))),
        ])
        #expect(drives.map(\.name) == ["Example SSD", "Example USB Disk", "Example TB SSD"])
        #expect(drives[1].isInternal == false)
        #expect(drives[1].health.reason == "Connected over USB: macOS does not pass this drive's health log through to apps")
        #expect(drives[2].health.value != nil)
    }

    @Test func diskImagesAndEmptyCardReadersAreLeftOut() {
        let drives = DiskHealthReader.drives(from: [
            Device(id: "3", productName: "Disk Image", location: "External", interconnect: "Virtual Interface", smartCapable: false, hasMedia: true, log: nil),
            Device(id: "4", productName: "Built In SDXC Reader", location: "Internal", interconnect: "Secure Digital", smartCapable: false, hasMedia: false, log: nil),
        ])
        #expect(drives.isEmpty)
    }

    @Test func liveReadListsTheInternalDrive() {
        let drives = DiskHealthReader.readAll()
        #expect(drives.contains(where: \.isInternal) || drives.isEmpty)
        for d in drives { print("drive \(d.name) internal=\(d.isInternal): \(d.health.value != nil ? "read" : d.health.reason ?? "")") }
    }
}
