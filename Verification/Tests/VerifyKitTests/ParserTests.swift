import Foundation
import Testing
@testable import VerifyKit

/// Reference-tool output captured on the M3 Pro (macOS 27.2.1) with host names, user names,
/// serial numbers and addresses replaced.
func fixture(_ name: String) throws -> String {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try String(contentsOf: url, encoding: .utf8)
}

@Suite struct MemoryParsers {
    @Test func vmStat() throws {
        let v = try #require(VMStat.parse(try fixture("vmstat.txt")))
        #expect(v.pageSize == 16_384)
        #expect(v.pages["Pages free"] == 994)
        #expect(v.pages["Anonymous pages"] == 349_120)
        // Activity Monitor: app = anonymous − purgeable; cached = file-backed + purgeable; used = app + wired + compressor.
        #expect(v.appBytes == Double((349_120 - 6_889) * 16_384))
        #expect(v.cachedBytes == Double((167_200 + 6_889) * 16_384))
        #expect(v.usedBytes == Double(((349_120 - 6_889) + 250_685 + 372_121) * 16_384))
        #expect(v.freeBytes == Double((994 + 1_012) * 16_384))
        #expect(v.pages["Pageins"] != nil && v.pages["Swapouts"] != nil)
    }

    @Test func swapAndLoad() throws {
        let text = try fixture("sysctl.txt")
        let s = try #require(SysctlText.swapUsage(text))
        #expect(s.total == 4096 * 1_048_576)
        #expect(abs(s.used - 2799.88 * 1_048_576) < 1)
        #expect(SysctlText.loadAverage(text) == [5.04, 4.42, 3.92])
        #expect(SysctlText.bootTime(text) == 1_795_852_664.455737)
    }

    @Test func binarySizes() {
        #expect(parseBinarySize("17G") == Double(17 * 1_073_741_824))
        #expect(parseBinarySize("4325M") == Double(4325 * 1_048_576))
        #expect(parseBinarySize("512K") == Double(512 * 1024))
        #expect(parseBinarySize("12") == 12)
        #expect(parseBinarySize("x") == nil)
    }

    @Test func footprintAndVmmap() throws {
        #expect(Footprint.parse(try fixture("footprint.txt")) == 2464 * 1024)
        #expect(Footprint.parseVmmap("Physical footprint:         2432K\nPhysical footprint (peak):  2480K") == Double(2432 * 1024))
        #expect(Footprint.parse("zsh [1]: 64-bit    Footprint: 1.5 GB (16384 bytes per page)") == 1.5 * 1_073_741_824)
    }
}

@Suite struct CPUParsers {
    @Test func topHeader() throws {
        let h = try #require(TopHeader.parseLast(try fixture("top-header.txt")))
        // The fixture holds two samples; the second is the one that covers a window.
        #expect(abs(h.user - 0.0844) < 1e-9)
        #expect(abs(h.system - 0.0672) < 1e-9)
        #expect(abs(h.idle - 0.8482) < 1e-9)
        #expect(h.loadAverage == [4.22, 4.01, 3.68])
        #expect(h.physMemWired == Double(4323 * 1_048_576))
        #expect(h.physMemCompressor == Double(5986 * 1_048_576))
        #expect(h.physMemUnused == Double(88 * 1_048_576))
    }

    @Test func topProcessesUsesLastSample() throws {
        let rows = TopProcesses.parseLast(try fixture("top-procs.txt"))
        #expect(rows.count == 5)
        #expect(rows.first == TopProcessRow(pid: 667, cpu: 43.8, power: 43.8))
        #expect(rows.contains(TopProcessRow(pid: 0, cpu: 36.0, power: 0.0)))
    }

    @Test func psTimes() throws {
        #expect(PS.time("0:01.23") == 1.23)
        #expect(PS.time("24:48.56") == 24 * 60 + 48.56)
        #expect(PS.time("123:45.67") == 123 * 60 + 45.67)
        #expect(PS.time("1:02:03") == 3_723)
        #expect(PS.time("2-01:00:00") == Double(2 * 86_400 + 3_600))
        #expect(PS.time("abc") == nil)
        let p = PS.parse(try fixture("ps.txt"))
        #expect(p[594]?.cpu == 8 * 60 + 58.61)
        #expect(p[594]?.rss == Double(17_200 * 1024))
    }

