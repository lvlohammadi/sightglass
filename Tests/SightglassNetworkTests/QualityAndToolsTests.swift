import Foundation
import SightglassEngine
@testable import SightglassNetwork
import Testing

private func probe(_ rtt: Double?, _ seq: Int = 0) -> ProbeResult {
    ProbeResult(target: IPAddress("192.168.1.1")!, sentAt: Date(), sequence: UInt16(seq), roundTrip: rtt, ttl: 64, error: nil)
}

@Suite struct QualityTests {
    @Test func statisticsOverKnownRoundTrips() throws {
        let s = QualityStats([probe(0.010), probe(0.012), probe(nil), probe(0.011), probe(0.017)])
        #expect(s.sent == 5 && s.received == 4)
        #expect(s.loss == 0.2)
        #expect(s.minimum == 0.010 && s.maximum == 0.017)
        #expect(abs(try #require(s.median) - 0.0115) < 1e-12)
        #expect(abs(try #require(s.mean) - 0.0125) < 1e-12)
        // Consecutive differences among replies: 2, 1, 6 ms → mean 3 ms.
        #expect(abs(try #require(s.jitter) - 0.003) < 1e-12)
        // Population standard deviation of 10, 12, 11, 17 ms.
        #expect(abs(try #require(s.standardDeviation) - 0.002_692_582_4) < 1e-9)
        #expect(s.rating == .poor)
    }

    @Test func ratingsAndEmptyCases() {
        #expect(QualityStats([]).rating == .unknown)
        #expect(QualityStats([]).loss == nil)
        #expect(QualityStats([probe(nil), probe(nil)]).rating == .down)
        #expect(QualityStats([probe(0.004), probe(0.005), probe(0.0045)]).rating == .good)
        #expect(QualityStats([probe(0.080), probe(0.081)]).rating == .fair)
        // A probe that could not be made at all (no echo socket) is not counted as lost.
        let unsent = ProbeResult(target: IPAddress("192.0.2.1")!, sentAt: Date(), sequence: 0, roundTrip: nil, ttl: nil,
                                 error: "\(ICMPProbe.notAvailable) (Operation not permitted)")
        #expect(unsent.wasNotProbed)
        #expect(QualityStats([unsent, probe(0.01)]).sent == 1)
        #expect(QualityStats([unsent, unsent]).rating == .unknown)
        // A request the network would not carry is: the link is down, and that is a loss.
        let refused = ProbeResult(target: IPAddress("192.0.2.1")!, sentAt: Date(), sequence: 0, roundTrip: nil, ttl: nil,
                                  error: "The echo request could not be sent (Network is unreachable)")
        #expect(!refused.wasNotProbed)
        let offline = QualityStats([probe(0.01), refused, refused, refused])
        #expect(offline.sent == 4 && offline.received == 1 && offline.loss == 0.75)
        #expect(QualityStats([refused, refused]).rating == .down)
    }

    @Test func aLinkThatGoesDownIsADrop() async {
        // With the link down every request fails to send; that is a drop with the router silent.
        let monitor = QualityMonitor(settings: QualitySettings(probeRouter: true, publicTarget: "192.0.2.1"),
                                     router: { nil }, route: { _ in nil }, lowPower: { false })
        let t = Date(timeIntervalSince1970: 0)
        func result(_ rtt: Double?, _ error: String?) -> ProbeResult {
            ProbeResult(target: IPAddress("192.0.2.1")!, sentAt: t, sequence: 0, roundTrip: rtt, ttl: nil, error: error)
        }
        let refused = result(nil, "The echo request could not be sent (Network is unreachable)")
        await monitor.feedDetector(QualityRound(at: t, router: result(0.002, nil), publicTarget: result(0.02, nil), dns: nil))
        await monitor.feedDetector(QualityRound(at: t.addingTimeInterval(5), router: refused, publicTarget: refused, dns: nil))
        await monitor.feedDetector(QualityRound(at: t.addingTimeInterval(10), router: refused, publicTarget: refused, dns: nil))
        let drops = await monitor.report().drops
        #expect(drops == [DropEvent(start: t.addingTimeInterval(5), end: nil, routerReachable: false)])

        // No echo socket at all: nothing is known, so nothing is called a drop.
        let blind = QualityMonitor(settings: QualitySettings(publicTarget: "192.0.2.1"), router: { nil }, route: { _ in nil }, lowPower: { false })
        let unsent = result(nil, "\(ICMPProbe.notAvailable) (Operation not permitted)")
        await blind.feedDetector(QualityRound(at: t, router: nil, publicTarget: unsent, dns: nil))
        await blind.feedDetector(QualityRound(at: t.addingTimeInterval(5), router: nil, publicTarget: unsent, dns: nil))
        #expect(await blind.report().drops.isEmpty)
    }

