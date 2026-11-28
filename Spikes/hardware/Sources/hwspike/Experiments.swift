import CPrivate
import Foundation
import IOKit
import Metal

// Longer experiments. Not part of the default run: `hwspike netwrap power load gpuload ioscan`.

func busyThreads(_ n: Int, seconds: Double, qos: QualityOfService) -> DispatchGroup {
    let group = DispatchGroup()
    for _ in 0..<n {
        group.enter()
        let t = Thread {
            let end = Date().addingTimeInterval(seconds)
            var x: UInt64 = 1
            while Date() < end { for _ in 0..<20_000 { x = x &* 6364136223846793005 &+ 1442695040888963407 } }
            if x == 0 { print("") }
            group.leave()
        }
        t.qualityOfService = qos
        t.start()
    }
    return group
}

private func runTool(_ path: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = Pipe()
    do { try p.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// ------------------------------------------------------------------ A. 32-bit wrap and quantisation on lo0
func experimentNetWrap() {
    section("EXPERIMENT netwrap: 32-bit wrap + byte-counter quantisation, using loopback traffic")
    var buf: [UInt8] = []
    func lo0() -> (InterfaceCounters?, InterfaceCounters?) {
        (readInterfaces64(buffer: &buf).first { $0.name == "lo0" }, readInterfaces32().first { $0.name == "lo0" })
    }
    func netstatLo0() -> String {
        runTool("/usr/sbin/netstat", ["-ibn", "-I", "lo0"]).split(separator: "\n").dropFirst().first.map(String.init) ?? "?"
    }
    let (b64, b32) = lo0()
    guard let b64, let b32 else {
        unavailable("lo0 counters", "not found")
        return
    }
    print("  before: 64-bit rx=\(b64.rxBytes) pkts=\(b64.rxPackets) | 32-bit rx=\(b32.rxBytes) pkts=\(b32.rxPackets)")
    print("  netstat -ibn -I lo0 (columns: Name Mtu Network Address Ipkts Ierrs Ibytes Opkts Oerrs Obytes): \(netstatLo0())")

    let limit: UInt64 = 1 << 32
    let toSend: UInt64 = b64.rxBytes < limit ? (limit - b64.rxBytes) + 300 * 1_048_576 : 600 * 1_048_576
    print("  sending \(toSend / 1_048_576) MiB over TCP 127.0.0.1 …")

    let server = socket(AF_INET, SOCK_STREAM, 0)
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    addr.sin_port = 0
    let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard server >= 0, bound == 0, listen(server, 1) == 0 else {
        unavailable("loopback listener", errnoString())
        return
    }
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &len) } }
    let done = DispatchSemaphore(value: 0)
    Thread {
        let c = accept(server, nil, nil)
        var sink = [UInt8](repeating: 0, count: 1 << 20)
        while read(c, &sink, sink.count) > 0 {}
        close(c)
        done.signal()
    }.start()
    let client = socket(AF_INET, SOCK_STREAM, 0)
    let connected = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(client, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard connected == 0 else {
        unavailable("loopback connect", errnoString())
        return
    }
    let chunk = [UInt8](repeating: 0, count: 1 << 20)
    var sent: UInt64 = 0
    let clock = ContinuousClock()
    let t0 = clock.now
    while sent < toSend {
        let n = write(client, chunk, chunk.count)
        if n <= 0 { break }
        sent += UInt64(n)
    }
    close(client)
    done.wait()
    close(server)
    let secs = durationUs(clock.now - t0) / 1e6
    print(String(format: "  sent %llu bytes in %.2f s", sent, secs))

    let (a64, a32) = lo0()
    guard let a64, let a32 else { return }
    print("  after:  64-bit rx=\(a64.rxBytes) pkts=\(a64.rxPackets) | 32-bit rx=\(a32.rxBytes) pkts=\(a32.rxPackets)")
    print("  netstat -ibn -I lo0: \(netstatLo0())")
    print("  64-bit delta = \(a64.rxBytes &- b64.rxBytes) (sent \(sent)); 32-bit delta (wrapping subtract as UInt32) = \(UInt32(truncatingIfNeeded: a32.rxBytes) &- UInt32(truncatingIfNeeded: b32.rxBytes))")
    print("  64-bit value exceeds 2^32: \(a64.rxBytes > limit); 32-bit value == low 32 bits of 64-bit value: \(a32.rxBytes == UInt64(UInt32(truncatingIfNeeded: a64.rxBytes)))")
    print("  rx % 1024 → 64-bit: \(a64.rxBytes % 1024), 32-bit: \(a32.rxBytes % 1024)")
    if let m = readInterfaceMIB(index: a64.index) {
        print("  IFMIB_IFDATA lo0 rx=\(m.rxBytes) (exceeds 2^32: \(m.rxBytes > limit), rx % 1024 = \(m.rxBytes % 1024))")
    }
}

