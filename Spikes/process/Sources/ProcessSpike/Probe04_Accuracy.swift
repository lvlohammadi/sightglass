import Darwin
import Foundation

/// Child mode: `ProcessSpike --burn <percent> <seconds> <megabytes>`.
/// Spins `percent`% of each 100 ms slice and keeps `megabytes` of touched (dirty) memory.
func burnMain(percent: Int, seconds: Int, megabytes: Int) -> Never {
    let bytes = megabytes << 20
    let mem = UnsafeMutableRawPointer.allocate(byteCount: max(bytes, 1), alignment: 16384)
    var i = 0
    while i < bytes { mem.storeBytes(of: UInt8(truncatingIfNeeded: i &+ 1), toByteOffset: i, as: UInt8.self); i += 4096 }
    let clock = ContinuousClock()
    let end = clock.now + .seconds(seconds)
    var x: UInt64 = 1
    while clock.now < end {
        let sliceEnd = clock.now + .milliseconds(percent)
        while clock.now < sliceEnd { x = x &* 6364136223846793005 &+ 1442695040888963407 }
        if percent < 100 { usleep(useconds_t((100 - percent) * 1000)) }
    }
    _ = mem.load(as: UInt8.self)
    exit(x == 0 ? 1 : 0)
}

private func parseTopMem(_ s: String) -> Double? {
    // "1009K", "203M+", "1.2G-", "8192B"
    var t = s.trimmingCharacters(in: CharacterSet(charactersIn: "+- "))
    guard let unit = t.last else { return nil }
    let mult: Double
    switch unit {
    case "B": mult = 1; t.removeLast()
    case "K": mult = 1024; t.removeLast()
    case "M": mult = 1024 * 1024; t.removeLast()
    case "G": mult = 1024 * 1024 * 1024; t.removeLast()
    default: mult = 1
    }
    return Double(t).map { $0 * mult }
}

/// Last row for `pid` in `top -l 2 ... -stats pid,cpu,mem` output.
private func parseTop(_ out: String, pid: pid_t) -> (cpu: Double, mem: Double, memText: String)? {
    var last: (Double, Double, String)?
    for line in out.split(separator: "\n") {
        let cols = line.split(separator: " ", omittingEmptySubsequences: true)
        if cols.count >= 3, cols[0] == "\(pid)", let cpu = Double(cols[1]), let mem = parseTopMem(String(cols[2])) {
            last = (cpu, mem, String(cols[2]))
        }
    }
    return last
}

private func compare(label: String, child: Process) {
    let pid = child.processIdentifier
    sleepMs(1200)  // let it reach steady state
    let clock = ContinuousClock()
    guard let a = rusageV6(pid) else { unavailable("accuracy \(label)", "rusage failed: \(errnoString())"); return }
    let ta = clock.now
    // top blocks ~3 s: sample 1 at launch (CPU invalid), sample 2 three seconds later.
    let top = run("/usr/bin/top", ["-l", "2", "-s", "3", "-pid", "\(pid)", "-stats", "pid,cpu,mem"])
    guard let b = rusageV6(pid) else { unavailable("accuracy \(label)", "rusage failed: \(errnoString())"); return }
    let tb = clock.now
    let wallNs = ms(tb - ta) * 1e6
    let cpuNs = Double(machToNs((b.ri_user_time + b.ri_system_time) - (a.ri_user_time + a.ri_system_time)))
    let ours = cpuNs / wallNs * 100
    print("[\(label)] pid \(pid), our window \(f(wallNs / 1e6, 0)) ms")
    print("  rusage delta CPU = \(f(ours, 2))%   footprint = \(b.ri_phys_footprint) B (\(f(Double(b.ri_phys_footprint) / 1048576, 2)) MiB)  resident = \(f(Double(b.ri_resident_size) / 1048576, 2)) MiB")
    if let top, let t = parseTop(top.out, pid: pid) {
        print("  top 2nd sample   = \(f(t.cpu, 2))%   MEM = \(t.memText) (\(f(t.mem / 1048576, 2)) MiB)   [top took \(f(top.wallMs, 0)) ms]")
        print("  DIFF cpu = \(f(ours - t.cpu, 2)) percentage points; mem = \(f((Double(b.ri_phys_footprint) - t.mem) / 1048576, 3)) MiB (\(f((Double(b.ri_phys_footprint) - t.mem) / max(t.mem, 1) * 100, 2))%)")
    } else {
        unavailable("top comparison", "could not run or parse /usr/bin/top")
    }
    if let fp = run("/usr/bin/footprint", ["\(pid)"]) {
        let lines = fp.out.split(separator: "\n").filter { $0.contains("phys_footprint") || $0.contains("Footprint:") || $0.hasPrefix("TOTAL") || $0.contains("TOTAL") }
        print("  footprint(1) [exit \(fp.status), \(f(fp.wallMs, 0)) ms]: " + (lines.isEmpty ? "(no footprint lines; first 200 chars) \(fp.out.prefix(200))" : lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " | ")))
    } else {
        unavailable("footprint(1)", "/usr/bin/footprint not present")
    }
}

/// 4. Accuracy: rusage delta vs top for children we control.
func probeAccuracy() {
    header("4. Accuracy vs top / footprint")
    if let yes = spawnChild("/usr/bin/yes", []) {
        compare(label: "yes > /dev/null (100% one core)", child: yes)
        yes.terminate(); yes.waitUntilExit()
    } else { unavailable("yes child", "spawn failed") }

    let me = CommandLine.arguments[0]
    let exe = me.hasPrefix("/") ? me : FileManager.default.currentDirectoryPath + "/" + me
    if let burn = spawnChild(exe, ["--burn", "35", "12", "200"]) {
        compare(label: "duty-cycle child 35% + 200 MiB dirty", child: burn)
        burn.terminate(); burn.waitUntilExit()
    } else { unavailable("burn child", "spawn failed for \(exe)") }
}
