import Darwin
import Foundation
import SightglassEngine
import Testing
@testable import SightglassDeveloper

@Suite struct DockerParsingTests {
    @Test func containerListCoversEveryState() throws {
        let list = try Fixture.decode([DockerContainerSummary].self, "containers-list.json")
        #expect(list.map(\.state) == ["running", "exited", "paused", "restarting", "created"])
        #expect(list[4].names == nil && list[4].ports == nil)

        let ports = ContainerSampler.ports(list[0].ports)
        #expect(ports.map(\.dockerText) == ["0.0.0.0:6390->6379/tcp", "[::]:6390->6379/tcp"])
        // An exposed but unpublished port is not a published port.
        #expect(ContainerSampler.ports(list[1].ports).map(\.dockerText) == ["127.0.0.1:8100->8100/tcp", "0.0.0.0:443->443/udp"])

        let compose = try #require(ContainerSampler.compose(list[0].labels ?? [:]))
        #expect(compose.project == "shop" && compose.service == "redis")
        #expect(compose.workingDirectory == "/Users/dev/projects/shop")
        #expect(compose.configFiles == ["/Users/dev/projects/shop/compose.yml", "/Users/dev/projects/shop/compose.dev.yml"])
        #expect(ContainerSampler.compose(list[1].labels ?? [:]) == nil)
        #expect(ContainerSampler.hostPath("/host_mnt/Users/dev/x") == "/Users/dev/x")
    }

    @Test func cgroupV2OneShotNeedsASecondSample() throws {
        let first = try Fixture.decode(DockerStats.self, "stats-cgroup2-oneshot.json")
        let next = try Fixture.decode(DockerStats.self, "stats-cgroup2-oneshot-next.json")
        // One-shot leaves precpu empty: CPU from one sample alone is unknown, not zero.
        #expect(ContainerStatsCalculator.cpuPercent(previous: first.precpuStats, current: first.cpuStats).reason == "Needs a second sample")
        // Δcpu 20 000 000 ns over Δsystem 2 000 000 000 ns × 2 CPUs × 100 = 2%.
        let cpu = try #require(ContainerStatsCalculator.cpuPercent(previous: first.cpuStats, current: next.cpuStats).value)
        #expect(abs(cpu - 2.0) < 1e-9)
        // usage 46 432 256 − inactive_file 30 785 536.
        #expect(ContainerStatsCalculator.memoryUsed(first.memoryStats) == .measured(15_646_720))
        #expect(ContainerStatsCalculator.memoryLimit(first.memoryStats) == .measured(4_107_407_360))
        let percent = try #require(ContainerStatsCalculator.memoryPercent(first.memoryStats).value)
        #expect(abs(percent - 15_646_720.0 / 4_107_407_360.0 * 100) < 1e-12)
        let net = ContainerStatsCalculator.network(first.networks)
        #expect(net.received == .measured(1706) && net.sent == .measured(126))
        let block = ContainerStatsCalculator.blockIO(first.blkioStats)
        #expect(block.read == .measured(53_170_176) && block.written == .measured(1_175_552))
        #expect(first.pidsStats?.current == 6 && first.pidsStats?.limit == UInt64.max)
    }

    @Test func cgroupV1UsesTotalInactiveFileAndPerCPUCount() throws {
        let s = try Fixture.decode(DockerStats.self, "stats-cgroup1-full.json")
        // online_cpus absent: the length of percpu_usage (4) is used. 0.5e9 / 4e9 × 4 × 100 = 50%.
        let cpu = try #require(ContainerStatsCalculator.cpuPercent(previous: s.precpuStats, current: s.cpuStats).value)
        #expect(abs(cpu - 50) < 1e-9)
        // total_inactive_file (20 MiB) wins over inactive_file on cgroup v1: 100 MiB − 20 MiB.
        #expect(ContainerStatsCalculator.memoryUsed(s.memoryStats) == .measured(83_886_080))
        #expect(ContainerStatsCalculator.memoryPercent(s.memoryStats) == .measured(15.625))
        // The huge hierarchical limit still decodes.
        #expect(s.memoryStats?.stats?["hierarchical_memory_limit"] == 9_223_372_036_854_771_712)
        let net = ContainerStatsCalculator.network(s.networks)
        #expect(net.received == .measured(1500) && net.sent == .measured(2250))
        // "Read"/"Write" count, case-insensitively; "Sync", "Async" and "Total" do not.
        let block = ContainerStatsCalculator.blockIO(s.blkioStats)
        #expect(block.read == .measured(5096) && block.written == .measured(8192))
    }