// ------------------------------------------------------------------ B. power telemetry cadence
func experimentPowerCadence() {
    section("EXPERIMENT power: update cadence of AppleSmartBattery PowerTelemetryData vs SMC power keys")
    let battery = ioService(matchingClass: "AppleSmartBattery")
    defer { if battery != 0 { IOObjectRelease(battery) } }
    let smc = SMC()
    print("  phases: 12 s idle, 12 s with 5 busy P-core threads, 12 s idle. One line per second.")
    print("  " + pad("t", 4) + pad("phase", 6) + pad("SystemLoad", 11) + pad("SysPowerIn", 11) + pad("BattPower", 10) + pad("UpdateTime", 12) + pad("PSTR", 8) + pad("PDTR", 8) + pad("PPBR", 8) + pad("PHPC", 8) + pad("PZC0", 8) + "PP0C")
    var lastLoad: Int64 = -1, changes = 0
    var load: DispatchGroup?
    for t in 0..<36 {
        if t == 12 { load = busyThreads(5, seconds: 12, qos: .userInteractive) }
        let phase = (12..<24).contains(t) ? "LOAD" : "idle"
        var sl: Int64 = -1, spi: Int64 = -1, bp: Int64 = -1, ut: Int64 = -1
        if battery != 0, let pt = ioProperty(battery, "PowerTelemetryData") as? [String: Any] {
            sl = signed(pt["SystemLoad"]) ?? -1
            spi = signed(pt["SystemPowerIn"]) ?? -1
            bp = signed(pt["BatteryPower"]) ?? -1
            ut = signed(ioProperty(battery, "UpdateTime")) ?? -1
        }
        if sl != lastLoad {
            if lastLoad != -1 { changes += 1 }
            lastLoad = sl
        }
        func k(_ key: String) -> String { String(format: "%.2f", smc?.read(key)?.number ?? .nan) }
        print("  " + pad("\(t)", 4) + pad(phase, 6) + pad("\(sl)", 11) + pad("\(spi)", 11) + pad("\(bp)", 10) + pad("\(ut)", 12) + pad(k("PSTR"), 8) + pad(k("PDTR"), 8) + pad(k("PPBR"), 8) + pad(k("PHPC"), 8) + pad(k("PZC0"), 8) + k("PP0C"))
        usleep(1_000_000)
    }
    load?.wait()
    print("  PowerTelemetryData.SystemLoad changed \(changes) times in 36 s")
}

// ------------------------------------------------------------------ C. which sensors follow P-core and E-core load
private func topRisers(_ before: [String: Double], _ after: [String: Double], count: Int) -> String {
    after.compactMap { k, v -> (String, Double)? in before[k].map { (k, v - $0) } }
        .sorted { $0.1 > $1.1 }.prefix(count)
        .map { String(format: "%@ %+.1f", $0.0, $0.1) }.joined(separator: ", ")
}

private func snapshotSMC(_ smc: SMC, _ keys: [String]) -> [String: Double] {
    var out: [String: Double] = [:]
    for k in keys { if let n = smc.read(k)?.number { out[k] = n } }
    return out
}

