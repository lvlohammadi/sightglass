import Darwin
import Foundation
import SightglassEngine
@testable import SightglassNetwork
import Testing

@Suite struct FlowAccountingTests {
    @Test func firstBatchOnlySetsTheBaseline() {
        var a = FlowAccountant()
        let deltas = a.ingest([obs(1, meta(), rx: 5_000, tx: 700)])
        #expect(deltas.isEmpty)
        #expect(a.hasBaseline)
        #expect(a.trackedFlows == 1)
    }

    @Test func ongoingFlowGivesIntegerDeltas() {
        var a = FlowAccountant()
        _ = a.ingest([obs(1, meta(), rx: 5_000, tx: 700)])
        let d = a.ingest([obs(1, meta(), rx: 12_345, tx: 701)])
        #expect(d.count == 1)
        #expect(d[0].delta.rxBytes == 7_345)
        #expect(d[0].delta.txBytes == 1)
        #expect(!d[0].isNew && !d[0].isClosed && !d[0].counterReset)
        #expect(d[0].cumulative.rxBytes == 12_345)
    }

    @Test func newFlowCountsInFull() {
        var a = FlowAccountant()
        _ = a.ingest([])
        let d = a.ingest([obs(7, meta(), rx: 3_000, tx: 9_000)])
        #expect(d.first?.isNew == true)
        #expect(d.first?.delta == FlowCounters(rxBytes: 3_000, txBytes: 9_000, rxPackets: 3, txPackets: 9))
    }

    @Test func flowThatOpensAndClosesBetweenSamplesIsCountedInFull() {
        var a = FlowAccountant()
        _ = a.ingest([obs(1, meta(), rx: 10, tx: 10)])
        // Flow 2 was born and died between polls; the source reports it once, closed, with its final counters.
        let d = a.ingest([obs(1, meta(), rx: 10, tx: 10), obs(2, meta(pid: 200), rx: 0, tx: 50_000_000, closed: true)])
        let flow2 = d.first { $0.id == FlowID(2) }
        #expect(flow2?.delta.txBytes == 50_000_000)
        #expect(flow2?.isNew == true && flow2?.isClosed == true)
        #expect(a.trackedFlows == 1)
        // It is not counted again.
        let next = a.ingest([obs(1, meta(), rx: 10, tx: 10)])
        #expect(next.allSatisfy { $0.id != FlowID(2) })
    }

    @Test func endingFlowContributesItsLastDeltaOnce() {
        var a = FlowAccountant()
        _ = a.ingest([obs(1, meta(), rx: 100, tx: 100)])
        let d = a.ingest([obs(1, meta(), rx: 160, tx: 130, closed: true)])
        #expect(d.first?.delta.rxBytes == 60)
        #expect(d.first?.delta.txBytes == 30)
        #expect(a.trackedFlows == 0)
    }

    @Test func counterResetIsFlaggedAndCountsTheNewValue() {
        var a = FlowAccountant()
        _ = a.ingest([obs(1, meta(), rx: 9_000, tx: 9_000)])
        let d = a.ingest([obs(1, meta(), rx: 400, tx: 9_500)])
        #expect(d.first?.counterReset == true)
        #expect(d.first?.delta.rxBytes == 400)
        #expect(d.first?.delta.txBytes == 9_500)
        // After the reset the new value is the baseline.
        let e = a.ingest([obs(1, meta(), rx: 500, tx: 9_600)])
        #expect(e.first?.delta.rxBytes == 100)
        #expect(e.first?.counterReset == false)
    }

    @Test func processExitClosesEveryFlowAndNothingIsLost() {
        var a = FlowAccountant()
        let m = meta(pid: 42)
        _ = a.ingest([obs(1, m, rx: 1_000, tx: 0), obs(2, m, rx: 2_000, tx: 0)])
        let d = a.ingest([obs(1, m, rx: 1_500, tx: 10, closed: true), obs(2, m, rx: 2_250, tx: 20, closed: true)])
        #expect(d.reduce(0) { $0 + $1.delta.rxBytes } == 750)
        #expect(d.reduce(0) { $0 + $1.delta.txBytes } == 30)
        #expect(a.trackedFlows == 0)
    }

    @Test func flowThatVanishesWithoutGoodbyeIsForgotten() {
        var a = FlowAccountant()
        _ = a.ingest([obs(1, meta(), rx: 1, tx: 1), obs(2, meta(), rx: 1, tx: 1)])
        _ = a.ingest([obs(1, meta(), rx: 2, tx: 2)])
        #expect(a.trackedFlows == 1)
    }