    @Test func restartingContainerHasNoSample() throws {
        let s = try Fixture.decode(DockerStats.self, "stats-restarting.json")
        #expect(s.read?.hasPrefix("0001-") == true)
        #expect(!ContainerStatsCalculator.cpuPercent(previous: s.precpuStats, current: s.cpuStats).isAvailable)
        #expect(!ContainerStatsCalculator.memoryUsed(s.memoryStats).isAvailable)
        #expect(!ContainerStatsCalculator.memoryPercent(s.memoryStats).isAvailable)
        #expect(ContainerStatsCalculator.network(s.networks).received.reason != nil)
        #expect(s.pidsStats?.current == nil)
    }

    @Test func cpuEdgeCasesFollowDockerStats() {
        func stats(_ total: UInt64, _ system: UInt64, online: UInt32? = 2) -> DockerStats.CPUStats {
            .init(cpuUsage: .init(totalUsage: total), systemCPUUsage: system, onlineCPUs: online)
        }
        // A paused container: system time moves, container time does not → 0, as docker stats prints.
        #expect(ContainerStatsCalculator.cpuPercent(previous: stats(100, 1_000), current: stats(100, 2_000)) == .measured(0))
        // Counters reset (container restarted between samples).
        #expect(ContainerStatsCalculator.cpuPercent(previous: stats(500, 1_000), current: stats(100, 2_000)).reason != nil)
        // The same sample twice.
        #expect(ContainerStatsCalculator.cpuPercent(previous: stats(100, 1_000), current: stats(100, 1_000)).reason != nil)
        // No CPU count at all.
        #expect(ContainerStatsCalculator.cpuPercent(previous: stats(0, 1_000, online: nil), current: stats(10, 2_000, online: nil)).reason != nil)
        // Missing fields.
        #expect(ContainerStatsCalculator.cpuPercent(previous: nil, current: nil).reason != nil)
        #expect(ContainerStatsCalculator.memoryUsed(DockerStats.MemoryStats(usage: 100, limit: nil, stats: ["inactive_file": 500])) == .measured(100))
        #expect(ContainerStatsCalculator.blockIO(nil).read == .measured(0))
    }

    @Test func inspectGivesLimitsHealthAndRestarts() throws {
        let running = try Fixture.decode(DockerContainerInspect.self, "inspect-running.json")
        #expect(running.restartCount == 2 && running.state?.health?.status == "healthy")
        #expect(running.hostConfig?.memory == 536_870_912 && running.hostConfig?.nanoCpus == 1_500_000_000)
        let exited = try Fixture.decode(DockerContainerInspect.self, "inspect-exited.json")
        #expect(exited.state?.oomKilled == true && exited.state?.exitCode == 137)
        #expect(exited.hostConfig?.cpuQuota == 50_000 && exited.hostConfig?.pidsLimit == 256)
    }

    @Test func formattingMatchesDockerStats() {
        typealias F = DockerStatsFormat
        // Strings printed by `docker stats` on this Mac for the values below.
        #expect(F.binary(20_291_584) == "19.35MiB")
        #expect(F.binary(4_107_407_360) == "3.825GiB")
        #expect(F.binary(512) == "512B")
        #expect(F.decimal(1_706) == "1.71kB")
        #expect(F.decimal(126) == "126B")
        #expect(F.decimal(53_170_176) == "53.2MB")
        #expect(F.decimal(0) == "0B")
        #expect(F.percent(0.4940) == "0.49%")
    }
}