private func snapshotHID(_ r: HIDTemperatureReader) -> [String: Double] {
    var out: [String: Double] = [:]
    for (i, name) in r.names.enumerated() { if let v = r.read(i) { out["\(name)#\(i)"] = v } }
    return out
}

func experimentLoadResponse() {
    section("EXPERIMENT load: which temperature / power sensors follow P-core load and E-core load")
    guard let smc = SMC(), let hid = HIDTemperatureReader() else {
        unavailable("SMC or HID", "could not open")
        return
    }
    let tKeys = smc.floatKeys(prefix: "T"), pKeys = smc.floatKeys(prefix: "P")
    print("  \(tKeys.count) SMC T* flt keys, \(pKeys.count) SMC P* flt keys, \(hid.services.count) HID sensors")
    func snap() -> ([String: Double], [String: Double], [String: Double]) { (snapshotSMC(smc, tKeys), snapshotSMC(smc, pKeys), snapshotHID(hid)) }

    usleep(3_000_000)
    let base = snap()
    let pLoad = busyThreads(5, seconds: 14, qos: .userInteractive)
    usleep(12_000_000)
    let underP = snap()
    pLoad.wait()
    print("  --- 5 threads at .userInteractive (P cores), after 12 s")
    print("    SMC T* top risers (°C): " + topRisers(base.0, underP.0, count: 30))
    print("    SMC P* top risers (W):  " + topRisers(base.1, underP.1, count: 14))
    print("    HID top risers (°C):    " + topRisers(base.2, underP.2, count: 24))

    usleep(15_000_000)
    let base2 = snap()
    let eLoad = busyThreads(6, seconds: 14, qos: .background)
    usleep(12_000_000)
    let underE = snap()
    eLoad.wait()
    print("  --- 6 threads at .background (E cores), after 12 s (baseline re-taken after 15 s cool-down)")
    print("    SMC T* top risers (°C): " + topRisers(base2.0, underE.0, count: 30))
    print("    SMC P* top risers (W):  " + topRisers(base2.1, underE.1, count: 14))
    print("    HID top risers (°C):    " + topRisers(base2.2, underE.2, count: 24))
    print("    SMC T* that FELL most under E load (cooling P cores): " + topRisers(underE.0, base2.0, count: 10))
}

// ------------------------------------------------------------------ D. GPU load with a Metal compute kernel
final class GPUBurner {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLComputePipelineState
    let buffer: MTLBuffer
    let count = 1 << 22

