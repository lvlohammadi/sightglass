import Foundation
import Testing
@testable import SightglassUI

@Suite struct ScanFoldersTests {
    private func scratch() throws -> UserDefaults {
        let name = "sightglass.test.scan-folders-\(UUID().uuidString)"
        let defaults = try #require(TestDefaults.suite(name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsToTheDeveloperFolder() throws {
        let defaults = try scratch()
        #expect(ScanFolders.stored(defaults) == ["~/Developer"])
        #expect(ScanFolders.paths(defaults) == [NSHomeDirectory() + "/Developer"])
    }

    @Test func addRemoveAndReset() throws {
        let defaults = try scratch()
        ScanFolders.add(NSHomeDirectory() + "/Projects/", to: defaults)
        ScanFolders.add("/Volumes/Work/src", to: defaults)
        ScanFolders.add(NSHomeDirectory() + "/Developer", to: defaults)
        #expect(ScanFolders.stored(defaults) == ["~/Developer", "~/Projects", "/Volumes/Work/src"])
        ScanFolders.remove("~/Developer", from: defaults)
        ScanFolders.remove(NSHomeDirectory() + "/Projects", from: defaults)
        #expect(ScanFolders.paths(defaults) == ["/Volumes/Work/src"])
        ScanFolders.remove("/Volumes/Work/src", from: defaults)
        #expect(ScanFolders.stored(defaults).isEmpty)
        ScanFolders.reset(defaults)
        #expect(ScanFolders.stored(defaults) == ["~/Developer"])
    }

    @Test func homeIsWrittenAsTilde() {
        #expect(ScanFolders.abbreviate("/Users/me/code", home: "/Users/me") == "~/code")
        #expect(ScanFolders.abbreviate("/Users/me", home: "/Users/me") == "~")
        #expect(ScanFolders.abbreviate("/Users/meow/code", home: "/Users/me") == "/Users/meow/code")
        #expect(ScanFolders.expand("~/code", home: "/Users/you") == "/Users/you/code")
        #expect(ScanFolders.expand("~", home: "/Users/you") == "/Users/you")
    }

    @Test func travelsWithTheSettingsFile() throws {
        let domain: [String: Any] = [ScanFolders.key: ["~/Developer", "~/Projects"], "NSWindow Frame main": "0 0 10 10"]
        let file = SettingsTransfer.export(domain)
        let imported = try SettingsTransfer.settings(from: file)
        #expect(imported[ScanFolders.key] as? [String] == ["~/Developer", "~/Projects"])
        #expect(imported["NSWindow Frame main"] == nil)
    }
}
