import Foundation
import Testing
@testable import SightglassEngine

/// Smoke tests against the real machine: the calls succeed and the values are sane.
/// They never assert a particular load, only what must be true on any supported Mac.
@Suite struct SystemSourceTests {
    @Test func cpuTicksCoverEveryCoreAndAdvance() throws {
        let source = SystemCPUSource()
        let first = try source.readCoreTicks()
        #expect(first.count == Int(Sysctl.integer("hw.logicalcpu") ?? 0))
        #expect(source.coreKinds.count == first.count)
        #expect(source.coreKinds.contains(.performance))
        usleep(120_000)
        let second = try source.readCoreTicks()
        let vitals = CPUCalculator.vitals(previous: first, current: second, kinds: source.coreKinds, load: source.loadAverage())
        let total = try #require(vitals.total.value)
        #expect(total >= 0 && total <= 1)
        #expect(vitals.loadAverage.count == 3)
    }

    @Test func memoryAddsUp() throws {
        let counters = try SystemMemorySource().readMemory()
        #expect(counters.totalBytes == UInt64(Sysctl.integer("hw.memsize") ?? 0))
        #expect(counters.pageSize == 16_384)
        let vitals = MemoryCalculator.vitals(current: counters, previousSwapUsed: nil, elapsedSeconds: 1)
        let used = try #require(vitals.usedBytes.value)
        let cached = try #require(vitals.cachedBytes.value)
        #expect(used > 0 && used < counters.totalBytes)
        #expect(used + cached <= counters.totalBytes)
        #expect(vitals.pressure.isAvailable)
    }

    @Test func networkHasLoopbackAndExactCounters() throws {
        let interfaces = try SystemNetworkSource().readInterfaces()
        let loopback = try #require(interfaces.first { $0.name == "lo0" })
        #expect(loopback.kind == .loopback)
        #expect(interfaces.filter(\.isPrimary).count <= 1)
        #expect(!interfaces.contains { $0.kind == .physical && !$0.name.hasPrefix("en") && !$0.name.hasPrefix("pdp") })
    }

    @Test func machineInfoIsFilledIn() {
        let machine = MachineInfo.current()
        #expect(machine.memoryBytes > 0)
        #expect(machine.coreCount == Int(Sysctl.integer("hw.logicalcpu") ?? 0))
        #expect(!machine.chip.isEmpty)
        #expect(machine.bootTime != nil)
    }

    @Test func processSweepSeesThisProcessAndAChild() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["5"]
        child.currentDirectoryURL = URL(fileURLWithPath: "/private/tmp")
        try child.run()
        defer { child.terminate() }
        usleep(50_000)

        let source = SystemProcessSource()
        let sweep = source.sweep()
        #expect(sweep.totalCount >= sweep.processes.count + sweep.unreadableCount)
        #expect(sweep.totalCount > 50)

        let me = try #require(sweep.processes.first { $0.pid == getpid() })
        #expect(!me.name.isEmpty)
        #expect(me.cpuTimeNanoseconds > 0)
        #expect(me.footprintBytes > 1_000_000)
        #expect(me.threadCount >= 1)

        let sleeper = try #require(sweep.processes.first { $0.pid == child.processIdentifier })
        #expect(sleeper.parentPid == getpid())
        #expect(sleeper.executablePath == "/bin/sleep")
        #expect(sleeper.arguments == ["sleep", "5"] || sleeper.arguments == ["/bin/sleep", "5"])
        #expect(sleeper.workingDirectory == "/private/tmp")
        #expect(sleeper.startTimeMicroseconds > sweep.takenAtMicroseconds - 5_000_000)

        #expect(source.counters(for: 2_000_000_000) == nil)   // a pid that cannot exist
        #expect(source.counters(for: getpid())?.pid == getpid())
    }

    @Test func cpuTimeIsInNanoseconds() throws {
        // Burn about 0.2 s of CPU and check the counter moved by about that much.
        let source = SystemProcessSource()
        let before = try #require(source.counters(for: getpid()))
        let end = Date().addingTimeInterval(0.2)
        var x: UInt64 = 1
        while Date() < end { for _ in 0..<10_000 { x = x &* 6364136223846793005 &+ 1442695040888963407 } }
        #expect(x != 0)
        let after = try #require(source.counters(for: getpid()))
        let burned = Double(after.cpuTimeNanoseconds - before.cpuTimeNanoseconds) / 1e9
        // The counter is the whole process's, and other tests run beside this one: allow from a
        // starved loop up to every core busy for the window. Mach ticks read as nanoseconds would
        // be about 42 times off on Apple silicon, well outside either bound.
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        #expect(burned > 0.02 && burned < 0.3 * cores + 0.5)
    }

    @Test func portScannerFindsAListenerWeOpen() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        try #require(fd >= 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(bound == 0)
        try #require(listen(fd, 1) == 0)
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        let port = UInt16(bigEndian: actual.sin_port)

        let source = SystemPortSource()
        let open = source.listeningPorts(includeUDP: false)
        let mine = try #require(open.first { $0.port == port && $0.pid == getpid() })
        #expect(mine.proto == "tcp")
        #expect(mine.addresses == ["127.0.0.1"])
        #expect(mine.isLocalOnly)

        close(fd)
        #expect(!source.listeningPorts(includeUDP: false).contains { $0.port == port && $0.pid == getpid() })
    }
}


@Suite struct PortGroupingTests {
    @Test func oneRowPerPortProtocolAndProcess() {
        let rows = ListeningPort.grouped([
            (1082, "tcp", "127.0.0.1", 73124, "MacPacketTunnel"),
            (1082, "tcp", "192.168.50.35", 73124, "MacPacketTunnel"),
            (1082, "tcp", "::1", 73124, "MacPacketTunnel"),
            (5432, "tcp", "::1", 1108, "postgres"),
            (5432, "tcp", "127.0.0.1", 1108, "postgres"),
            (5000, "tcp", "0.0.0.0", 920, "ControlCenter"),
            (5000, "tcp", "::", 920, "ControlCenter"),
        ])
        #expect(rows.count == 3)
        #expect(rows.map(\.port) == [1082, 5000, 5432])
        #expect(rows[0].addresses == ["127.0.0.1", "192.168.50.35", "::1"])
        #expect(!rows[0].isLocalOnly)          // reachable on 192.168.50.35
        #expect(rows[1].addresses == ["*"])
        #expect(!rows[1].isLocalOnly)
        #expect(rows[2].addresses == ["127.0.0.1", "::1"])
        #expect(rows[2].isLocalOnly)
    }

    @Test func mappedIPv4LoopbackIsLocalAndNoAddressIsNot() {
        // A dual-stack socket bound to the IPv4 loopback reports it as an IPv4-mapped address.
        let mapped = ListeningPort.grouped([(8080, "tcp", "::ffff:127.0.0.1", 7, "server")])
        #expect(mapped[0].isLocalOnly)
        let mixed = ListeningPort.grouped([(8080, "tcp", "::ffff:127.0.0.1", 7, "server"), (8080, "tcp", "::ffff:192.168.50.35", 7, "server")])
        #expect(!mixed[0].isLocalOnly)
        #expect(!ListeningPort(port: 8080, proto: "tcp", addresses: [], pid: 7, processName: "server").isLocalOnly)
    }

    @Test func differentProcessesOnOnePortStayApart() {
        let rows = ListeningPort.grouped([(80, "tcp", "127.0.0.1", 1, "a"), (80, "tcp", "127.0.0.2", 2, "b")])
        #expect(rows.count == 2)
    }
}
