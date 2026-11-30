import Foundation
@testable import SightglassCLI
@testable import SightglassEngine
import Testing

/// The command line's text and JSON, word for word, from a captured fixture (PRD 18.13). After
/// an intended change to the output: `SIGHTGLASS_WRITE_GOLDEN=1 swift test --filter GoldenOutputTests`,
/// then read the diff of `Tests/SightglassCLITests/Golden/` before committing it.
@Suite struct GoldenOutputTests {
    static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let fixture = here.appendingPathComponent("../SightglassEngineTests/Fixtures/replay/m3-pro.json").standardized
    static let golden = here.appendingPathComponent("Golden")

    func snapshot() throws -> Snapshot {
        try #require(try FixtureCodec.decode(Data(contentsOf: Self.fixture)).expected)
    }

    /// The version changes with every release; everything else must not.
    func stable(_ text: String) -> String { text.replacingOccurrences(of: SightglassVersion.current, with: "VERSION") }

    func check(_ name: String, _ output: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let url = Self.golden.appendingPathComponent(name)
        let text = stable(output).hasSuffix("\n") ? stable(output) : stable(output) + "\n"
        if ProcessInfo.processInfo.environment["SIGHTGLASS_WRITE_GOLDEN"] != nil {
            try FileManager.default.createDirectory(at: Self.golden, withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        let expected = try String(contentsOf: url, encoding: .utf8)
        #expect(text == expected, "\(name) differs from its golden file", sourceLocation: sourceLocation)
    }

    @Test func vitalsText() throws { try check("vitals.txt", VitalsText.render(try snapshot(), interval: 2)) }

    @Test func vitalsJSON() throws {
        let s = try snapshot()
        try check("vitals.json", try Commands.jsonText(s, source: "own-sample", sampledAt: s.timestamp))
    }

    @Test func topText() throws {
        let a = try #require(try snapshot().attribution)
        let (shown, other) = TopN.top(a.owners, count: 12)
        try check("top.txt", TopText.owners(shown, other: other, attribution: a))
    }

    @Test func topWorktreesText() throws {
        try check("top-worktrees.txt", TopText.worktrees(try #require(try snapshot().attribution)))
    }

    @Test func metricsText() throws { try check("metrics.txt", PrometheusText.render(try snapshot())) }
}