    @Test func flowThatVanishesIsForgottenInABatchThatAlsoHasClosedFlows() {
        var a = FlowAccountant()
        _ = a.ingest([obs(1, meta(), rx: 1, tx: 1), obs(2, meta(), rx: 1, tx: 1)])
        // Flow 2 is gone without a goodbye while two short flows opened and closed.
        let d = a.ingest([obs(1, meta(), rx: 2, tx: 2), obs(3, meta(), rx: 5, tx: 5, closed: true), obs(4, meta(), rx: 7, tx: 7, closed: true)])
        #expect(d.count == 3)
        #expect(a.trackedFlows == 1)
        // Forgotten means forgotten: seen again, it is a new flow, as the rules say.
        let again = a.ingest([obs(1, meta(), rx: 2, tx: 2), obs(2, meta(), rx: 9, tx: 1)])
        #expect(again.first { $0.id == FlowID(2) }?.isNew == true)
        #expect(again.first { $0.id == FlowID(2) }?.delta.rxBytes == 9)
    }

    @Test func sockaddrDecodingCoversEveryFamily() throws {
        // sockaddr_in for 192.168.50.35:54026, as the statistics interface hands it over.
        let v4: [UInt8] = [0x10, 0x02, 0xd3, 0x0a, 0xc0, 0xa8, 0x32, 0x23, 0, 0, 0, 0, 0, 0, 0, 0]
        let e4 = try #require(FlowEndpoint(sockaddr: v4))
        #expect(e4.address == IPAddress("192.168.50.35"))
        #expect(e4.port == 54026)
        #expect(e4.description == "192.168.50.35:54026")

        // sockaddr_in6 for [2001:db8::1]:443.
        var v6: [UInt8] = [28, 30, 0x01, 0xbb, 0, 0, 0, 0]
        v6 += [0x20, 0x01, 0x0d, 0xb8] + [UInt8](repeating: 0, count: 11) + [1] + [0, 0, 0, 0]
        let e6 = try #require(FlowEndpoint(sockaddr: v6))
        #expect(e6.address == IPAddress("2001:db8::1"))
        #expect(e6.description == "[2001:db8::1]:443")

        // IPv4-mapped IPv6 comes back as IPv4.
        var mapped: [UInt8] = [28, 30, 0, 80, 0, 0, 0, 0]
        mapped += [UInt8](repeating: 0, count: 10) + [0xff, 0xff, 10, 0, 0, 1] + [0, 0, 0, 0]
        #expect(FlowEndpoint(sockaddr: mapped)?.address == IPAddress("10.0.0.1"))

        // Unbound.
        let unbound: [UInt8] = [0x10, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        #expect(FlowEndpoint(sockaddr: unbound)?.description == "*:*")
        #expect(FlowEndpoint(sockaddr: [1, 99, 0, 0]) == nil)
    }

    @Test func addressScopes() {
        #expect(IPAddress("127.0.0.1")?.scope == .loopback)
        #expect(IPAddress("::1")?.scope == .loopback)
        #expect(IPAddress("192.168.1.1")?.scope == .privateNetwork)
        #expect(IPAddress("172.20.0.1")?.scope == .privateNetwork)
        #expect(IPAddress("172.32.0.1")?.scope == .publicInternet)
        #expect(IPAddress("100.100.1.1")?.scope == .sharedCGNAT)
        #expect(IPAddress("198.18.0.14")?.scope == .benchmarkRange)
        #expect(IPAddress("fe80::1")?.scope == .linkLocal)
        #expect(IPAddress("fd00::1")?.scope == .privateNetwork)
        #expect(IPAddress("224.0.0.251")?.scope == .multicast)
        #expect(IPAddress("8.8.8.8")?.scope == .publicInternet)
        #expect(IPAddress("10.1.2.3")?.isInside(IPAddress("10.0.0.0")!, prefixLength: 8) == true)
        #expect(IPAddress("128.0.0.1")?.isInside(IPAddress("128.0.0.0")!, prefixLength: 1) == true)
        #expect(IPAddress("127.0.0.1")?.isInside(IPAddress("128.0.0.0")!, prefixLength: 1) == false)
    }

    @Test func unavailableStatisticsInterfaceIsReportedAsUnavailable() {
        let source = NStatFlowSource(frameworkPath: "/nonexistent/NetworkStatistics")
        let result = source.poll()
        #expect(result.value == nil)
        #expect(result.reason?.isEmpty == false)
    }
}

/// The real statistics interface on this Mac: callbacks arrive on the source's queue while `poll()`
/// reads, so this also exercises the locking under the Thread Sanitizer.
@Suite struct LiveFlowSourceTests {
    @Test func loopbackTransferBetweenPollsIsCountedExactly() async throws {
        let source = NStatFlowSource()
        var accountant = FlowAccountant()
        let first = try #require(source.poll().value, "statistics interface unavailable")
        _ = accountant.ingest(first.observations)

        // 1,000,000 bytes over a loopback TCP connection that opens and closes between two polls.
        let size = 1_000_000
        let server = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        #expect(withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0)
        listen(server, 1)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &length) } }
        let port = UInt16(bigEndian: addr.sin_port)
        let reader = Task.detached { () -> Int in
            let c = accept(server, nil, nil)
            var buffer = [UInt8](repeating: 0, count: 1 << 16)
            var total = 0
            while true {
                let n = recv(c, &buffer, buffer.count, 0)
                if n <= 0 { break }
                total += n
            }
            close(c)
            return total
        }
        let client = socket(AF_INET, SOCK_STREAM, 0)
        var to = addr
        to.sin_port = port.bigEndian
        #expect(withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(client, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0)
        let chunk = [UInt8](repeating: 7, count: 1 << 16)
        var left = size
        while left > 0 {
            let n = send(client, chunk, min(chunk.count, left), 0)
            if n <= 0 { break }
            left -= n
        }
        close(client)
        let read = await reader.value
        close(server)
        #expect(read == size)
        try await Task.sleep(for: .milliseconds(200))

        let second = try #require(source.poll().value)
        let deltas = accountant.ingest(second.observations)
        let mine = deltas.filter { $0.metadata.pid == getpid() && $0.metadata.interfaceName == "lo0" }
        let sent = mine.filter { $0.metadata.remote.port == port }.reduce(UInt64(0)) { $0 + $1.delta.txBytes }
        let received = mine.filter { $0.metadata.local.port == port }.reduce(UInt64(0)) { $0 + $1.delta.rxBytes }
        #expect(sent == UInt64(size))
        #expect(received == UInt64(size))
        #expect(mine.contains { $0.metadata.remote.port == port && $0.isNew })
        #expect(mine.allSatisfy { $0.metadata.transport == .tcp })
    }

    /// Hundreds of short connections between two polls: the framework frees closed sources and reuses
    /// their addresses for new ones. Every byte must still be counted once.
    @Test func manyShortConnectionsBetweenPollsAreAllCounted() async throws {
        let source = NStatFlowSource()
        var accountant = FlowAccountant()
        _ = accountant.ingest(try #require(source.poll().value).observations)

        let server = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        listen(server, 64)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &length) } }
        let port = UInt16(bigEndian: addr.sin_port)
        let connections = 200, each = 10_000
        let reader = Task.detached { () -> Int in
            var total = 0
            var buffer = [UInt8](repeating: 0, count: 1 << 16)
            for _ in 0..<connections {
                let c = accept(server, nil, nil)
                while true {
                    let n = recv(c, &buffer, buffer.count, 0)
                    if n <= 0 { break }
                    total += n
                }
                close(c)
            }
            return total
        }
        let chunk = [UInt8](repeating: 1, count: each)
        for _ in 0..<connections {
            let c = socket(AF_INET, SOCK_STREAM, 0)
            var to = addr
            to.sin_port = port.bigEndian
            _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(c, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            var sentHere = 0
            while sentHere < each {
                let n = send(c, Array(chunk[sentHere...]), each - sentHere, 0)
                if n <= 0 { break }
                sentHere += n
            }
            close(c)
        }
        let read = await reader.value
        close(server)
        #expect(read == connections * each)
        try await Task.sleep(for: .milliseconds(300))

        let deltas = accountant.ingest(try #require(source.poll().value).observations)
        let mine = deltas.filter { $0.metadata.pid == getpid() && $0.metadata.interfaceName == "lo0" }
        let sent = mine.filter { $0.metadata.remote.port == port }.reduce(UInt64(0)) { $0 + $1.delta.txBytes }
        let received = mine.filter { $0.metadata.local.port == port }.reduce(UInt64(0)) { $0 + $1.delta.rxBytes }
        #expect(sent == UInt64(connections * each))
        #expect(received == UInt64(connections * each))
    }
}