    @Test func dropDetectorRecordsWhetherTheRouterStayedReachable() {
        var d = DropDetector(threshold: 2)
        let t = Date(timeIntervalSince1970: 0)
        d.feed(at: t, publicReplied: true, routerReplied: true)
        d.feed(at: t.addingTimeInterval(5), publicReplied: false, routerReplied: true)
        #expect(d.events.isEmpty) // one loss is not a drop
        d.feed(at: t.addingTimeInterval(10), publicReplied: false, routerReplied: true)
        #expect(d.events.count == 1)
        #expect(d.events[0].start == t.addingTimeInterval(5))
        #expect(d.events[0].end == nil)
        #expect(d.events[0].routerReachable == true)
        d.feed(at: t.addingTimeInterval(15), publicReplied: true, routerReplied: true)
        #expect(d.events[0].duration == 10)

        // Second drop: the router goes silent too (the local link is down).
        d.feed(at: t.addingTimeInterval(20), publicReplied: false, routerReplied: false)
        d.feed(at: t.addingTimeInterval(25), publicReplied: false, routerReplied: false)
        d.feed(at: t.addingTimeInterval(30), publicReplied: true, routerReplied: true)
        #expect(d.events.count == 2)
        #expect(d.events[1].routerReachable == false)

        // Router not probed.
        d.feed(at: t.addingTimeInterval(35), publicReplied: false, routerReplied: nil)
        d.feed(at: t.addingTimeInterval(40), publicReplied: false, routerReplied: nil)
        #expect(d.events[2].routerReachable == nil)
    }

    @Test func aNewPublicTargetDoesNotEndTheOldTargetsDrop() async {
        let monitor = QualityMonitor(settings: QualitySettings(publicTarget: "192.0.2.1"), router: { nil }, route: { _ in nil }, lowPower: { false })
        let t = Date(timeIntervalSince1970: 0)
        func round(_ seconds: Double, _ target: String, _ rtt: Double?) -> QualityRound {
            QualityRound(at: t.addingTimeInterval(seconds), router: nil,
                         publicTarget: ProbeResult(target: IPAddress(target)!, sentAt: t, sequence: 0, roundTrip: rtt, ttl: nil, error: nil), dns: nil)
        }
        await monitor.feedDetector(round(0, "192.0.2.1", nil))
        await monitor.feedDetector(round(5, "192.0.2.1", nil))
        #expect(await monitor.report().drops.count == 1)
        // The same settings again (the app sends them before every round) keep the open drop.
        await monitor.update(QualitySettings(publicTarget: "192.0.2.1"))
        #expect(await monitor.report().drops == [DropEvent(start: t, end: nil, routerReachable: nil)])
        // Another target: its first reply says nothing about the old one.
        await monitor.update(QualitySettings(publicTarget: "198.51.100.7"))
        await monitor.feedDetector(round(10, "198.51.100.7", 0.020))
        #expect(await monitor.report().drops.isEmpty)
    }