    @Test func cpuSharesFromTicks() {
        let a = [Ticks(user: 0, system: 0, idle: 0, nice: 0), Ticks(user: 0, system: 0, idle: 0, nice: 0)]
        let b = [Ticks(user: 30, system: 10, idle: 60, nice: 0), Ticks(user: 0, system: 0, idle: 90, nice: 10)]
        let s = CPUShares(from: a, to: b)
        #expect(s.perCore == [0.4, 0.1])
        #expect(abs(s.total - 0.25) < 1e-12)
        #expect(abs(s.user - 0.2) < 1e-12)     // nice counts as user
        #expect(abs(s.system - 0.05) < 1e-12)
        #expect(abs(s.busyCores - 0.5) < 1e-12)
    }
}

@Suite struct DiskParsers {
    @Test func df() throws {
        let rows = DF.parse(try fixture("df.txt"))
        #expect(rows.count == 2)
        #expect(rows[0].mountPoint == "/")
        #expect(rows[0].totalBytes == 482_797_652 * 1024)
        #expect(rows[0].availableBytes == 72_782_272 * 1024)
        #expect(rows[1].mountPoint == "/System/Volumes/Data")
    }

    @Test func diskutil() throws {
        let text = try fixture("diskutil-info.txt")
        #expect(DiskutilInfo.bytes(text, key: "Container Total Space") == 494_384_795_648)
        #expect(DiskutilInfo.bytes(text, key: "Container Free Space") == 74_525_884_416)
        #expect(DiskutilInfo.bytes(text, key: "Missing") == nil)
    }

    @Test func iostat() throws {
        #expect(IOStat.lastMiBPerSecond(try fixture("iostat.txt")) == 0.0)
        let two = "          disk0           disk4\n    KB/t  tps  MB/s     KB/t  tps  MB/s\n   10.0   5  1.50    4.0  1  0.25\n"
        #expect(IOStat.lastMiBPerSecond(two) == 1.75)
    }