    init?() {
        guard let d = MTLCreateSystemDefaultDevice() ?? MTLCopyAllDevices().first, let q = d.makeCommandQueue() else { return nil }
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void burn(device float *buf [[buffer(0)]], uint id [[thread_position_in_grid]]) {
            float x = buf[id] + float(id & 1023u) * 0.001f;
            for (int i = 0; i < 600; i++) { x = sin(x) * 1.0001f + cos(x * 0.5f); }
            buf[id] = x;
        }
        """
        guard let lib = try? d.makeLibrary(source: source, options: nil), let fn = lib.makeFunction(name: "burn"),
              let p = try? d.makeComputePipelineState(function: fn),
              let b = d.makeBuffer(length: count * MemoryLayout<Float>.stride, options: .storageModePrivate) else { return nil }
        device = d
        queue = q
        pipeline = p
        buffer = b
    }

    func run(seconds: Double) -> Int {
        let end = Date().addingTimeInterval(seconds)
        var passes = 0
        while Date() < end {
            guard let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { break }
            enc.setComputePipelineState(pipeline)
            enc.setBuffer(buffer, offset: 0, index: 0)
            let w = pipeline.threadExecutionWidth
            enc.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: w, height: 1, depth: 1))
            enc.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
            passes += 1
        }
        return passes
    }
}

func experimentGPULoad() {
    section("EXPERIMENT gpuload: GPU counters under a Metal compute load")
    guard let burner = GPUBurner() else {
        unavailable("Metal compute", "no device or shader compile failed")
        return
    }
    print("  Metal device: \(burner.device.name)")
    guard let sub = IOReportSubscription(
        groups: [("Energy Model", nil), ("GPU Stats", "GPU Performance States")],
        keep: { group, _, name in group != "Energy Model" || ["GPU Energy", "CPU Energy", "GPU", "ANE", "DRAM"].contains(name) }) else {
        unavailable("IOReport", "subscription failed")
        return
    }
    let smc = SMC(), hid = HIDTemperatureReader()
    let tKeys = smc?.floatKeys(prefix: "T") ?? [], pKeys = smc?.floatKeys(prefix: "P") ?? []
    let acc = ioService(matchingClass: "IOAccelerator")
    defer { if acc != 0 { IOObjectRelease(acc) } }
    let table = (readDVFSTable("voltage-states9") ?? []).filter { $0.hz > 0 }
    let clock = ContinuousClock()

    func window(_ label: String, seconds: Double, work: () -> Void) {
        guard let s0 = sub.sample() else { return }
        let t0 = clock.now
        work()
        guard let s1 = sub.sample(), let delta = IOReportCreateSamplesDelta(s0, s1, nil) else { return }
        let dt = durationUs(clock.now - t0) / 1e6
        print(String(format: "  --- %@ (%.2f s)", label, dt))
        for ch in decodeIOReport(delta) {
            if ch.format == 1 {
                let w = energyToJoules(ch.value, unit: ch.unit).map { String(format: "%.3f W", $0 / dt) } ?? "-"
                print("    " + pad(ch.name, 12) + pad("[\(ch.unit)]", 6) + "Δ=\(ch.value) → \(w)")
            } else {
                let total = ch.states.reduce(Int64(0)) { $0 + $1.1 }
                let active = ch.states.filter { $0.0 != "OFF" && $0.0 != "IDLE" }
                let activeTotal = active.reduce(Int64(0)) { $0 + $1.1 }
                var hz = 0.0
                if activeTotal > 0 { for (i, s) in active.enumerated() where i < table.count { hz += Double(table[i].hz) * Double(s.1) / Double(activeTotal) } }
                let line = ch.states.filter { $0.1 > 0 }.map { String(format: "%@=%.1f%%", $0.0, 100 * Double($0.1) / Double(max(total, 1))) }.joined(separator: " ")
                print("    \(ch.name): \(line)")
                print(String(format: "      → GPU active %.1f%%, avg active freq %.0f MHz", 100 * Double(activeTotal) / Double(max(total, 1)), hz / 1e6))
            }
        }
        if acc != 0, let g = readGPUStats(acc) {
            print("    IOAccelerator at end of window: Device=\(g.deviceUtilization)% Renderer=\(g.rendererUtilization)% Tiler=\(g.tilerUtilization)% inUse=\(g.inUseSystemMemory / 1_048_576) MiB")
        }
    }

    let baseT = smc.map { snapshotSMC($0, tKeys) } ?? [:], baseP = smc.map { snapshotSMC($0, pKeys) } ?? [:]
    let baseH = hid.map { snapshotHID($0) } ?? [:]
    window("idle", seconds: 3) { usleep(3_000_000) }
    var midStats: [GPUStats] = []
    window("Metal compute load", seconds: 12) {
        let sampler = Thread {
            for _ in 0..<5 {
                usleep(2_000_000)
                let a = ioService(matchingClass: "IOAccelerator")
                if a != 0, let g = readGPUStats(a) { print("    mid-load IOAccelerator: Device=\(g.deviceUtilization)% Renderer=\(g.rendererUtilization)% Tiler=\(g.tilerUtilization)%") }
                IOObjectRelease(a)
            }
        }
        sampler.start()
        let passes = burner.run(seconds: 12)
        print("    (\(passes) compute passes)")
        _ = midStats
    }
    midStats.removeAll()
    if let smc {
        print("    SMC T* top risers after GPU load (°C): " + topRisers(baseT, snapshotSMC(smc, tKeys), count: 30))
        print("    SMC P* top risers after GPU load (W):  " + topRisers(baseP, snapshotSMC(smc, pKeys), count: 14))
    }
    if let hid { print("    HID top risers after GPU load (°C):    " + topRisers(baseH, snapshotHID(hid), count: 16)) }
}

// ------------------------------------------------------------------ E. is any other energy/power channel alive?
func experimentIOReportScan() {
    section("EXPERIMENT ioscan: every IOReport group, which energy/power-like simple channels advance under CPU load")
    guard let all = IOReportCopyAllChannels(0, 0), let list = (all as NSDictionary)["IOReportChannels"] as? [NSDictionary] else {
        unavailable("IOReportCopyAllChannels", "nil")
        return
    }
    var groupNames: [String] = []
    var seen = Set<String>()
    for ch in list {
        let g = (IOReportChannelGetGroup(ch as CFDictionary) as String?) ?? ""
        if seen.insert(g).inserted { groupNames.append(g) }
    }
    print("  \(groupNames.count) groups: \(groupNames.sorted().joined(separator: " | "))")
    var subs: [(String, IOReportSubscription)] = []
    var failed: [String] = []
    for g in groupNames {
        if let s = IOReportSubscription(groups: [(g, nil)]) { subs.append((g, s)) } else { failed.append(g) }
    }
    print("  subscribed to \(subs.count) groups; failed: \(failed)")
    let first = subs.map { ($0.0, $0.1.sample()) }
    busyThreads(5, seconds: 3, qos: .userInteractive).wait()
    let second = subs.map { $0.1.sample() }
    var units: [String: Int] = [:]
    let energyUnits: Set<String> = ["mJ", "uJ", "nJ", "pJ", "J", "mW", "uW", "W", "mWh", "uWh", "mA", "uA", "mV"]
    for (i, (g, s0)) in first.enumerated() {
        guard let s0, let s1 = second[i], let d = IOReportCreateSamplesDelta(s0, s1, nil) else {
            print("  group \(g): sample failed")
            continue
        }
        var advancing: [String] = [], zero = 0
        for ch in decodeIOReport(d) where ch.format == 1 {
            units[ch.unit, default: 0] += 1
            guard energyUnits.contains(ch.unit) else { continue }
            if ch.value != 0 { advancing.append("\(ch.subgroup.isEmpty ? "" : ch.subgroup + "/")\(ch.name)[\(ch.unit)] Δ=\(ch.value)") } else { zero += 1 }
        }
        if !advancing.isEmpty || zero > 0 {
            print("  group \"\(g)\": \(advancing.count) advancing, \(zero) zero-delta energy/power-unit channels")
            if !advancing.isEmpty { print("    " + advancing.prefix(40).joined(separator: "; ")) }
        }
    }
    // PMP has unlabelled power-ish channels: show them raw.
    for sg in ["Power", "AGX", "EACC0", "PACC0"] {
        guard let sub = IOReportSubscription(groups: [("PMP", sg)]), let s0 = sub.sample() else { continue }
        busyThreads(5, seconds: 2, qos: .userInteractive).wait()
        guard let s1 = sub.sample(), let d = IOReportCreateSamplesDelta(s0, s1, nil) else { continue }
        let raw = decodeIOReport(s1)
        for (i, ch) in decodeIOReport(d).enumerated() {
            if ch.format == 1 {
                print("  PMP/\(sg) \(ch.name) unit='\(ch.unit)' format=simple raw=\(i < raw.count ? raw[i].value : -1) Δ(2 s)=\(ch.value)")
            } else {
                let total = ch.states.reduce(Int64(0)) { $0 + $1.1 }
                print("  PMP/\(sg) \(ch.name) unit='\(ch.unit)' format=\(ch.format) states=\(ch.states.count) total Δ=\(total): " + ch.states.filter { $0.1 > 0 }.prefix(8).map { "\($0.0)=\($0.1)" }.joined(separator: " "))
            }
        }
    }
    print("  unit labels seen on simple channels: " + units.sorted { $0.value > $1.value }.map { "'\($0.key)':\($0.value)" }.joined(separator: " "))
}