    @Test func echoRequestChecksumAndReplyMatching() {
        let packet = ICMPProbe.echoRequest(identifier: 0x1234, sequence: 7, v6: false)
        #expect(packet.count == 64)
        #expect(packet[0] == 8 && packet[1] == 0)
        #expect(ICMPProbe.checksum(packet) == 0) // a correct checksum sums to zero
        // RFC 1071 example bytes.
        #expect(ICMPProbe.checksum([0x00, 0x01, 0xf2, 0x03, 0xf4, 0xf5, 0xf6, 0xf7]) == ~UInt16(0xddf2))

        // A reply as an IPv4 datagram socket delivers it: 20-byte IP header first, TTL at byte 8.
        var reply = [UInt8](repeating: 0, count: 20) + packet
        reply[0] = 0x45; reply[8] = 57
        reply[20] = 0 // echo reply
        let m = ICMPProbe.matchReply(reply, identifier: 0x1234, sequence: 7, v6: false)
        #expect(m.matched && m.ttl == 57)
        #expect(!ICMPProbe.matchReply(reply, identifier: 0x1234, sequence: 8, v6: false).matched)
        #expect(!ICMPProbe.matchReply(reply, identifier: 0x9999, sequence: 7, v6: false).matched)
        #expect(!ICMPProbe.matchReply([0x45, 0, 0], identifier: 0x1234, sequence: 7, v6: false).matched)
        var v6 = ICMPProbe.echoRequest(identifier: 1, sequence: 3, v6: true)
        #expect(v6[0] == 128)
        v6[0] = 129
        #expect(ICMPProbe.matchReply(v6, identifier: 1, sequence: 3, v6: true).matched)
        // ICMPv6 has no identifier to compare: a reply with the same sequence from another host is not ours.
        #expect(ICMPProbe.matchReply(v6, identifier: 2, sequence: 3, v6: true).matched)
        let target = IPAddress("2001:db8::1")!
        #expect(ICMPProbe.isFromTarget(source: target, target: target, v6: true))
        #expect(!ICMPProbe.isFromTarget(source: IPAddress("2001:db8::2"), target: target, v6: true))
        #expect(ICMPProbe.isFromTarget(source: nil, target: target, v6: true))
        #expect(ICMPProbe.isFromTarget(source: IPAddress("192.0.2.9"), target: IPAddress("192.0.2.1")!, v6: false))
    }

    @Test func statisticsCoverOnlyTheTargetProbedLast() {
        // An hour of rounds to a near target, then the user names a far one.
        func to(_ address: String, _ rtt: Double?) -> ProbeResult {
            ProbeResult(target: IPAddress(address)!, sentAt: Date(), sequence: 0, roundTrip: rtt, ttl: 64, error: nil)
        }
        let kept = [to("192.0.2.1", 0.010), to("192.0.2.1", 0.011), to("192.0.2.1", nil), to("198.51.100.7", 0.200), to("198.51.100.7", 0.210)]
        let current = QualityMonitor.toLatestTarget(kept)
        #expect(current.count == 2)
        #expect(current.allSatisfy { $0.target == IPAddress("198.51.100.7")! })
        let stats = QualityStats(current)
        #expect(stats.sent == 2 && stats.loss == 0)
        #expect(stats.minimum == 0.200)
        #expect(QualityMonitor.toLatestTarget([]).isEmpty)
    }

    @Test func dnsMedianOverAnEvenNumberOfLookupsIsTheMiddleOfTheTwo() {
        // One uncached lookup and one cached: the median is between them, not the slower one.
        let report = QualityReport(router: nil, routerStats: nil, publicTarget: nil, publicAddress: nil, publicStats: nil,
                                   publicPathInterface: nil, publicPathIsTunnel: false, dnsSeconds: [0.040, 0.0004], drops: [],
                                   paused: nil, rounds: 2)
        let text = NetworkText.quality(report)
        #expect(text.contains("DNS lookup: median 20.20 ms over 2 lookups"))
        #expect(NetworkVerify.median([0.003, 0.001, 0.002]) == 0.002)
    }

