import Foundation
import SightglassEngine

extension Verifier {
    /// `sightglass vitals --json` against references read before, during and after its window.
    func vitalsRound() {
        let I = options.vitalsInterval
        // Before the window: slowly changing values, bracketed by a second read afterwards.
        let preVM = sh("/usr/bin/vm_stat")
        let preSys = sh("/usr/sbin/sysctl", "vm.swapusage", "vm.loadavg", "kern.memorystatus_vm_pressure_level")
        let preNet = sh("/usr/sbin/netstat", "-ib")
        let preBlk = sh("/usr/sbin/ioreg", "-r", "-c", "IOBlockStorageDriver", "-a")
        let preDF = sh("/bin/df", "-k", "/")

        // The window: Sightglass (JSON and text, side by side), top and iostat over the same seconds.
        let pBefore = loadCoreCounters(load?.cpuPids ?? []), eBefore = loadCoreCounters(load?.efficiencyPids ?? [])
        let sg = RunningCommand(options.sightglass, ["vitals", "--sample", "--json", "--interval", String(I)])
        let sgText = RunningCommand(options.sightglass, ["vitals", "--sample", "--interval", String(I)])
        let top = RunningCommand("/usr/bin/top", ["-l", "2", "-s", String(I), "-n", "0"])
        let iostat = RunningCommand("/usr/sbin/iostat", ["-d", "-K", "-w", String(I), "-c", "2"])
        let r = sg.wait()
        let pAfter = loadCoreCounters(load?.cpuPids ?? []), eAfter = loadCoreCounters(load?.efficiencyPids ?? [])

        // Straight after, most volatile first.
        let postVM = sh("/usr/bin/vm_stat")
        let postSys = sh("/usr/sbin/sysctl", "vm.swapusage", "vm.loadavg", "kern.memorystatus_vm_pressure_level")
        let postNet = sh("/usr/sbin/netstat", "-ib")
        let postBlk = sh("/usr/sbin/ioreg", "-r", "-c", "IOBlockStorageDriver", "-a")
        let postDF = sh("/bin/df", "-k", "/")
        let gpuReg = sh("/usr/sbin/ioreg", "-r", "-c", "IOAccelerator", "-d", "1", "-a")
        let batt = sh("/usr/bin/pmset", "-g", "batt")
        let ac = sh("/usr/bin/pmset", "-g", "ac")
        let battReg = sh("/usr/sbin/ioreg", "-r", "-n", "AppleSmartBattery", "-a")
        let route = sh("/sbin/route", "-n", "get", "default")
        let nwi = sh("/usr/sbin/scutil", "--nwi")
        let dns = sh("/usr/sbin/scutil", "--dns")
        let routes = sh("/usr/sbin/netstat", "-rn", "-f", "inet")
        let volume = Native.volume("/")
        let topR = top.wait(), iostatR = iostat.wait(), textR = sgText.wait()

        guard let j = JSONValue.parse(r.output), r.status == 0 else {
            note("sightglass vitals failed: status \(r.status) \(r.error.prefix(200))")
            return
        }

        // Sightglass's window sits in the middle of its run: start-up before the first sample and
        // the second sample plus encoding after it take about the same time.
        let center = (r.started + r.ended) / 2
        let w = Double(I) + 0.03
        // Sightglass's window starts somewhere between its launch and (exit − window); each reference is the
        // bracket over five placements across that range, measured for this round.
        windowPlacements = Self.placements(started: r.started, ended: r.ended, interval: Double(I))
        // When the output states each feed's window (wall clock, microseconds), use it exactly.
        stated = Self.statedWindows(j)
        let placements = (stated["cpu"].map(Self.jittered) ?? windowPlacements).compactMap { recorder.shares(from: $0.start, to: $0.end) }
        let window = (center - w / 2, center + w / 2)
        cpuChecks(j, refs: placements, top: TopHeader.parseLast(topR.output), preSys: preSys.output, postSys: postSys.output)
        memoryChecks(j, pre: VMStat.parse(preVM.output), post: VMStat.parse(postVM.output), preSys: preSys, postSys: postSys)
        networkChecks(j, pre: preNet, post: postNet, route: route.output, nwi: nwi.output, dns: dns.output, routes: routes.output)
        sameWindowRates(j, window: window)
        diskChecks(j, preBlk: preBlk, postBlk: postBlk, preDF: preDF.output, postDF: postDF.output, iostat: iostatR.output, volume: volume)
        // Sightglass reads the GPU at its second sample, which lies between launch + interval and exit.
        var sampleB = (r.started + Double(I) + r.ended) / 2, sampleSlack = (r.ended - r.started - Double(I)) / 2 + 0.02
        if let gpuRead = stated["gpu"]?.end { sampleB = gpuRead; sampleSlack = 0.02 }
        gpuChecks(j, ioreg: gpuReg.output, sampleTime: sampleB, slack: sampleSlack)
        batteryChecks(j, pmset: batt.output, ac: ac.output, ioreg: battReg.output)
        thermalChecks(j)
        frequencyChecks(j, before: pBefore, after: pAfter, eBefore: eBefore, eAfter: eAfter)
        textVersusJSON(text: textR.output, json: j)

        lastVitalsTotal = j["cpu"]["total"].reading
        lastVitalsPower = j["battery"]["systemPowerWatts"].reading
        remember("cpuTemperature", j["thermal"]["cpuTemperatureCelsius"].reading)
        remember("systemPower", lastVitalsPower)
    }

