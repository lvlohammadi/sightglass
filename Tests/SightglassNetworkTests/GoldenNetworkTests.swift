import Foundation
import SightglassEngine
import Testing
@testable import SightglassNetwork

/// `sightglass net` text, word for word, from the fixed demo data set. After an intended change:
/// `SIGHTGLASS_WRITE_GOLDEN=1 swift test --filter GoldenNetworkTests`, then read the diff.
@Suite struct GoldenNetworkTests {
    static let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Golden")
    let now = Date(timeIntervalSince1970: 1_796_000_000)

    func check(_ name: String, _ output: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let url = Self.golden.appendingPathComponent(name)
        if ProcessInfo.processInfo.environment["SIGHTGLASS_WRITE_GOLDEN"] == "1" { try output.write(to: url, atomically: true, encoding: .utf8) }
        let expected = try String(contentsOf: url, encoding: .utf8)
        #expect(output == expected, "\(name) differs from its golden file", sourceLocation: sourceLocation)
    }

    @Test func overview() throws {
        let sample = NetworkDemoData.sample(now: now)
        try check("net.txt", NetworkText.overview(sample, link: NetworkDemoData.link(), tunnel: .unavailable("No tunnel interface is up"), count: 15))
    }

    @Test func apps() throws { try check("net-apps.txt", NetworkText.apps(NetworkDemoData.sample(now: now), count: 15)) }

    @Test func sites() throws { try check("net-sites.txt", NetworkText.sites(NetworkDemoData.sample(now: now), count: 15)) }

    @Test func offline() throws {
        try check("net-offline.txt", NetworkText.overview(NetworkDemoData.sample(.wifiOff, now: now), link: NetworkDemoData.link(.wifiOff),
                                                          tunnel: .unavailable("No tunnel interface is up"), count: 15))
    }
}