    @Test func aTargetThatDoesNotResolveKeepsItsRowWithTheReason() {
        let failed = DNSTiming(host: "nowhere.example.com", seconds: nil, addresses: [], error: "nodename nor servname provided, or not known")
        let reason = QualityMonitor.lookupFailure("nowhere.example.com", failed)
        #expect(reason == "nowhere.example.com could not be looked up (nodename nor servname provided, or not known)")
        let router = ProbeResult(target: IPAddress("192.168.1.1")!, sentAt: Date(), sequence: 1, roundTrip: 0.004, ttl: 64, error: nil)
        let report = QualityReport(router: router.target, routerStats: QualityStats([router]), publicTarget: "nowhere.example.com",
                                   publicAddress: nil, publicStats: nil, publicPathInterface: nil, publicPathIsTunnel: false,
                                   dnsSeconds: [], drops: [], paused: nil, rounds: 1, publicTargetError: reason)
        let lines = NetworkText.quality(report).split(separator: "\n").map(String.init)
        #expect(lines.count == 5)                                   // header, router, target, reason, drops
        #expect(lines[2].hasPrefix("nowhere.example.com"))
        #expect(lines[2].contains(NetworkText.dash) && !lines[2].contains("0"))
        #expect(lines[3] == "\(NetworkText.dash) \(reason)")
    }

    @Test func probesThatCouldNotBeSentShowTheReason() {
        let address = IPAddress("192.168.1.1")!
        func unsent(_ error: String) -> ProbeResult {
            ProbeResult(target: address, sentAt: Date(), sequence: 1, roundTrip: nil, ttl: nil, error: error)
        }
        func report(_ probes: [ProbeResult]) -> QualityReport {
            QualityReport(router: address, routerStats: QualityStats(probes), publicTarget: nil, publicAddress: nil, publicStats: nil,
                          publicPathInterface: nil, publicPathIsTunnel: false, dnsSeconds: [], drops: [], paused: nil, rounds: probes.count,
                          routerProbeError: probes.last?.error)
        }
        // No echo socket: nothing was probed, so no count of 0 and no rating, only why.
        let blocked = "\(ICMPProbe.notAvailable) (Operation not permitted)"
        var lines = NetworkText.quality(report([unsent(blocked), unsent(blocked)])).split(separator: "\n").map(String.init)
        #expect(lines[1].hasPrefix("router 192.168.1.1"))
        #expect(!lines[1].contains("unknown") && !lines[1].dropFirst("router 192.168.1.1".count).contains("0"))
        #expect(lines[2] == "router 192.168.1.1: \(NetworkText.dash) \(blocked)")
        // The link is down: every probe is lost, and the reason says why.
        let refused = "The echo request could not be sent (Network is unreachable)"
        lines = NetworkText.quality(report([unsent(refused), unsent(refused)])).split(separator: "\n").map(String.init)
        #expect(lines[1].contains("100%") && lines[1].hasSuffix("down"))
        #expect(lines[2] == "router 192.168.1.1: \(NetworkText.dash) \(refused)")
    }

    @Test func probeRoundsArePausedInLowPowerMode() async {
        let monitor = QualityMonitor(settings: QualitySettings(probeRouter: true), router: { nil }, route: { _ in nil }, lowPower: { true })
        let round = await monitor.runRound()
        #expect(round == nil)
        #expect(await monitor.report().paused == "Paused while Low Power Mode is on")
    }

    @Test func defaultsProbeNothing() {
        let s = QualitySettings()
        #expect(!s.probeRouter && s.publicTarget == nil && s.dnsTestHost == nil)
        #expect(s.interval == 5 && s.pauseInLowPowerMode)
    }
}

@Suite struct ToolParserTests {
    @Test func netstatInterfaceBytes() throws {
        let bytes = ToolParsers.netstatInterfaceBytes(try fixture("netstat-ib.txt"))
        #expect(bytes["lo0"]?.rx == 9_191_991_648) // above 4 GB: netstat's counters are 64-bit
        #expect(bytes["lo0"]?.rx == bytes["lo0"]?.tx)
        #expect(bytes["en0"]?.rx == 6_184_440_455)
        #expect(bytes["en0"]?.tx == 1_734_253_672)
        #expect(bytes["utun7"]?.rx == 461_871_175)
    }