    // MARK: CPU

    /// Every place Sightglass's window can be: it is at least the interval long and at most the command's
    /// whole run (the first sample's own work, such as listing the SMC keys, lengthens it), and it lies between
    /// launch and exit. Three lengths × three starts. The command runs 110–130 ms longer than its interval on
    /// an idle Mac, more under load.
    /// The windows the output states per feed (`windows` in `sightglass vitals --json`), in
    /// wall-clock seconds. Empty for output that does not state them.
    static func statedWindows(_ j: JSONValue) -> [String: (start: Double, end: Double)] {
        var out: [String: (start: Double, end: Double)] = [:]
        for name in ["cpu", "memory", "network", "gpu", "diskIO", "sensors", "battery"] {
            let w = j["windows"][name]
            guard let end = w["end"].string.flatMap(JSONOutput.date)?.timeIntervalSince1970 else { continue }
            let start = w["start"].string.flatMap(JSONOutput.date)?.timeIntervalSince1970 ?? end
            out[name] = (start, end)
        }
        return out
    }

    /// A stated window, with each edge moved by this tool's own sampling step (10 ms) either
    /// way: the reference counters are known only at that step, so a burst inside the step at
    /// an edge can fall on either side. The middle entry is the window itself.
    static func jittered(_ w: (start: Double, end: Double)) -> [(start: Double, end: Double)] {
        let step = 0.01
        return [(w.start - step, w.end), (w.start, w.end - step), w, (w.start, w.end + step), (w.start + step, w.end)]
    }

    static func placements(started: Double, ended: Double, interval: Double) -> [(start: Double, end: Double)] {
        let span = ended - started
        guard span > interval + 0.01 else { return [(started, ended)] }
        var out: [(Double, Double)] = []
        for width in [interval + 0.005, (interval + span) / 2, span - 0.005] {
            let earliest = started, latest = ended - width
            for i in 0..<3 {
                let a = earliest + (latest - earliest) * Double(i) / 2
                out.append((a, a + width))
            }
        }
        return out
    }

    func cpuChecks(_ j: JSONValue, refs: [CPUShares], top: TopHeader?, preSys: String, postSys: String) {
        let cpu = j["cpu"]
        let host = "host_processor_info, same window"
        let tol = 0.02
        let mid = refs.isEmpty ? nil : refs[refs.count / 2]
        func span(_ f: (CPUShares) -> Double) -> ClosedRange<Double>? {
            let v = refs.map(f)
            return v.isEmpty ? nil : v.min()!...v.max()!
        }
        func cpuObs(_ id: String, _ sg: Double?, _ f: @escaping (CPUShares) -> Double, tolerance: Double, reference: String = host) {
            add(Observation(id, reference: reference, unit: .percentPoints, sightglass: sg, ref: mid.map(f), tolerance: tolerance,
                            toleranceText: "±\(Int(tolerance * 100)) pp outside bracket", bracket: span(f)))
        }
        cpuObs("cpu.total", cpu["total"].reading, \.total, tolerance: tol)
        cpuObs("cpu.user", cpu["user"].reading, \.user, tolerance: tol)
        cpuObs("cpu.system", cpu["system"].reading, \.system, tolerance: tol)
        cpuObs("cpu.idle (1 − total)", cpu["total"].reading.map { 1 - $0 }, \.idle, tolerance: tol)

        let cores = cpu["cores"].array
        if let ref = mid {
            if cores.count != ref.perCore.count { note("core count differs: sightglass \(cores.count), host \(ref.perCore.count)") }
            for (i, c) in cores.enumerated() where i < ref.perCore.count {
                cpuObs("cpu.cores[].usage (each core)", c["usage"].reading, { $0.perCore[i] }, tolerance: 0.05)
            }
            let e = efficiencyCount, n = ncpu
            func avg(_ v: ArraySlice<Double>) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
            cpuObs("cpu.efficiencyAverage", cpu["efficiencyAverage"].reading, { avg($0.perCore.prefix(e)) }, tolerance: 0.03,
                   reference: host + ", cores 0–\(e - 1)")
            cpuObs("cpu.performanceAverage", cpu["performanceAverage"].reading, { avg($0.perCore.dropFirst(e)) }, tolerance: 0.03,
                   reference: host + ", cores \(e)–\(n - 1)")
            // The kinds the JSON assigns must match the perflevel layout.
            let kinds = cores.map { $0["kind"].string ?? "?" }
            let expected = (0..<ncpu).map { $0 < efficiencyCount ? "efficiency" : "performance" }
            add(.text("cpu.cores[].kind (layout)", reference: "sysctl hw.perflevel1.logicalcpu", sightglass: Self.runs(kinds),
                      ref: Self.runs(expected)))
        }
        let topRef = "top -l 2, second sample (own window)"
        add(Observation("cpu.total", reference: topRef, unit: .percentPoints, sightglass: cpu["total"].reading,
                        ref: top.map { $0.user + $0.system }, tolerance: 0.05).info())
        add(Observation("cpu.user", reference: topRef, unit: .percentPoints, sightglass: cpu["user"].reading, ref: top?.user, tolerance: 0.05).info())
        add(Observation("cpu.system", reference: topRef, unit: .percentPoints, sightglass: cpu["system"].reading, ref: top?.system, tolerance: 0.05).info())

        let pre = SysctlText.loadAverage(preSys), post = SysctlText.loadAverage(postSys)
        let load = cpu["loadAverage"].array.compactMap(\.double)
        for (i, name) in ["1 min", "5 min", "15 min"].enumerated() {
            let b = Self.bracket(pre?[safe: i], post?[safe: i])
            add(Observation("cpu.loadAverage[\(name)]", reference: "sysctl vm.loadavg, before and after", unit: .count,
                            sightglass: load[safe: i], ref: post?[safe: i], tolerance: 0.01, toleranceText: "±0.01 outside bracket", bracket: b))
        }
    }

