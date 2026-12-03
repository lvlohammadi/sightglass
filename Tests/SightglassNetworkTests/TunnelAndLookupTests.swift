import Darwin
import Foundation
import SightglassEngine
@testable import SightglassNetwork
import Synchronization
import Testing

@Suite struct TunnelTests {
    /// Interfaces that are up and point-to-point on this Mac (from the ifconfig fixture).
    static func pointToPoint() throws -> Set<String> {
        Set(ToolParsers.ifconfig(try fixture("ifconfig.txt")).filter { $0.isPointToPoint && $0.isUp }.map(\.name))
    }

    @Test func netstatDestinations() {
        #expect(RouteTable.parseDestination("default", family: .v4)! == (nil, 0))
        #expect(RouteTable.parseDestination("127", family: .v4)! == (IPAddress("127.0.0.0"), 8))
        #expect(RouteTable.parseDestination("169.254", family: .v4)! == (IPAddress("169.254.0.0"), 16))
        #expect(RouteTable.parseDestination("2/7", family: .v4)! == (IPAddress("2.0.0.0"), 7))
        #expect(RouteTable.parseDestination("128.0/1", family: .v4)! == (IPAddress("128.0.0.0"), 1))
        #expect(RouteTable.parseDestination("192.168.50.1/32", family: .v4)! == (IPAddress("192.168.50.1"), 32))
        #expect(RouteTable.parseDestination("1.1.1.1", family: .v4)! == (IPAddress("1.1.1.1"), 32))
        #expect(RouteTable.parseDestination("fe80::%utun0/64", family: .v6)! == (IPAddress("fe80::"), 64))
        #expect(RouteTable.parseDestination("link#14", family: .v4) == nil)
    }

    @Test func thisMacsRoutingTableShowsTheFullTunnel() throws {
        let routes = RouteTable.parseNetstat(try fixture("netstat-rn.txt"))
        #expect(routes.contains { $0.family == .v6 })
        // The default route names en0, as `route -n get default` says, yet internet destinations go to utun7.
        let v4Default = routes.first { $0.isDefault && !$0.isInterfaceScoped && $0.family == .v4 }
        #expect(v4Default?.interface == "en0")
        #expect(RouteTable.bestRoute(for: IPAddress("8.8.8.8")!, in: routes)?.interface == "utun7")
        #expect(RouteTable.bestRoute(for: IPAddress("192.168.50.1")!, in: routes)?.interface == "en0")

        let input = TunnelInputs(routes: routes, pointToPointInterfaces: try Self.pointToPoint(), primaryInterface: "en0",
                                 vpnServices: [VPNService(serviceID: "A", name: "Shadowrocket", status: "connected"),
                                               VPNService(serviceID: "B", name: "Office", status: "disconnected")],
                                 owners: ["utun7": TunnelOwner(pid: 73124, processName: "MacPacketTunnel", executablePath: nil)])
        let reading = TunnelDetector.detect(input)
        #expect(reading.isEstimated) // always a best guess
        let state = try #require(reading.value)
        #expect(state.active)
        #expect(state.interface == "utun7")
        #expect(state.fullTunnel) // IPv6 has no unscoped route here, so only IPv4 destinations are tested
        #expect(state.publicDestinationsTested == 16)
        #expect(state.serviceName == "Shadowrocket")
        #expect(state.owner?.processName == "MacPacketTunnel")
        #expect(state.evidence.contains { $0.contains("default route still names en0") })
    }

    @Test func idleSystemTunnelsAreNotAVPN() throws {
        // The same table with the VPN's routes taken out: utun0…utun6 still exist, with scoped IPv6 defaults only.
        let routes = RouteTable.parseNetstat(try fixture("netstat-rn.txt")).filter { $0.interface != "utun7" }
        let input = TunnelInputs(routes: routes, pointToPointInterfaces: try Self.pointToPoint(), primaryInterface: "en0")
        let state = try #require(TunnelDetector.detect(input).value)
        #expect(!state.active)
        #expect(state.interface == nil)
        #expect(state.evidence.contains { $0.contains("carry no ordinary routes") })
    }