@Suite struct SocketClientTests {
    @Test func contentLengthResponse() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { _, _ in .json(#"{"ok":true}"#) }
        defer { server.stop() }
        let r = try UnixSocketHTTPClient(socketPath: server.path).request("GET", "/_ping")
        #expect(r.status == 200 && r.body == Data(#"{"ok":true}"#.utf8) && r.headers["content-type"] == "application/json")
        #expect(server.requests == ["GET /_ping"])
    }

    @Test func chunkedResponseSplitAcrossWrites() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { _, _ in .chunked(["[{\"Id\":", "\"abc\"", "}]"]) }
        defer { server.stop() }
        let client = DockerClient(http: UnixSocketHTTPClient(socketPath: server.path))
        let list = try client.containers()
        #expect(list.map(\.id) == ["abc"])
    }

    @Test func chunkParserHandlesExtensionsTrailersAndPartialInput() throws {
        let body = Data("4;ext=1\r\nWiki\r\n5\r\npedia\r\n0\r\nX-Trailer: y\r\n\r\n".utf8)
        #expect(try HTTPResponseParser.dechunk(body) == Data("Wikipedia".utf8))
        #expect(try HTTPResponseParser.dechunk(body.prefix(12)) == nil)
        #expect(throws: SocketHTTPError.self) { try HTTPResponseParser.dechunk(Data("zz\r\n".utf8)) }
    }

    @Test func slowServerTimesOut() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { _, _ in
            .init(pieces: [.init(bytes: Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}".utf8), delay: 2)])
        }
        defer { server.stop() }
        let start = ContinuousClock.now
        #expect(throws: SocketHTTPError.self) {
            try UnixSocketHTTPClient(socketPath: server.path, timeout: .milliseconds(300)).request("GET", "/containers/json")
        }
        #expect(ContinuousClock.now - start < .seconds(1.5))
    }

