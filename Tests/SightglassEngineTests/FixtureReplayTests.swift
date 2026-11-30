import Foundation
@testable import SightglassEngine
import Testing

/// Replays every captured fixture (`sightglass capture`, PRD 9) through the sampler and checks
/// the engine still computes what it computed when the fixture was captured, and that the
/// figures add up. A fixture from another chip family is added the same way.
@Suite struct FixtureReplayTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/replay")

    static var files: [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path } ?? []
    }

    @Test func thereIsAtLeastOneFixture() { #expect(!Self.files.isEmpty) }

    @Test(arguments: FixtureReplayTests.files)
    func replayGivesTheCapturedResult(_ file: URL) async throws {
        let fixture = try FixtureCodec.decode(Data(contentsOf: file))
        #expect(fixture.version == Fixture.currentVersion)
        let expected = try #require(fixture.expected)
        let replayed = try #require(await FixtureReplay.snapshot(fixture))
        #expect(replayed.cpu == expected.cpu)
        #expect(replayed.memory == expected.memory)
        #expect(replayed.network.downBytesPerSecond == expected.network.downBytesPerSecond)
        #expect(replayed.network.upBytesPerSecond == expected.network.upBytesPerSecond)
        let a = try #require(replayed.attribution), b = try #require(expected.attribution)
        #expect(a.owners.map(\.id) == b.owners.map(\.id))
        #expect(a.owners.map(\.cpu) == b.owners.map(\.cpu))
        #expect(a.remainder == b.remainder)
    }

    @Test(arguments: FixtureReplayTests.files)
    func ownersAndRemainderAddUpToTheMachine(_ file: URL) async throws {
        let fixture = try FixtureCodec.decode(Data(contentsOf: file))
        let s = try #require(await FixtureReplay.snapshot(fixture))
        let a = try #require(s.attribution)
        let busy = try #require(a.busyCores.value)
        let rows = a.owners.compactMap(\.cpu.value).reduce(0, +)
        let rest = a.remainder?.cpu.value ?? 0
        #expect(abs(rows + rest - busy) <= max(0.05, busy * 0.02), "rows \(rows) + remainder \(rest) against busy cores \(busy)")
        // Nothing in a fixture may name a person, a project or a folder.
        for p in fixture.reads.flatMap(\.processes.processes) {
            #expect(p.arguments == nil)
            #expect(p.name.hasPrefix("c") && Int(p.name.dropFirst()) != nil, "\(p.name) is not anonymized")
        }
    }
}