    @Test func splitTunnelCarriesOnlyItsNetworks() throws {
        let table = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            192.168.1.1        UGScg                 en0
        10/8               10.8.0.1           UGSc                ipsec0
        10.8.0.1           10.8.0.2           UH                  ipsec0
        172.16/12          link#30            UCS                 ipsec0
        192.168.1          link#14            UCS                   en0      !
        """
        let input = TunnelInputs(routes: RouteTable.parseNetstat(table), pointToPointInterfaces: ["ipsec0"], primaryInterface: "en0",
                                 vpnServices: [VPNService(serviceID: "X", name: "Work VPN", status: "connected")])
        let state = try #require(TunnelDetector.detect(input).value)
        #expect(state.active)
        #expect(state.interface == "ipsec0")
        #expect(!state.fullTunnel)
        #expect(state.publicDestinationsThroughTunnel == 0)
        #expect(state.splitNetworks.contains("10.0.0.0/8"))
        #expect(state.splitNetworks.contains("172.16.0.0/12"))
        #expect(state.serviceName == "Work VPN")
    }

    @Test func connectedServiceWithoutRoutesIsStillReported() throws {
        let table = "Internet:\ndefault 192.168.1.1 UGScg en0\n"
        let input = TunnelInputs(routes: RouteTable.parseNetstat(table), pointToPointInterfaces: [], primaryInterface: "en0",
                                 vpnServices: [VPNService(serviceID: "X", name: "Relay", status: "connected")])
        let state = try #require(TunnelDetector.detect(input).value)
        #expect(state.active && state.interface == nil && state.serviceName == "Relay")
    }

    @Test func liveRoutingTableAndLookupWork() throws {
        // Reads this Mac's table without privileges; the default route must be there and parse.
        let routes = RouteTable.current()
        #expect(routes.contains { $0.isDefault })
        let live = try #require(RouteTable.lookup(IPAddress("127.0.0.1")!))
        #expect(live.interface == "lo0")
    }
}

@Suite struct PublicAddressTests {
    @Test func parsesCommonShapes() throws {
        let ipinfo = Data(#"{"ip":"203.0.113.7","city":"Tehran","region":"Tehran","country":"IR","org":"AS12880 Example Telecom"}"#.utf8)
        let a = try #require(PublicAddressClient.parse(ipinfo, source: "lookup.test"))
        #expect(a.address == IPAddress("203.0.113.7"))
        #expect(a.city == "Tehran" && a.country == "IR" && a.network == "AS12880 Example Telecom")
        let ipapi = Data(#"{"query":"198.51.100.4","regionName":"Hesse","country":"Germany","isp":"Example GmbH","as":"AS64500 Example GmbH"}"#.utf8)
        let b = try #require(PublicAddressClient.parse(ipapi, source: "lookup.test"))
        #expect(b.address == IPAddress("198.51.100.4") && b.region == "Hesse" && b.asn == "AS64500" && b.network == "Example GmbH")
        #expect(PublicAddressClient.parse(Data("2001:db8::5\n".utf8), source: "t")?.address == IPAddress("2001:db8::5"))
        #expect(PublicAddressClient.parse(Data(#"{"city":"x"}"#.utf8), source: "t") == nil)
    }

    @Test func offByDefaultAndMakesNoCall() async {
        #expect(PublicAddressSettings().enabled == false)
        #expect(PublicAddressSettings().url == nil)
        let result = await PublicAddressClient(settings: PublicAddressSettings()).lookup()
        #expect(result.reason == "Public address lookup is off")
        let noURL = await PublicAddressClient(settings: PublicAddressSettings(enabled: true)).lookup()
        #expect(noURL.reason == "No public address lookup is set")
    }

    @Test func talksToTheConfiguredLookupOnly() async throws {
        let server = try MockHTTPServer(status: 200, body: #"{"ip":"203.0.113.9","city":"Testville","country":"Nowhere","org":"Mock Net"}"#)
        defer { server.stop() }
        let client = PublicAddressClient(settings: PublicAddressSettings(enabled: true, url: URL(string: "http://127.0.0.1:\(server.port)/json")!))
        let result = await client.lookup()
        #expect(result.isEstimated)
        let info = try #require(result.value)
        #expect(info.address == IPAddress("203.0.113.9"))
        #expect(info.city == "Testville" && info.network == "Mock Net")
        #expect(info.source == "127.0.0.1")
        #expect(server.requests().first?.hasPrefix("GET /json ") == true)
    }

    @Test func httpErrorIsUnavailable() async throws {
        let server = try MockHTTPServer(status: 503, body: "busy")
        defer { server.stop() }
        let client = PublicAddressClient(settings: PublicAddressSettings(enabled: true, url: URL(string: "http://127.0.0.1:\(server.port)/")!))
        #expect(await client.lookup().reason == "The lookup answered HTTP 503")
    }
}

@Suite struct CLIParseTests {
    @Test func parsesCommandsAndOptions() throws {
        let o = try NetworkCLI.parse(["sites", "--json", "--group-domains", "--interval", "1.5", "--scope", "lo0", "--count", "3"])
        #expect(o.command == "sites" && o.json && o.grouping == .registrableDomain && o.interval == 1.5 && o.count == 3)
        #expect(o.scope == .interface("lo0"))
        #expect(try NetworkCLI.parse([]).command == "overview")
        #expect(try NetworkCLI.parse(["quality", "--target", "1.1.1.1", "--rounds", "4", "--no-router"]).probeRouter == false)
        #expect(throws: NetworkCLI.UsageFailure.self) { try NetworkCLI.parse(["bogus"]) }
        #expect(throws: NetworkCLI.UsageFailure.self) { try NetworkCLI.parse(["--interval", "0"]) }
        #expect(throws: NetworkCLI.UsageFailure.self) { try NetworkCLI.parse(["--count"]) }
    }

    @Test func unknownSpeedTestInterfaceIsAUsageError() throws {
        #expect(throws: NetworkCLI.UsageFailure.self) { try NetworkCLI.parse(["speedtest", "--interface", "bogus"]) }
        #expect(throws: NetworkCLI.UsageFailure.self) { try NetworkCLI.parse(["speedtest", "--interface"]) }
        #expect(try NetworkCLI.parse(["speedtest", "--interface", "lo0"]).interface == "lo0")
    }

    @Test func qualityWithNothingToProbeIsAUsageError() throws {
        #expect(throws: NetworkCLI.UsageFailure.self) { try NetworkCLI.parse(["quality", "--no-router"]) }
        #expect(throws: NetworkCLI.UsageFailure.self) { try NetworkCLI.parse(["--no-router", "quality", "--json"]) }
        #expect(try NetworkCLI.parse(["quality", "--no-router", "--dns", "example.com"]).dns == "example.com")
        #expect(try NetworkCLI.parse(["quality"]).probeRouter)
        // The flag means nothing to the other commands; they are not refused for it.
        #expect(try NetworkCLI.parse(["apps", "--no-router"]).command == "apps")
    }
}

/// A one-shot HTTP server on 127.0.0.1 for the lookup client test. No outside network is touched.
final class MockHTTPServer: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32
    private let lock = NSLock()
    private var seen: [String] = []

    init(status: Int, body: String) throws {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        guard withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }) == 0,
              listen(s, 4) == 0 else { throw SourceError("mock server could not listen") }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &length) } }
        port = UInt16(bigEndian: addr.sin_port)
        fd = s
        let reason = status == 200 ? "OK" : "Service Unavailable"
        let response = Array("HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
        Thread { [weak self] in
            let c = accept(s, nil, nil)
            guard c >= 0 else { return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let n = recv(c, &buffer, buffer.count, 0)
            if n > 0 { self?.append(String(decoding: buffer[0..<n], as: UTF8.self)) }
            _ = send(c, response, response.count, 0)
            close(c)
        }.start()
    }

    private func append(_ text: String) { lock.lock(); seen.append(text); lock.unlock() }
    func requests() -> [String] { lock.lock(); defer { lock.unlock() }; return seen }
    func stop() { close(fd) }
}

/// Audit D2: the engine's VPN flag comes from routes and configuration, so a quiet tunnel reads as up.
@Suite struct SystemTunnelSourceTests {
    static func fixtureInputs() throws -> TunnelInputs {
        TunnelInputs(routes: RouteTable.parseNetstat(try fixture("netstat-rn.txt")),
                     pointToPointInterfaces: try TunnelTests.pointToPoint(), primaryInterface: "en0")
    }

    @Test func quietFullTunnelIsActive() throws {
        let inputs = try Self.fixtureInputs()
        let source = SystemTunnelSource(refreshSeconds: 60, watchChanges: false, inputs: { inputs })
        let status = try #require(source.readTunnel().value)
        #expect(status.active && status.fullTunnel && status.interface == "utun7")
        #expect(source.readTunnel().isEstimated)
    }

    @Test func noTunnelRoutesIsInactive() {
        let source = SystemTunnelSource(refreshSeconds: 60, watchChanges: false, inputs: {
            TunnelInputs(routes: [], pointToPointInterfaces: ["utun0", "utun1"], primaryInterface: "en0")
        })
        #expect(source.readTunnel().value?.active == false)
    }

    @Test func answerIsCachedBetweenRefreshes() throws {
        let calls = Mutex(0)
        let source = SystemTunnelSource(refreshSeconds: 60, watchChanges: false, inputs: {
            calls.withLock { $0 += 1 }
            return TunnelInputs(routes: [], pointToPointInterfaces: [], primaryInterface: nil)
        })
        for _ in 0..<5 { _ = source.readTunnel() }
        #expect(calls.withLock { $0 } == 1)
        // A network configuration change makes the next read fresh, once.
        source.invalidate()
        _ = source.readTunnel(); _ = source.readTunnel()
        #expect(calls.withLock { $0 } == 2)
    }

    /// The real source registers for network changes and answers on this Mac.
    @Test func liveSourceAnswers() {
        let source = SystemTunnelSource()
        let reading = source.readTunnel()
        #expect(reading.isAvailable)
        #expect(reading.isEstimated)
    }
}