    // MARK: Memory

    func memoryChecks(_ j: JSONValue, pre: VMStat?, post: VMStat?, preSys: CommandResult, postSys: CommandResult) {
        let m = j["memory"]
        let ref = "vm_stat before and after, Activity Monitor definition"
        let tol = 64.0 * 1_048_576
        func bytes(_ id: String, _ key: String, _ get: (VMStat) -> Double?, reference: String = ref, note: String? = nil) {
            let a = pre.flatMap(get), b = post.flatMap(get)
            add(Observation(id, reference: reference, unit: .bytes, sightglass: m[key].reading, ref: b, tolerance: tol,
                            toleranceText: "±64 MiB outside bracket", bracket: Self.bracket(a, b), note: note))
        }
        bytes("memory.usedBytes", "usedBytes", \.usedBytes)
        bytes("memory.appBytes", "appBytes", \.appBytes)
        bytes("memory.wiredBytes", "wiredBytes", \.wiredBytes)
        bytes("memory.compressedBytes", "compressedBytes", \.compressedBytes)
        bytes("memory.cachedBytes", "cachedBytes", \.cachedBytes)
        bytes("memory.freeBytes", "freeBytes", \.freeBytes, reference: "vm_stat free + speculative pages")
        bytes("memory.compressedOriginalBytes", "compressedOriginalBytes", { $0.bytes("Pages stored in compressor") },
              reference: "vm_stat pages stored in compressor")
        let usedPre = pre?.usedBytes.map { $0 / memsize }, usedPost = post?.usedBytes.map { $0 / memsize }
        add(Observation("memory.usedFraction", reference: "vm_stat used ÷ hw.memsize", unit: .percentPoints, sightglass: m["usedFraction"].reading,
                        ref: usedPost, tolerance: 0.004, bracket: Self.bracket(usedPre, usedPost)))
        add(Observation("memory.totalBytes", reference: "sysctl hw.memsize", unit: .bytes, sightglass: m["totalBytes"].double, ref: memsize, tolerance: 0))

        let s1 = SysctlText.swapUsage(preSys.output), s2 = SysctlText.swapUsage(postSys.output)
        add(Observation("memory.swapUsedBytes", reference: "sysctl vm.swapusage, before and after", unit: .bytes,
                        sightglass: m["swapUsedBytes"].reading, ref: s2?.used, tolerance: 1_048_576, bracket: Self.bracket(s1?.used, s2?.used)))
        add(Observation("memory.swapTotalBytes", reference: "sysctl vm.swapusage", unit: .bytes,
                        sightglass: m["swapTotalBytes"].reading, ref: s2?.total, tolerance: 1_048_576))
        let swapRate = (s1?.used).flatMap { a in (s2?.used).map { b in (b - a) / max(postSys.started - preSys.started, 0.001) } }
        // The rate over the whole command (≈1.5 s) is context only: swap moves in bursts, so a burst inside
        // Sightglass's 1 s window gives another rate over a longer one. The check is the same window.
        add(Observation("memory.swapGrowthBytesPerSecond", reference: "Δ vm.swapusage ÷ Δt over the whole command", unit: .bytesPerSecond,
                        sightglass: m["swapGrowthBytesPerSecond"].reading, ref: swapRate, tolerance: 2_097_152).info())
        if let w = stated["memory"], let range = recorder.swapGrowthRange(from: w.start, to: w.end) {
            add(Observation("memory.swapGrowthBytesPerSecond", reference: "vm.swapusage read every 10 ms, bracket over the stated window",
                            unit: .bytesPerSecond, sightglass: m["swapGrowthBytesPerSecond"].reading,
                            ref: (range.lowerBound + range.upperBound) / 2, tolerance: 1_048_576, toleranceText: "±1 MiB/s outside bracket",
                            bracket: range))
        }

        let p1 = SysctlText.values(preSys.output)["kern.memorystatus_vm_pressure_level"]
        let p2 = SysctlText.values(postSys.output)["kern.memorystatus_vm_pressure_level"]
        func name(_ v: String?) -> String? { switch v { case "1": "normal"; case "2": "warning"; case "4": "critical"; default: v } }
        let sgPressure = m["pressure"].readingString
        add(.text("memory.pressure", reference: "sysctl kern.memorystatus_vm_pressure_level, before or after",
                  sightglass: sgPressure, ref: sgPressure == name(p1) ? name(p1) : name(p2)))

        let dt = max(postSys.started - preSys.started, 0.001)
        for (key, vmKey) in [("pageinsPerSecond", "Pageins"), ("pageoutsPerSecond", "Pageouts"), ("swapinsPerSecond", "Swapins"), ("swapoutsPerSecond", "Swapouts")] {
            let rate = Self.ratePerSecond(pre?.pages[vmKey], post?.pages[vmKey], dt)
            let tol = (rate ?? 0) * 0.5 + 50
            add(Observation("memory.\(key)", reference: "Δ vm_stat \(vmKey) ÷ Δt (longer window)", unit: .count,
                            sightglass: m[key].reading, ref: rate, tolerance: tol, toleranceText: "±(50% + 50/s)").info())
        }
    }

