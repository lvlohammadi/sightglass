import Foundation
import Testing
@testable import SightglassEngine

@Suite("Localization bundle")
struct LocalizationBundleTests {
    @Test func findsTheAppFromItsHelperTool() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-\(UUID().uuidString)/Example.app", isDirectory: true)
        let helpers = root.appendingPathComponent("Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let tool = helpers.appendingPathComponent("sightglass")
        FileManager.default.createFile(atPath: tool.path, contents: Data())
        let found = Bundle.appBundle(containing: helpers, executable: tool)
        #expect(found?.bundleURL.standardizedFileURL.path == root.standardizedFileURL.path)
        #expect(Bundle.appBundle(containing: root, executable: nil)?.bundleURL.lastPathComponent == "Example.app")
    }

    @Test func outsideAnAppThereIsNone() {
        let plain = URL(fileURLWithPath: "/usr/bin")
        #expect(Bundle.appBundle(containing: plain, executable: plain.appendingPathComponent("true")) == nil)
    }

    @Test func englishTextIsUnchanged() {
        #expect(String(localized: "Waiting for a second sample", bundle: .sightglass) == "Waiting for a second sample")
    }
}