    @Test func blockStorage() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><array>
        <dict><key>Statistics</key><dict><key>Bytes (Read)</key><integer>0</integer><key>Bytes (Write)</key><integer>0</integer></dict></dict>
        <dict><key>Statistics</key><dict><key>Bytes (Read)</key><integer>312768118784</integer><key>Bytes (Write)</key><integer>108684595200</integer></dict></dict>
        </array></plist>
        """
        let t = IORegBlockStorage.totals(plist)
        #expect(t?.read == 312_768_118_784)
        #expect(t?.written == 108_684_595_200)
    }
}

@Suite struct NetworkParsers {
    @Test func netstatInterfaces() throws {
        let n = NetstatIB.parse(try fixture("netstat-ib.txt"))
        #expect(n["lo0"] == InterfaceBytes(name: "lo0", received: 8_009_286_284, sent: 8_009_286_284))
        #expect(n["en0"] == InterfaceBytes(name: "en0", received: 5_407_267_424, sent: 1_423_179_202))
        #expect(n["utun7"]?.received == 459_636_438)
        // Counters above 2^32 are not truncated in netstat's output on this macOS.
        #expect(try #require(n["lo0"]).received > 4_294_967_296)
    }

    @Test func route() throws {
        let r = RouteGet.parse(try fixture("route.txt"))
        #expect(r.interface == "en0")
        #expect(r.gateway == "192.168.1.1")
    }

    @Test func nwiAndDNS() throws {
        #expect(ScutilNWI.interfaces(try fixture("nwi.txt")) == ["en0", "utun7"])
        // Resolver #1 is supplemental (scoped to the tunnel); the default resolver is #2.
        #expect(ScutilDNS.defaultServers(try fixture("scutil-dns.txt")) == ["127.0.0.1"])
    }

    @Test func tunnelRoutes() throws {
        let text = try fixture("netstat-rn.txt")
        let dest = NetstatRoutes.unscopedDestinations(text) { $0.hasPrefix("utun") }
        // The scoped default (flag I) is not counted; the split routes are.
        #expect(!dest.contains("default"))
        #expect(dest.contains("128.0/1") && dest.contains("1"))
        #expect(NetstatRoutes.coverage(dest) > 0.99)
        #expect(NetstatRoutes.coverage(["128.0/1"]) == 0.5)
        #expect(NetstatRoutes.coverage(["default"]) == 1)
        #expect(NetstatRoutes.unscopedDestinations(text) { $0 == "en0" } == ["default"])
    }

    @Test func listeners() throws {
        let lsof = LsofListen.parse(try fixture("lsof.txt"))
        #expect(lsof.contains(Listener(pid: 913, port: 54149, address: "*")))
        #expect(lsof.contains(Listener(pid: 98457, port: 57971, address: "127.0.0.1")))
        let net = NetstatListen.parse(try fixture("netstat-anv.txt"))
        #expect(net.count == 8)          // the ESTABLISHED row is left out
        #expect(net.contains { $0.listener == Listener(pid: 31161, port: 62252, address: "127.0.0.1") && $0.process == "claude" })
        #expect(net.contains { $0.listener.port == 53 && $0.process == "ir.pingoo.helper" })
        #expect(net.contains { $0.listener == Listener(pid: 89075, port: 6390, address: "*") })
    }

    @Test func ipv6Listeners() {
        let lsof = "COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME\npostgres 1108 user 7u IPv6 0x52 0t0 TCP [::1]:5432 (LISTEN)\n"
        #expect(LsofListen.parse(lsof) == [Listener(pid: 1108, port: 5432, address: "::1")])
        let netstat = "tcp6       0      0  ::1.5432               *.*                    LISTEN                 0            0  131072  131072         postgres:1108   00000 00000006 0000000000002687 00000000 00000800      1      0 000000\n"
        let n = NetstatListen.parse(netstat)
        #expect(n.first?.listener == Listener(pid: 1108, port: 5432, address: "::1"))
    }
}

@Suite struct PowerAndMachineParsers {
    @Test func pmset() throws {
        let b = try #require(PmsetBattery.parse(try fixture("pmset-batt.txt")))
        #expect(b.percent == 100 && b.state == "charged" && b.onAC)
        #expect(PmsetBattery.adapterWatts(try fixture("pmset-ac.txt")) == 68)
        let discharging = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t57%; discharging; 3:12 remaining present: true\n"
        let d = try #require(PmsetBattery.parse(discharging))
        #expect(d.percent == 57 && d.state == "discharging" && !d.onAC)
    }

    @Test func systemProfiler() throws {
        let text = try fixture("system-profiler-power.txt")
        #expect(SystemProfilerPower.value(text, "Maximum Capacity") == 93)
        #expect(SystemProfilerPower.value(text, "Cycle Count") == 211)
        #expect(SystemProfilerPower.value(text, "State of Charge (%)") == 100)
    }

    @Test func ioregPlist() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><array><dict>
        <key>CycleCount</key><integer>211</integer>
        <key>PowerTelemetryData</key><dict><key>SystemPowerIn</key><integer>5202</integer></dict>
        <key>PerformanceStatistics</key><dict><key>Device Utilization %</key><integer>7</integer></dict>
        </dict></array></plist>
        """
        let a = IORegPlist.array(plist)?.first
        #expect(IORegPlist.number(a, "CycleCount") == 211)
        #expect(IORegPlist.number(a, "PowerTelemetryData", "SystemPowerIn") == 5202)
        #expect(IORegPlist.number(a, "PerformanceStatistics", "Device Utilization %") == 7)
        #expect(IORegPlist.number(a, "Missing") == nil)
    }

    @Test func swVers() throws {
        #expect(SwVers.productVersion(try fixture("swvers.txt")) == "27.2.1")
        let s = SysctlText.values("hw.model: Mac15,6\nmachdep.cpu.brand_string: Apple M3 Pro\n")
        #expect(s["hw.model"] == "Mac15,6" && s["machdep.cpu.brand_string"] == "Apple M3 Pro")
    }
}