    // MARK: Network

    func networkChecks(_ j: JSONValue, pre: CommandResult, post: CommandResult, route: String, nwi: String, dns: String, routes: String) {
        let n = j["network"]
        let a = NetstatIB.parse(pre.output), b = NetstatIB.parse(post.output)
        let dt = max(post.midpoint - pre.midpoint, 0.001)
        var physical = (down: 0.0, up: 0.0)
        for i in n["interfaces"].array {
            guard let name = i["name"].string, let x = a[name], let y = b[name] else { continue }
            add(Observation("network.interfaces[].totalReceivedBytes (each)", reference: "netstat -ib before and after", unit: .bytes,
                            sightglass: i["totalReceivedBytes"].double, ref: y.received, tolerance: 0, toleranceText: "inside bracket",
                            bracket: x.received...max(x.received, y.received)))
            add(Observation("network.interfaces[].totalSentBytes (each)", reference: "netstat -ib before and after", unit: .bytes,
                            sightglass: i["totalSentBytes"].double, ref: y.sent, tolerance: 0, toleranceText: "inside bracket",
                            bracket: x.sent...max(x.sent, y.sent)))
            let down = Self.ratePerSecond(x.received, y.received, dt), up = Self.ratePerSecond(x.sent, y.sent, dt)
            if name.hasPrefix("en") { physical.down += down ?? 0; physical.up += up ?? 0 }
            if name == "lo0" || name == "en0" {
                add(Observation("network.interfaces[\(name)].downBytesPerSecond", reference: "Δ netstat -ib ÷ Δt (longer window)", unit: .bytesPerSecond,
                                sightglass: i["downBytesPerSecond"].reading, ref: down, tolerance: max((down ?? 0) * 0.15, 4_000), toleranceText: "±max(15%, 4 KB/s)").info())
                add(Observation("network.interfaces[\(name)].upBytesPerSecond", reference: "Δ netstat -ib ÷ Δt (longer window)", unit: .bytesPerSecond,
                                sightglass: i["upBytesPerSecond"].reading, ref: up, tolerance: max((up ?? 0) * 0.15, 4_000), toleranceText: "±max(15%, 4 KB/s)").info())
            }
        }
        add(Observation("network.downBytesPerSecond", reference: "Δ netstat -ib en* ÷ Δt", unit: .bytesPerSecond,
                        sightglass: n["downBytesPerSecond"].reading, ref: physical.down, tolerance: max(physical.down * 0.15, 4_000), toleranceText: "±max(15%, 4 KB/s)").info())
        add(Observation("network.upBytesPerSecond", reference: "Δ netstat -ib en* ÷ Δt", unit: .bytesPerSecond,
                        sightglass: n["upBytesPerSecond"].reading, ref: physical.up, tolerance: max(physical.up * 0.15, 4_000), toleranceText: "±max(15%, 4 KB/s)").info())

        let r = RouteGet.parse(route)
        add(.text("network.primaryName", reference: "route -n get default", sightglass: n["primaryName"].string, ref: r.interface))
        add(.text("network.router", reference: "route -n get default", sightglass: n["router"].string, ref: r.gateway))
        add(.text("network.dnsServers", reference: "scutil --dns, default resolver",
                  sightglass: n["dnsServers"].array.compactMap(\.string).joined(separator: ","), ref: ScutilDNS.defaultServers(dns).joined(separator: ",")))

        let tunnels = ScutilNWI.interfaces(nwi).filter(Self.isTunnel)
        let covered = NetstatRoutes.coverage(NetstatRoutes.unscopedDestinations(routes, through: Self.isTunnel))
        let vpn = !tunnels.isEmpty || covered >= 0.5
        add(.text("network.tunnelActive", reference: "scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4",
                  sightglass: n["tunnelActive"].bool.map { String($0) }, ref: String(vpn),
                  note: "tunnels in scutil --nwi: \(tunnels.joined(separator: " ")); IPv4 space routed through a tunnel: \(Int(covered * 100))%"))
    }