    @Test func nettopTwoSamples() throws {
        let samples = ToolParsers.nettopSamples(try fixture("nettop-P-L2.txt"))
        #expect(samples.count == 2)
        #expect(samples[0].count == 6)
        #expect(samples[0][0] == ToolParsers.NettopRow(name: "proc1", pid: 1, bytesIn: 0, bytesOut: 0))
        #expect(samples[0].contains { $0.pid == 631 && $0.bytesOut == 916 })
        // The same output read through a pseudo-terminal, which prefixes "^D" and ends lines with CR LF.
        let viaPTY = "^D" + (try fixture("nettop-P-L2.txt")).replacingOccurrences(of: "\n", with: "\r\n")
        #expect(ToolParsers.nettopSamples(viaPTY) == samples)
    }

    @Test func pingOutput() throws {
        let p = ToolParsers.ping(try fixture("ping-router.txt"))
        #expect(p.transmitted == 5 && p.received == 5)
        #expect(p.roundTrips.count == 5)
        #expect(abs(p.roundTrips[0] - 0.004520) < 1e-9)
    }

    @Test func routeGetDefault() throws {
        let r = ToolParsers.routeGet(try fixture("route-get-default.txt"))
        #expect(r.gateway == "192.168.50.1")
        #expect(r.interface == "en0")
    }

    @Test func scutilDNS() throws {
        let resolvers = ToolParsers.scutilDNS(try fixture("scutil-dns.txt"))
        #expect(resolvers.count >= 4)
        #expect(resolvers[0].nameservers == ["127.0.0.1"])
        #expect(resolvers[0].interfaceIndex == 26)
        #expect(resolvers.contains { $0.domain == "local" })
    }

    @Test func scutilNWI() throws {
        let n = ToolParsers.scutilNWI(try fixture("scutil-nwi.txt"))
        #expect(n.primaryIPv4 == "en0")
        #expect(n.interfaces == ["en0", "utun7"])
    }

    @Test func ifconfigInterfaces() throws {
        let interfaces = ToolParsers.ifconfig(try fixture("ifconfig.txt"))
        let utun7 = try #require(interfaces.first { $0.name == "utun7" })
        #expect(utun7.isPointToPoint && utun7.isUp)
        #expect(utun7.addresses.contains("198.18.0.1"))
        let en0 = try #require(interfaces.first { $0.name == "en0" })
        #expect(!en0.isPointToPoint)
        #expect(en0.addresses.contains("192.168.50.35"))
        #expect(interfaces.filter { $0.name.hasPrefix("utun") }.count >= 7)
    }

    @Test func networkQualityJSON() throws {
        let r = try #require(SpeedTestRunner.parse(try fixtureData("networkquality.json")))
        #expect(r.downloadBitsPerSecond == 529_681_184)
        #expect(r.uploadBitsPerSecond == 111_431_872)
        #expect(abs((r.responsivenessRPM ?? 0) - 281.4224853515625) < 1e-9)
        #expect(abs((r.baseRTTMilliseconds ?? 0) - 113.0185546875) < 1e-9)
        #expect(r.downloadBytes == 663_628_092)
        #expect(r.interface == "lo0")
        #expect(r.proxied)
        #expect(r.caveats.count == 2)
        #expect(r.startedAt != nil && r.endedAt != nil)
        #expect(SpeedTestRunner.parse(Data("{}".utf8)) == nil)
        #expect(SpeedTestRunner.parse(Data("not json".utf8)) == nil)
    }

    @Test func speedHistoryKeepsTheNewest() {
        var h = SpeedTestHistory(capacity: 3)
        for i in 0..<5 {
            h.add(SpeedTestResult(downloadBitsPerSecond: Double(i), proxied: false))
        }
        #expect(h.results.map(\.downloadBitsPerSecond) == [2, 3, 4])
    }
}

extension SpeedTestResult {
    init(downloadBitsPerSecond: Double, proxied: Bool) {
        self.init(startedAt: nil, endedAt: nil, downloadBitsPerSecond: downloadBitsPerSecond, uploadBitsPerSecond: nil,
                  responsivenessRPM: nil, baseRTTMilliseconds: nil, downloadBytes: nil, uploadBytes: nil, interface: nil,
                  endpoint: nil, proxied: proxied, osVersion: nil)
    }
}
