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

/// Two Macs simulated as two settings domains, each with its own sync instance and machine id,
/// sharing one folder, as a sync service would make them.
@Suite("Settings sync between two Macs") @MainActor
struct SettingsSyncTwoMacTests {
    struct Mac {
        let defaults: UserDefaults
        let domain: String
        let sync: SettingsSync
    }

    static func mac(_ name: String) -> Mac {
        let domain = "sightglass.test.twomac.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        return Mac(defaults: defaults, domain: domain, sync: SettingsSync(defaults: defaults, domainName: domain))
    }

    static func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aChangeOnOneMacReachesTheOther() {
        let folder = Self.folder()
        let a = Self.mac("a"), b = Self.mac("b")
        a.defaults.set("efficient", forKey: "performanceMode")
        a.sync.turnOn(folder: folder)
        b.sync.turnOn(folder: folder)
        #expect(b.defaults.string(forKey: "performanceMode") == "efficient")

        // B changes a setting; A picks it up when the folder changes.
        b.defaults.set("detailed", forKey: "performanceMode")
        b.sync.write()
        a.sync.readFromFolder()
        #expect(a.defaults.string(forKey: "performanceMode") == "detailed")
        if case .appliedFromOtherMac = a.sync.status {} else { Issue.record("A: \(a.sync.status)") }
        // Applying does not echo: A has nothing new to write.
        let before = try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.fileName))
        a.sync.write()
        #expect((try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.fileName))) == before)
        a.sync.turnOff(); b.sync.turnOff()
    }

    @Test func theLastOneWrittenWins() {
        let folder = Self.folder()
        let a = Self.mac("a"), b = Self.mac("b")
        a.sync.turnOn(folder: folder)
        b.sync.turnOn(folder: folder)
        // Both change the same setting before either has read the other's file.
        a.defaults.set("balanced", forKey: "performanceMode")
        b.defaults.set("detailed", forKey: "performanceMode")
        a.sync.write(now: Date(timeIntervalSince1970: 1_000))
        b.sync.write(now: Date(timeIntervalSince1970: 2_000))
        a.sync.readFromFolder()
        b.sync.readFromFolder()
        #expect(a.defaults.string(forKey: "performanceMode") == "detailed")
        #expect(b.defaults.string(forKey: "performanceMode") == "detailed")
        a.sync.turnOff(); b.sync.turnOff()
    }

    @Test func turningOnAgainRewritesThisMacsOwnFile() throws {
        let folder = Self.folder()
        let a = Self.mac("a")
        a.defaults.set("balanced", forKey: "performanceMode")
        a.sync.turnOn(folder: folder)
        a.sync.turnOff()
        a.defaults.set("detailed", forKey: "performanceMode")
        let again = SettingsSync(defaults: a.defaults, domainName: a.domain)
        again.turnOn(folder: folder)
        let data = try Data(contentsOf: folder.appendingPathComponent(SettingsSync.fileName))
        let file = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect((file["settings"] as? [String: Any])?["performanceMode"] as? String == "detailed")
        again.turnOff()
    }

    @Test func aMissingFolderFailsWithAReason() {
        let a = Self.mac("a")
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
        a.sync.turnOn(folder: gone)
        guard case .failed(let reason) = a.sync.status else { Issue.record("expected failed, got \(a.sync.status)"); return }
        #expect(reason.contains("missing") || reason.contains("cannot be read"))
        #expect(!FileManager.default.fileExists(atPath: gone.path))
        a.sync.turnOff()
    }

    @Test func aCorruptFileChangesNothingAndIsReadAgainLater() throws {
        let folder = Self.folder()
        let a = Self.mac("a"), b = Self.mac("b")
        b.defaults.set("balanced", forKey: "performanceMode")
        let file = folder.appendingPathComponent(SettingsSync.fileName)
        try Data("<?xml version=\"1.0\"?><plist><dict><key>half".utf8).write(to: file)
        b.sync.turnOn(folder: folder)
        #expect(b.defaults.string(forKey: "performanceMode") == "balanced")
        if case .failed = b.sync.status {} else { Issue.record("expected failed, got \(b.sync.status)") }
        // The sync service finishes copying A's file: B applies it on the next read.
        a.defaults.set("detailed", forKey: "performanceMode")
        a.sync.turnOn(folder: Self.folder())
        let good = try PropertyListSerialization.data(fromPropertyList: a.sync.fileContents(), format: .xml, options: 0)
        try good.write(to: file)
        b.sync.readFromFolder()
        #expect(b.defaults.string(forKey: "performanceMode") == "detailed")
        a.sync.turnOff(); b.sync.turnOff()
    }

    @Test func aNewerFormatIsNeitherAppliedNorOverwritten() throws {
        let folder = Self.folder()
        let b = Self.mac("b")
        b.defaults.set("balanced", forKey: "performanceMode")
        let file = folder.appendingPathComponent(SettingsSync.fileName)
        let newer: [String: Any] = ["format": SettingsTransfer.marker, "version": SettingsTransfer.formatVersion + 1,
                                    "machine": "other", "settings": ["performanceMode": "detailed"]]
        try PropertyListSerialization.data(fromPropertyList: newer, format: .xml, options: 0).write(to: file)
        b.sync.turnOn(folder: folder)
        #expect(b.defaults.string(forKey: "performanceMode") == "balanced")
        b.defaults.set("efficient", forKey: "performanceMode")
        b.sync.write()
        #expect(SettingsSync.formatVersion(at: file) == SettingsTransfer.formatVersion + 1)
        guard case .failed(let reason) = b.sync.status else { Issue.record("expected failed, got \(b.sync.status)"); return }
        #expect(reason.contains("newer"))
        b.sync.turnOff()
    }
}