@Suite struct SightglassTextParser {
    @Test func vitalsText() {
        let text = """
        Sightglass 0.1.0-dev · MacBook Pro · M3 Pro · 18 GB · macOS 27.2.1 · up 13 h 2 m

        CPU       18%   user 11%  system 7%   load 4.74 3.74 3.52
                  performance 21%  efficiency 16%   5 performance + 6 efficiency cores
        Memory    81%   14.6 GB of 18 GB   pressure normal   swap 2.8 GB
                  app 5.1 GB  wired 3.8 GB  compressed 5.7 GB  cached 2.5 GB
        GPU       23%   1.2 GB in use
        Network   ↓ 5 KB/s  ↑ 3 KB/s   Wi-Fi (en0)
        Disk      460 GB, free 75.1 GB · ≈ 3.3 GB more can be purged   read 6.5 MB/s  write 1.8 MB/s
        Power     14.2 W   battery 100% · on AC   adapter 68.0 W   health 90% · 211 cycles
        Thermal   67 °C   fans 2,322 · 2,495 rpm   state nominal
        """
        let v = VitalsTextValues.parse(text).values
        #expect(v["cpu.total"] == "18" && v["cpu.user"] == "11" && v["cpu.system"] == "7")
        #expect(v["memory.used"] == "14.6 GB" && v["memory.total"] == "18 GB" && v["memory.pressure"] == "normal")
        #expect(v["memory.cached"] == "2.5 GB")
        #expect(v["disk.free"] == "75.1 GB" && v["disk.total"] == "460 GB" && v["disk.purgeable"] == "3.3 GB")
        #expect(v["battery.adapter"] == "68.0" && v["battery.health"] == "90" && v["battery.cycles"] == "211")
        #expect(v["thermal.cpu"] == "67")
        #expect(bytesFromText("14.6 GB") == 14.6 * 1_073_741_824)
    }
}

@Suite struct Aggregation {
    @Test func summaryRule() {
        var obs: [Observation] = []
        for d in [0.001, 0.002, 0.003, 0.03] {   // one round of four outside ±0.02
            obs.append(Observation("x", reference: "r", unit: .percentPoints, sightglass: 0.5 + d, ref: 0.5, tolerance: 0.02))
        }
        let s = Stats.summarize(obs, phase: "idle")[0]
        #expect(s.rounds == 4 && s.passedRounds == 3)
        #expect(!s.passed)          // 75% < 90%
        #expect(abs((s.worstDifference ?? 0) - 0.03) < 1e-12)
        obs.removeLast()
        #expect(Stats.summarize(obs, phase: "idle")[0].passed)
    }

    @Test func bracket() {
        let inside = Observation("b", reference: "r", unit: .bytes, sightglass: 5, ref: 6, tolerance: 0, bracket: 4...6)
        #expect(inside.difference == 0 && inside.passed)
        let outside = Observation("b", reference: "r", unit: .bytes, sightglass: 8, ref: 6, tolerance: 1, bracket: 4...6)
        #expect(outside.difference == 2 && !outside.passed)
    }

    @Test func textComparison() {
        #expect(Observation.text("t", reference: "r", sightglass: "en0", ref: "en0").passed)
        #expect(!Observation.text("t", reference: "r", sightglass: "false", ref: "true").passed)
    }

    @Test func spearman() {
        #expect(Verifier.spearman([(1, 10), (2, 20), (3, 30), (4, 40)]) == 1)
        #expect(Verifier.spearman([(1, 40), (2, 30), (3, 20), (4, 10)]) == -1)
        #expect(Verifier.spearman([(1, 1)]) == nil)
    }
}

@Suite struct DiskUnits {
    @Test func purgeableInMegabytesIsNotGigabytes() {
        #expect(Verifier.decimalGB("482 MB") == 0.482)
        #expect(Verifier.decimalGB("12.8 GB") == 12.8)
        #expect(Verifier.decimalGB("1.2 TB") == 1_200)
        #expect(Verifier.decimalGB("x") == nil)
    }
}
