import Foundation
import Testing
@testable import SightglassUI

@Suite("Settings sync through a folder") @MainActor
struct SettingsSyncTests {
    private func setup(_ name: String) -> (UserDefaults, String, URL) {
        let domain = "sightglass.test.sync.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(domain, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (defaults, domain, folder)
    }

    @Test func offByDefault() {
        let (defaults, domain, _) = setup("off")
        let sync = SettingsSync(defaults: defaults, domainName: domain)
        #expect(!sync.isOn)
        #expect(sync.status == .off)
    }

    @Test func oneMacWritesTheOtherApplies() throws {
        let (a, domainA, folder) = setup("a")
        let (b, domainB, _) = setup("b")
        a.set("efficient", forKey: "performanceMode")
        a.set(["x": 1], forKey: "NSWindow Frame Settings")   // local: never synced
        let first = SettingsSync(defaults: a, domainName: domainA)
        first.turnOn(folder: folder)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(SettingsSync.fileName).path))
        if case .synced = first.status {} else { Issue.record("expected synced, got \(first.status)") }

        b.set("detailed", forKey: "performanceMode")
        let second = SettingsSync(defaults: b, domainName: domainB)
        second.turnOn(folder: folder)
        #expect(b.string(forKey: "performanceMode") == "efficient")
        #expect(b.object(forKey: "NSWindow Frame Settings") == nil)
        if case .appliedFromOtherMac = second.status {} else { Issue.record("expected applied, got \(second.status)") }
        first.turnOff(); second.turnOff()
    }

    @Test func aMacNeverAppliesItsOwnFile() {
        #expect(!SettingsSync.shouldApply(fileMachine: "m", mine: "m", incoming: ["k": 1], current: ["k": 2]))
        #expect(SettingsSync.shouldApply(fileMachine: "o", mine: "m", incoming: ["k": 1], current: ["k": 2]))
        #expect(!SettingsSync.shouldApply(fileMachine: "o", mine: "m", incoming: ["k": 1], current: ["k": 1]))
    }

    @Test func syncKeysStayLocal() {
        #expect(SettingsTransfer.isLocal("sync.folder"))
        #expect(SettingsTransfer.isLocal("sync.machine"))
    }
}