    @Test func connectionClosedBeforeTheBodyEnds() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { _, _ in
            .init(pieces: [.init(bytes: Data("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n{\"half".utf8))])
        }
        defer { server.stop() }
        #expect(throws: SocketHTTPError.closedEarly) {
            try UnixSocketHTTPClient(socketPath: server.path).request("GET", "/x")
        }
        let dropped = try MockSocketServer(path: tmp.path + "/e.sock") { _, _ in .init(pieces: [], dropConnection: true) }
        defer { dropped.stop() }
        #expect(throws: SocketHTTPError.self) { try UnixSocketHTTPClient(socketPath: dropped.path).request("GET", "/x") }
    }

    @Test func socketThatDisappears() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let path = tmp.path + "/d.sock"
        let server = try MockSocketServer(path: path) { _, _ in .json("[]") }
        #expect(try DockerClient(socketPath: path).containers().isEmpty)
        server.stop()
        #expect(throws: SocketHTTPError.socketMissing(path)) { try UnixSocketHTTPClient(socketPath: path).request("GET", "/_ping") }
        // A leftover socket file with nobody listening.
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: Array(path.utf8)); raw[path.utf8.count] = 0 }
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        close(fd)
        #expect(throws: SocketHTTPError.self) { try UnixSocketHTTPClient(socketPath: path).request("GET", "/_ping") }
        // A sampler on a dead runtime reports the reason instead of throwing.
        let state = ContainerSampler().sample(ContainerRuntimeEndpoint(kind: .dockerDesktop, socketPath: path, resolvedPath: path))
        #expect(state.error != nil && state.containers.isEmpty)
    }

    @Test func errorStatusCarriesTheRuntimeMessage() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { _, _ in .json(#"{"message":"No such container: x"}"#, status: 404) }
        defer { server.stop() }
        #expect(throws: DockerAPIError(status: 404, message: "No such container: x")) {
            try DockerClient(socketPath: server.path).inspect("x")
        }
    }

    @Test func actionsSendTheRightRequestsToAMockOnly() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { method, path in
            path.hasSuffix("/stop") ? .init(pieces: [.init(bytes: Data("HTTP/1.1 304 Not Modified\r\n\r\n".utf8))])
                : .init(pieces: [.init(bytes: Data("HTTP/1.1 204 No Content\r\n\r\n".utf8))])
        }
        defer { server.stop() }
        let client = DockerClient(socketPath: server.path)
        try client.start("abc")
        try client.stop("abc", timeoutSeconds: 5)
        try client.restart("name with space")
        #expect(server.requests == ["POST /containers/abc/start", "POST /containers/abc/stop?t=5",
                                    "POST /containers/name%20with%20space/restart"])
    }

    @Test func samplerEndToEndAgainstAMockRuntime() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let list = try Fixture.data("containers-list.json")
        let firstStats = try Fixture.data("stats-cgroup2-oneshot.json")
        let nextStats = try Fixture.data("stats-cgroup2-oneshot-next.json")
        let restarting = try Fixture.data("stats-restarting.json")
        let inspect = try Fixture.data("inspect-running.json")
        let exited = try Fixture.data("inspect-exited.json")
        let calls = CallCounter()
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { _, path in
            if path.hasPrefix("/containers/json") { return .json(list) }
            if path.hasPrefix("/containers/a1b2") && path.contains("/stats") {
                return .json(calls.next("stats-a") == 1 ? firstStats : nextStats)
            }
            if path.contains("/stats") && path.hasPrefix("/containers/d4e5") { return .json(restarting) }
            if path.contains("/stats") { return .json(#"{"read":"2026-11-28T20:57:55Z","cpu_stats":{"cpu_usage":{"total_usage":5},"system_cpu_usage":10,"online_cpus":1}}"#) }
            if path.hasPrefix("/containers/b2c3") { return .json(exited) }
            if path.hasSuffix("/json") && path.hasPrefix("/containers/") { return .json(inspect) }
            if path == "/version" { return .json(#"{"Version":"29.7.2","ApiVersion":"1.55","Platform":{"Name":"Docker Desktop 4.90.0"}}"#) }
            if path == "/info" { return .json(#"{"NCPU":2,"MemTotal":4107407360}"#) }
            return .json("{}", status: 404)
        }
        defer { server.stop() }
        let endpoint = ContainerRuntimeEndpoint(kind: .dockerDesktop, socketPath: server.path, resolvedPath: server.path)
        let sampler = ContainerSampler()
        let first = sampler.sample(endpoint)
        #expect(first.error == nil && first.version == "29.7.2" && first.machineCPUs == 2)
        #expect(first.containers.count == 5)
        let redis = try #require(first.containers.first { $0.name == "shop-redis-1" })
        #expect(redis.figures?.cpuPercent.reason == "Needs a second sample")
        #expect(redis.figures?.memoryUsedBytes == .measured(15_646_720))
        #expect(redis.health == "healthy" && redis.restartCount == .measured(2))
        #expect(redis.limits?.memoryBytes == 536_870_912 && redis.limits?.cpus == 1.5 && redis.limits?.restartPolicy == "unless-stopped")

        let web = try #require(first.containers.first { $0.name == "shop-web-1" })
        #expect(web.figures == nil && web.figuresUnavailableReason == "Not running")
        #expect(web.health == nil)                      // a stopped container's old health means nothing
        #expect(web.oomKilled == true && web.limits?.cpus == 0.5 && web.limits?.pids == 256 && web.limits?.restartPolicy == nil)
        #expect(web.bindSources == ["/Users/dev/projects/shop/web"])

        let flaky = try #require(first.containers.first { $0.name == "flaky-app-1" })
        #expect(flaky.figures == nil && flaky.figuresUnavailableReason?.contains("no sample") == true)
        #expect(first.containers.contains { $0.state == "paused" && $0.figures != nil })
        #expect(first.containers.contains { $0.state == "created" && $0.name == "e5f60718293a" })

        let second = sampler.sample(endpoint)
        let redis2 = try #require(second.containers.first { $0.name == "shop-redis-1" })
        let cpu = try #require(redis2.figures?.cpuPercent.value)
        #expect(abs(cpu - 2.0) < 1e-9)
        let window = try #require(redis2.figures?.windowSeconds)
        #expect(abs(window - 1.001753) < 1e-6)    // microseconds kept (a Date holds about 0.1 µs here)
        // version and info are read once, inspect is cached while nothing changes.
        #expect(server.requests.filter { $0 == "GET /version" }.count == 1)
        #expect(server.requests.filter { $0.hasPrefix("GET /containers/a1b2") && $0.hasSuffix("/json") }.count == 1)
    }

    @Test func twoRuntimesThroughOneSamplerKeepTheirOwnCaches() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let firstStats = try Fixture.data("stats-cgroup2-oneshot.json")
        let nextStats = try Fixture.data("stats-cgroup2-oneshot-next.json")
        let inspect = try Fixture.data("inspect-running.json")
        let calls = CallCounter()
        func makeServer(name: String, id: String) throws -> MockSocketServer {
            try MockSocketServer(path: tmp.path + "/\(name).sock") { _, path in
                if path.hasPrefix("/containers/json") {
                    if name == "a" && calls.next("list-\(id)") == 3 { return .json("[]") }
                    return .json(#"[{"Id":"\#(id)","Names":["/\#(name)"],"State":"running","Status":"Up 1 minute"}]"#)
                }
                if path.contains("/stats") {
                    let n = calls.next("stats-\(id)")
                    return .json(n == 2 ? nextStats : firstStats)
                }
                if path.hasSuffix("/json") && path.hasPrefix("/containers/") { return .json(inspect) }
                if path == "/version" { return .json(#"{"Version":"29.7.2","ApiVersion":"1.55"}"#) }
                if path == "/info" { return .json(#"{"NCPU":2,"MemTotal":4107407360}"#) }
                return .json("{}", status: 404)
            }
        }
        let serverA = try makeServer(name: "a", id: "aaaa")
        defer { serverA.stop() }
        let serverB = try makeServer(name: "b", id: "bbbb")
        defer { serverB.stop() }
        let endpointA = ContainerRuntimeEndpoint(kind: .dockerDesktop, socketPath: serverA.path, resolvedPath: serverA.path)
        let endpointB = ContainerRuntimeEndpoint(kind: .orbStack, socketPath: serverB.path, resolvedPath: serverB.path)

        let sampler = ContainerSampler()
        let firstA = sampler.sample(endpointA)
        let firstB = sampler.sample(endpointB)
        #expect(firstA.containers.first?.figures?.cpuPercent.reason == "Needs a second sample")
        #expect(firstB.containers.first?.figures?.cpuPercent.reason == "Needs a second sample")

        // Sampling B does not wipe A's previous CPU counters or inspect cache, and vice versa.
        let secondA = sampler.sample(endpointA)
        let secondB = sampler.sample(endpointB)
        let cpuA = try #require(secondA.containers.first?.figures?.cpuPercent.value)
        let cpuB = try #require(secondB.containers.first?.figures?.cpuPercent.value)
        #expect(abs(cpuA - 2.0) < 1e-9)
        #expect(abs(cpuB - 2.0) < 1e-9)
        #expect(serverA.requests.filter { $0 == "GET /containers/aaaa/json" }.count == 1)
        #expect(serverB.requests.filter { $0 == "GET /containers/bbbb/json" }.count == 1)

        // Removing a container from A prunes A's cache without touching B's cache.
        #expect(sampler.sample(endpointA).containers.isEmpty)
        let returnedA = sampler.sample(endpointA)
        #expect(returnedA.containers.first?.figures?.cpuPercent.reason == "Needs a second sample")
        #expect(serverA.requests.filter { $0 == "GET /containers/aaaa/json" }.count == 2)
        _ = sampler.sample(endpointB)
        #expect(serverB.requests.filter { $0 == "GET /containers/bbbb/json" }.count == 1)
    }

    @Test func failedMetadataIsNotCached() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let calls = CallCounter()
        let server = try MockSocketServer(path: tmp.path + "/d.sock") { _, path in
            if path == "/version" {
                return calls.next("version") == 1
                    ? .json(#"{"message":"starting"}"#, status: 503)
                    : .json(#"{"Version":"29.7.2","ApiVersion":"1.55"}"#)
            }
            if path == "/info" {
                return calls.next("info") == 1
                    ? .json(#"{"message":"starting"}"#, status: 503)
                    : .json(#"{"NCPU":2,"MemTotal":4107407360}"#)
            }
            if path.hasPrefix("/containers/json") { return .json("[]") }
            return .json("{}", status: 404)
        }
        defer { server.stop() }
        let endpoint = ContainerRuntimeEndpoint(kind: .dockerDesktop, socketPath: server.path, resolvedPath: server.path)
        let sampler = ContainerSampler()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        let first = sampler.sample(endpoint, now: t0)
        #expect(first.version == nil && first.machineCPUs == nil && first.machineMemoryBytes == nil)

        // Next poll retries immediately instead of holding an empty Meta for 300 s.
        let second = sampler.sample(endpoint, now: t0.addingTimeInterval(1))
        #expect(second.version == "29.7.2" && second.apiVersion == "1.55")
        #expect(second.machineCPUs == 2 && second.machineMemoryBytes == 4_107_407_360)

        // Once succeeded, the metadata is cached.
        let third = sampler.sample(endpoint, now: t0.addingTimeInterval(2))
        #expect(third.version == "29.7.2" && third.machineCPUs == 2)
        #expect(server.requests.filter { $0 == "GET /version" }.count == 2)
        #expect(server.requests.filter { $0 == "GET /info" }.count == 2)
    }
}

final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func next(_ key: String) -> Int { lock.withLock { counts[key, default: 0] += 1; return counts[key] ?? 0 } }
}

@Suite struct RuntimeLocatorTests {
    func makeSocket(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: Array(path.utf8)); raw[path.utf8.count] = 0 }
        let r = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        #expect(r == 0)
    }

    @Test func findsEachRuntimeOnceAndFollowsLinks() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let home = tmp.path
        try makeSocket(home + "/.orbstack/run/docker.sock")
        try makeSocket(home + "/.colima/default/docker.sock")
        try FileManager.default.createDirectory(atPath: home + "/var", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/var/docker.sock", withDestinationPath: home + "/.orbstack/run/docker.sock")
        try tmp.write(".rd/docker.sock", "not a socket")
        var locator = ContainerRuntimeLocator(home: home, environment: [:])
        locator.candidates.removeAll { !$0.path.hasPrefix(home) }      // this Mac's own /var/run/docker.sock
        locator.candidates.append(.init(kind: .other, path: home + "/var/docker.sock"))
        let found = locator.locate()
        #expect(found.map(\.kind) == [.orbStack, .colima])
        #expect(found[0].resolvedPath == Paths.real(home + "/.orbstack/run/docker.sock"))
    }

    @Test func nothingInstalledFindsNothing() throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        #expect(ContainerRuntimeLocator(home: tmp.path, environment: ["TMPDIR": tmp.path]).candidates.count >= 8)
        let locator = ContainerRuntimeLocator(candidates: ContainerRuntimeLocator(home: tmp.path, environment: [:]).candidates
            .filter { !$0.path.hasPrefix("/var/") })
        #expect(locator.locate().isEmpty)
    }

    @Test func dockerHostIsCheckedFirst() {
        let locator = ContainerRuntimeLocator(home: "/h", environment: ["DOCKER_HOST": "unix:///h/.orbstack/run/docker.sock"])
        #expect(locator.candidates.first == .init(kind: .orbStack, path: "/h/.orbstack/run/docker.sock"))
        #expect(ContainerRuntimeLocator(home: "/h", environment: ["DOCKER_HOST": "tcp://1.2.3.4:2375"]).candidates.first?.kind == .dockerDesktop)
    }
}
