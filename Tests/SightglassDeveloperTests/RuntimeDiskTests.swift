import Foundation
import SightglassEngine
import Testing
@testable import SightglassDeveloper

@Suite struct RuntimeDiskTests {
    static let sample = """
    {"LayersSize": 1000,
     "Images": [{"Containers": 1, "Size": 600, "SharedSize": 100}, {"Containers": 0, "Size": 300, "SharedSize": 0},
                {"Containers": 2, "Size": -1, "SharedSize": -1}],
     "Containers": [{"State": "running", "SizeRw": 50}, {"State": "exited", "SizeRw": 20}],
     "Volumes": [{"UsageData": {"RefCount": 1, "Size": 400}}, {"UsageData": {"RefCount": 0, "Size": 70}}, {"UsageData": {"RefCount": 0, "Size": -1}}],
     "BuildCache": [{"Size": 10, "InUse": true, "Shared": false}, {"Size": 30, "InUse": false, "Shared": false}, {"Size": 99, "InUse": false, "Shared": true}]}
    """

    @Test func formulasMatchDockerSystemDf() throws {
        let disk = RuntimeDisk(try JSONDecoder().decode(DockerSystemDF.self, from: Data(Self.sample.utf8)))
        // Images: 1000 − (600 − 100) for the used image; the −1 image is skipped.
        #expect(disk.images.size == .measured(1000) && disk.images.reclaimable == .measured(500))
        #expect(disk.images.count == 3 && disk.images.active == 2)
        #expect(disk.containers.size == .measured(70) && disk.containers.reclaimable == .measured(20))
        // One volume has no computed size: the totals are estimates, never a silent zero.
        #expect(disk.volumes.size == .estimated(470) && disk.volumes.reclaimable == .estimated(70))
        #expect(disk.buildCache.size == .measured(40) && disk.buildCache.reclaimable == .measured(30))
        #expect(disk.reclaimable == .estimated(620))
    }

    @Test func runtimeTotalsWinWhenPresent() throws {
        let json = #"{"LayersSize": 1000, "Images": [], "ImageUsage": {"ActiveCount": 3, "TotalCount": 5, "TotalSize": 2000, "Reclaimable": 700}}"#
        let disk = RuntimeDisk(try JSONDecoder().decode(DockerSystemDF.self, from: Data(json.utf8)))
        #expect(disk.images.size == .measured(2000) && disk.images.reclaimable == .measured(700))
        #expect(disk.images.count == 5 && disk.images.active == 3)
    }

    @Test func missingFieldsAreUnavailableNotZero() throws {
        let disk = RuntimeDisk(try JSONDecoder().decode(DockerSystemDF.self, from: Data(#"{"Volumes":[{"UsageData":{"RefCount":0,"Size":-1}}]}"#.utf8)))
        #expect(disk.images.size.reason != nil && disk.volumes.size.reason != nil)
        #expect(!disk.reclaimable.isAvailable)
    }

    @Test func logLinesFromBothStreamFormats() {
        func frame(_ stream: UInt8, _ text: String) -> Data {
            let b = Array(text.utf8)
            return Data([stream, 0, 0, 0, UInt8(b.count >> 24 & 0xff), UInt8(b.count >> 16 & 0xff), UInt8(b.count >> 8 & 0xff), UInt8(b.count & 0xff)] + b)
        }
        let framed = frame(1, "one\ntwo\n") + frame(2, "err\n")
        #expect(ContainerLogs.lines(from: framed) == ["one", "two", "err"])
        #expect(ContainerLogs.lines(from: Data("a\nb\nc\n".utf8), maxLines: 2) == ["b", "c"])
        #expect(ContainerLogs.lines(from: Data(String(repeating: "x", count: 900).utf8), maxLineLength: 10) == ["xxxxxxxxxx"])
    }

    @Test func clientCallsTheRightEndpointsOnAMock() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { _, path in
            path == "/system/df" ? .json(Self.sample) : .init(pieces: [.init(bytes: Data("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nhi\nx".utf8))])
        }
        defer { server.stop() }
        let client = DockerClient(socketPath: server.path)
        #expect(try client.diskUsage().buildCache.reclaimable == .measured(30))
        #expect(try client.logTail("abc", tail: 50) == ["hi", "x"])
        #expect(server.requests == ["GET /system/df", "GET /containers/abc/logs?stdout=1&stderr=1&tail=50"])
    }
}

@Suite(.tags(.live), .enabled(if: liveEnabled, "set SIGHTGLASS_LIVE=1 to read this Mac"))
struct LiveRuntimeDiskTests {
    @Test func againstDockerSystemDf() throws {
        let endpoint = try #require(ContainerRuntimeLocator().locate().first { $0.kind == .dockerDesktop })
        let mine = try DockerClient(socketPath: endpoint.socketPath, timeout: .seconds(60)).diskUsage()
        let out = try sh("/usr/local/bin/docker", ["system", "df", "--format", "{{.Type}}|{{.TotalCount}}|{{.Active}}|{{.Size}}|{{.Reclaimable}}"])
        for line in out.split(separator: "\n") {
            let f = line.split(separator: "|").map(String.init)
            guard f.count == 5, let c = mine.categories.first(where: { $0.name.lowercased() == f[0].lowercased() }) else { Issue.record("unknown row \(line)"); continue }
            // docker system df prints four significant digits (go-units HumanSizeWithPrecision 4).
            func human(_ v: UInt64) -> String { DockerStatsFormat.format(Double(v), base: 1000, units: ["B", "kB", "MB", "GB", "TB"], precision: 4) }
            let size = c.size.value.map(human) ?? "—"
            let free = c.reclaimable.value.map(human) ?? "—"
            print("DF \(f[0]): docker \(f[1]) \(f[2]) \(f[3]) \(f[4]) | sightglass \(c.count) \(c.active) \(size) \(free)")
            #expect(String(c.count) == f[1] && String(c.active) == f[2])
            #expect(size == f[3])
            #expect(f[4].hasPrefix(free))
        }
    }
}