    /// "efficiency ×6, performance ×5".
    static func runs(_ v: [String]) -> String {
        var out: [(String, Int)] = []
        for x in v { if out.last?.0 == x { out[out.count - 1].1 += 1 } else { out.append((x, 1)) } }
        return out.map { "\($0.0) ×\($0.1)" }.joined(separator: ", ")
    }

    static func isTunnel(_ name: String) -> Bool { name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") }

    // MARK: Disk

    func diskChecks(_ j: JSONValue, preBlk: CommandResult, postBlk: CommandResult, preDF: String, postDF: String, iostat: String,
                    volume: (total: Double, available: Double, important: Double?)?) {
        let d = j["disk"]
        let boot = d["volumes"].array.first { $0["isBoot"].bool == true } ?? d["volumes"][0]
        let df1 = DF.parse(preDF).first, df2 = DF.parse(postDF).first
        add(Observation("disk.volumes[boot].totalBytes", reference: "df -k /", unit: .bytes, sightglass: boot["totalBytes"].double,
                        ref: df2?.totalBytes, tolerance: 0))
        let available = boot["availableBytes"].double, purgeable = boot["purgeableBytes"].reading
        add(Observation("disk.volumes[boot].availableBytes", reference: "Foundation volumeAvailableCapacityForImportantUsage (Finder)", unit: .bytes,
                        sightglass: available, ref: volume?.important, tolerance: 512 * 1_048_576))
        let freeNow = available.flatMap { a in purgeable.map { a - $0 } }
        add(Observation("disk.volumes[boot].available − purgeable", reference: "df -k / Available, before and after", unit: .bytes,
                        sightglass: freeNow, ref: df2?.availableBytes, tolerance: 64 * 1_048_576, toleranceText: "±64 MiB outside bracket",
                        bracket: Self.bracket(df1?.availableBytes, df2?.availableBytes)))
        add(Observation("disk.volumes[boot].purgeableBytes", reference: "Foundation important − available (same API)", unit: .bytes,
                        sightglass: purgeable, ref: volume.flatMap { v in v.important.map { $0 - v.available } }, tolerance: 512 * 1_048_576))

        let read = d["readBytesPerSecond"].reading, write = d["writeBytesPerSecond"].reading
        if let mib = IOStat.lastMiBPerSecond(iostat) {
            let refRate = mib * 1_048_576
            let both = read.flatMap { r in write.map { r + $0 } }
            add(Observation("disk.read + write BytesPerSecond", reference: "iostat -d -K, second report (own window)", unit: .bytesPerSecond,
                            sightglass: both, ref: refRate, tolerance: max(refRate * 0.25, 1_000_000), toleranceText: "±max(25%, 1 MB/s)").info())
        }
        if let a = IORegBlockStorage.totals(preBlk.output), let b = IORegBlockStorage.totals(postBlk.output) {
            let dt = max(postBlk.midpoint - preBlk.midpoint, 0.001)
            let r = (b.read - a.read) / dt, w = (b.written - a.written) / dt
            add(Observation("disk.readBytesPerSecond", reference: "Δ ioreg IOBlockStorageDriver ÷ Δt (longer window)", unit: .bytesPerSecond,
                            sightglass: read, ref: r, tolerance: max(r * 0.25, 1_000_000), toleranceText: "±max(25%, 1 MB/s)").info())
            add(Observation("disk.writeBytesPerSecond", reference: "Δ ioreg IOBlockStorageDriver ÷ Δt (longer window)", unit: .bytesPerSecond,
                            sightglass: write, ref: w, tolerance: max(w * 0.25, 1_000_000), toleranceText: "±max(25%, 1 MB/s)").info())
        }
    }

    // MARK: GPU

    func gpuChecks(_ j: JSONValue, ioreg: String, sampleTime: Double, slack: Double) {
        let g = j["gpu"]
        let stats = IORegPlist.array(ioreg)?.first?["PerformanceStatistics"] as? [String: Any]
        add(Observation("gpu.utilization", reference: "ioreg IOAccelerator Device Utilization % (read after)", unit: .percentPoints,
                        sightglass: g["utilization"].reading, ref: IORegPlist.number(stats, "Device Utilization %").map { $0 / 100 }, tolerance: 0.15).info())
        let mem = IORegPlist.number(stats, "In use system memory")
        add(Observation("gpu.memoryInUseBytes", reference: "ioreg IOAccelerator In use system memory (read after)", unit: .bytes,
                        sightglass: g["memoryInUseBytes"].reading, ref: mem, tolerance: max((mem ?? 0) * 0.1, 32 * 1_048_576), toleranceText: "±max(10%, 32 MiB)").info())
        // The driver's utilisation is its own short figure: polled every 1 ms on this Mac it changes
        // about every 12 ms (median), and reading it does not restart it (a reader resetting it would
        // make 1 ms reads jump on every read; they do not). So Sightglass's value is the figure at its
        // read instant, while the output states a window of about 1.5 s for it.
        let near = recorder.gpu(near: sampleTime, slack: slack)
        add(Observation("gpu.utilization (instant at the read)", reference: "same counter every 10 ms, range within ±20 ms of the stated read",
                        unit: .percentPoints, sightglass: g["utilization"].reading,
                        ref: near.utilization.map { ($0.lowerBound + $0.upperBound) / 2 }, tolerance: 0.01,
                        toleranceText: "±1 pp outside range", bracket: near.utilization))
        if let w = stated["gpu"], w.end - w.start > 0.2 {
            let readings = recorder.gpuReadings(from: w.start, to: w.end)
            let mean = readings.isEmpty ? nil : readings.reduce(0, +) / Double(readings.count)
            add(Observation("gpu.utilization (over the stated window)", reference: "mean of the counter read every 10 ms across the window the output states",
                            unit: .percentPoints, sightglass: g["utilization"].reading, ref: mean, tolerance: 0.05,
                            toleranceText: "±5 pp", note: "\(readings.count) reads; fails while the figure is one instant labelled as a window"))
        }
        add(Observation("gpu.memoryInUseBytes", reference: "same counter, every 10 ms, range while the sample can be taken", unit: .bytes,
                        sightglass: g["memoryInUseBytes"].reading, ref: near.memory.map { ($0.lowerBound + $0.upperBound) / 2 }, tolerance: 1_048_576,
                        toleranceText: "±1 MiB outside range", bracket: near.memory))
    }

    /// GPU utilisation with no other reader of the counter. The driver's figure covers the time since
    /// the previous read by any process, so no second reader can share Sightglass's window. This tool
    /// therefore stops reading the counter, measures one window of Sightglass's length just before it
    /// runs, lets `sightglass vitals --json` run alone, then measures one window of the same length just
    /// after. The reference is the bracket of those two adjacent windows, as the other before-and-after
    /// checks bracket a level.
    func gpuRound() {
        let I = options.vitalsInterval
        recorder.pauseGPU(true)
        defer { recorder.pauseGPU(false) }
        // The window before: reset the driver's window, wait the expected length, read.
        let expected = Double(I)
        _ = recorder.readGPUOnce()
        Thread.sleep(forTimeInterval: expected)
        let before = recorder.readGPUOnce().utilization
        // This read is the start of Sightglass's first window; nothing else reads until it exits.
        let r = RunningCommand(options.sightglass, ["vitals", "--sample", "--json", "--interval", String(I)]).wait()
        guard r.status == 0, let j = JSONValue.parse(r.output),
              let window = Self.statedWindows(j)["gpu"], window.end > window.start else {
            note("gpu round: sightglass vitals failed or stated no GPU window")
            return
        }
        // Sightglass's reported figure covers [start, end]; the window after covers [end, end + the same length].
        let length = window.end - window.start
        let wait = window.end + length - Clock.wall()
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let after = recorder.readGPUOnce().utilization
        let bracket = Self.bracket(before, after)
        // Kept for context only: both ends of this bracket are single readings of a ~12 ms figure, not windows.
        add(Observation("gpu.utilization", reference: "same counter, alone, read once before and once after (two instants)", unit: .percentPoints,
                        sightglass: j["gpu"]["utilization"].reading, ref: bracket.map { ($0.lowerBound + $0.upperBound) / 2 }, tolerance: 0.15,
                        toleranceText: "±15 pp outside range", bracket: bracket,
                        note: String(format: "windows %.2f s each", length)).info())
    }

    /// Interface and disk rates against the same counters read every 10 ms by this tool and
    /// interpolated to Sightglass's window (bracket over where the window can be).
    func sameWindowRates(_ j: JSONValue, window: (Double, Double)) {
        // With the window the output states, a counter that only grows is bracketed exactly by this tool's
        // reads around each edge (see `TickRecorder.counterRange`). Without it, the older placement bracket.
        let exact = "same counter, read every 10 ms, exact bracket over the stated window"
        let placed = "same counter, every 10 ms, bracket over where the window can be"
        func range(_ feed: String, _ exactRange: (Double, Double) -> ClosedRange<Double>?, _ point: (Double, Double) -> Double?)
            -> (mid: Double?, range: ClosedRange<Double>?, reference: String) {
            if let w = stated[feed], let r = exactRange(w.start, w.end) {
                return ((r.lowerBound + r.upperBound) / 2, r, exact)
            }
            let v = windowPlacements.compactMap { point($0.start, $0.end) }
            return (v.isEmpty ? nil : v[v.count / 2], v.isEmpty ? nil : v.min()!...v.max()!, placed)
        }
        func sum(_ parts: [ClosedRange<Double>?]) -> ClosedRange<Double>? {
            let p = parts.compactMap { $0 }
            return p.isEmpty ? nil : p.map(\.lowerBound).reduce(0, +)...p.map(\.upperBound).reduce(0, +)
        }
        var physical: [String] = []
        for i in j["network"]["interfaces"].array {
            guard let name = i["name"].string else { continue }
            if name.hasPrefix("en") { physical.append(name) }
            for (key, received) in [("downBytesPerSecond", true), ("upBytesPerSecond", false)] {
                let b = range("network", { self.recorder.interfaceRateRange(name, from: $0, to: $1, received: received) },
                              { a, e in self.recorder.interfaceRate(name, from: a, to: e).map { received ? $0.rx : $0.tx } })
                let named = ["en0", "lo0", "utun7"].contains(name) ? "network.interfaces[\(name)].\(key)" : "network.interfaces[].\(key) (each other)"
                add(Observation(named, reference: "IFMIB_IFDATA, " + b.reference, unit: .bytesPerSecond, sightglass: i[key].reading, ref: b.mid,
                                tolerance: max((b.mid ?? 0) * 0.01, 200), toleranceText: "±max(1%, 200 B/s) outside bracket", bracket: b.range))
            }
        }
        for (key, received) in [("downBytesPerSecond", true), ("upBytesPerSecond", false)] {
            let b = range("network", { a, e in sum(physical.map { self.recorder.interfaceRateRange($0, from: a, to: e, received: received) }) },
                          { a, e in
                              let r = physical.compactMap { self.recorder.interfaceRate($0, from: a, to: e) }
                              return r.isEmpty ? nil : r.map { received ? $0.rx : $0.tx }.reduce(0, +) })
            add(Observation("network.\(key)", reference: "Σ en* IFMIB_IFDATA, " + b.reference, unit: .bytesPerSecond, sightglass: j["network"][key].reading,
                            ref: b.mid, tolerance: max((b.mid ?? 0) * 0.01, 200), toleranceText: "±max(1%, 200 B/s) outside bracket", bracket: b.range))
        }
        for (key, read) in [("readBytesPerSecond", true), ("writeBytesPerSecond", false)] {
            let b = range("diskIO", { self.recorder.diskRateRange(from: $0, to: $1, read: read) },
                          { a, e in self.recorder.diskRate(from: a, to: e).map { read ? $0.read : $0.written } })
            add(Observation("disk.\(key)", reference: "IOBlockStorageDriver, " + b.reference, unit: .bytesPerSecond, sightglass: j["disk"][key].reading,
                            ref: b.mid, tolerance: max((b.mid ?? 0) * 0.02, 50_000), toleranceText: "±max(2%, 50 KB/s) outside bracket", bracket: b.range))
        }
        if let w = stated["network"] {
            remember("referenceLongestGap", recorder.longestGap(from: w.start, to: w.end))
        }
    }

    // MARK: Battery and power

    func batteryChecks(_ j: JSONValue, pmset: String, ac: String, ioreg: String) {
        let b = j["battery"]
        guard b["isPresent"].bool == true else { return }
        let p = PmsetBattery.parse(pmset)
        add(Observation("battery.chargeFraction", reference: "pmset -g batt", unit: .percentPoints, sightglass: b["chargeFraction"].reading,
                        ref: p.map { $0.percent / 100 }, tolerance: 0.005))
        // pmset words the state several ways; "finishing charge" is still charging. The gauge's own flag,
        // read in the same moment, is the second reference; the note keeps pmset's words for a failure.
        let reg0 = IORegPlist.array(ioreg)?.first
        let gaugeCharging = (reg0?["IsCharging"] as? NSNumber)?.boolValue
        add(.text("battery.isCharging", reference: "pmset -g batt state (charging or finishing charge)",
                  sightglass: b["isCharging"].readingBool.map { String($0) }, ref: p.map { String($0.isCharging) },
                  note: "pmset said \"\(p?.state ?? "?")\"; gauge IsCharging \(gaugeCharging.map(String.init) ?? "?")"))
        add(.text("battery.isCharging", reference: "ioreg AppleSmartBattery IsCharging (read after)",
                  sightglass: b["isCharging"].readingBool.map { String($0) }, ref: gaugeCharging.map { String($0) }))
        add(.text("battery.isOnACPower", reference: "pmset -g batt source", sightglass: b["isOnACPower"].readingBool.map { String($0) },
                  ref: p.map { String($0.onAC) }))
        if p?.onAC == true {
            add(Observation("battery.adapterWatts", reference: "pmset -g ac Wattage", unit: .watts, sightglass: b["adapterWatts"].reading,
                            ref: PmsetBattery.adapterWatts(ac), tolerance: 0))
        }
        let reg = IORegPlist.array(ioreg)?.first
        add(Observation("battery.cycleCount", reference: "ioreg AppleSmartBattery CycleCount", unit: .count, sightglass: b["cycleCount"].reading,
                        ref: IORegPlist.number(reg, "CycleCount"), tolerance: 0))
        let gauge = IORegPlist.number(reg, "PowerTelemetryData", "SystemPowerIn").map { $0 / 1000 }
        add(Observation("battery.systemPowerWatts", reference: "ioreg SystemPowerIn (battery gauge, ~60 s average; not independent)", unit: .watts,
                        sightglass: b["systemPowerWatts"].reading, ref: gauge, tolerance: max((gauge ?? 0) * 0.35, 1.5), toleranceText: "±max(35%, 1.5 W)").info())
        // On AC with a full battery there is no time remaining; it must be a dash, never 0.
        if p?.onAC == true {
            add(.text("battery.timeRemainingSeconds state on AC", reference: "pmset: on AC, no discharge", sightglass: b["timeRemainingSeconds"]["state"].string, ref: "unavailable"))
        }
    }

    // MARK: Thermal (no independent reference)

    func thermalChecks(_ j: JSONValue) {
        let t = j["thermal"]
        let sensors = Dictionary(t["sensors"].array.compactMap { s in s["name"].string.map { ($0, s["celsius"].double ?? .nan) } }, uniquingKeysWith: { a, _ in a })
        let cpu = t["cpuTemperatureCelsius"].reading
        if let p = sensors["Performance cores"], let e = sensors["Efficiency cores"] {
            add(Observation("thermal.cpuTemperatureCelsius", reference: "internal: between its P and E cluster averages", unit: .celsius,
                            sightglass: cpu, ref: (p + e) / 2, tolerance: 0, toleranceText: "inside bracket", bracket: min(p, e)...max(p, e)))
        }
        if let hot = sensors["Hottest core sensor"] {
            add(Observation("thermal.sensors[Hottest core sensor]", reference: "internal: ≥ CPU average", unit: .celsius,
                            sightglass: hot, ref: cpu, tolerance: 0, toleranceText: "≥ CPU figure", bracket: (cpu ?? 0)...200))
        }
        if let gpu = sensors["GPU"] {
            add(Observation("thermal.gpuTemperatureCelsius", reference: "internal: equals its GPU sensor row", unit: .celsius,
                            sightglass: t["gpuTemperatureCelsius"].reading, ref: gpu, tolerance: 0))
        }
        for s in t["sensors"].array {
            let c = s["celsius"].double
            add(Observation("thermal.sensors[].celsius (plausible)", reference: "plausibility: 15–115 °C (no reference exists)", unit: .celsius,
                            sightglass: c, ref: 60, tolerance: 0, toleranceText: "15–115 °C", bracket: 15...115))
        }
        if let fans = t["fans"]["value"].raw as? [[String: Any]] {
            for f in fans.map(JSONValue.init) {
                guard let rpm = f["rpm"].double else { continue }
                let hi = (f["maximumRPM"].double ?? 10_000) * 1.02
                // A stopped fan reads 0; a spinning one sits between its limits.
                let lo = rpm < 1 ? 0 : (f["minimumRPM"].double ?? 0) * 0.9
                add(Observation("thermal.fans[].rpm (inside its range)", reference: "internal: 0 (stopped) or SMC min −10% … max +2%", unit: .rpm,
                                sightglass: rpm, ref: rpm, tolerance: 0, toleranceText: "inside range", bracket: lo...hi))
            }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}
