import Foundation
import SightglassEngine

extension Verifier {
    // MARK: Per process

    /// `sightglass top --processes --json` against ps CPU time and footprint(1).
    func processesRound(index: Int) {
        // The processes using CPU now are read every 10 ms during the command, like the load
        // children, so each is compared over Sightglass's own window. `ps` over the whole
        // command (its launch included) is a different window: a bursty idle process can use
        // 5 points more or less in it, which is the window, not the reading.
        let warm = PS.parse(sh("/bin/ps", "-A", "-o", "pid=,time=,rss=").output)
        Thread.sleep(forTimeInterval: 0.5)
        let pre = sh("/bin/ps", "-A", "-o", "pid=,time=,rss=")
        let busy = PS.parse(pre.output).compactMap { pid, row in (warm[pid].map { row.cpu > $0.cpu } ?? false) ? pid : nil }
        // Idle phase only: under load, reading 40 more processes every 10 ms competes with the
        // load children for the same cores and disturbs their own check.
        let watched = (load?.cpuPids ?? []) + (load == nil ? Array(busy.prefix(40)) : [])
        recorder.setChildren(watched)
        defer { recorder.setChildren(load?.cpuPids ?? []) }
        let loadBefore = loadRusage()
        let sg = RunningCommand(options.sightglass, ["top", "--sample", "--processes", "--json", "--count", "500", "--interval", String(options.topInterval)])
        let r = sg.wait()
        let post = sh("/bin/ps", "-A", "-o", "pid=,time=,rss=")
        let loadAfter = loadRusage()
        guard r.status == 0, let rows = JSONValue.parse(r.output)?.array else {
            note("sightglass top --processes failed: \(r.status) \(r.error.prefix(200))")
            return
        }
        let a = PS.parse(pre.output), b = PS.parse(post.output)
        let dt = max(post.midpoint - pre.midpoint, 0.001)
        var map: [Int32: String] = [:]
        var byFootprint: [(pid: Int32, bytes: Double)] = []
        for row in rows {
            guard let pid = row["pid"].double.map({ Int32($0) }) else { continue }
            map[pid] = row["owner"].string
            byFootprint.append((pid, row["footprintBytes"].double ?? 0))
            guard let x = a[pid], let y = b[pid], y.cpu >= x.cpu else { continue }
            let sgCPU = row["cpu"].double ?? 0
            let windows = Self.placements(started: r.started, ended: r.ended, interval: Double(options.topInterval))
                .compactMap { recorder.childCPU(pid, from: $0.start, to: $0.end) }
            if !windows.isEmpty, !(load?.cpuPids.contains(pid) ?? false) {
                let ref = windows.sorted()[windows.count / 2]
                if max(ref, sgCPU) >= 0.01 {
                    add(Observation("process cpu (each process ≥ 1%)", reference: "proc_pid_rusage every 10 ms, Sightglass's window", unit: .oneCore,
                                    sightglass: sgCPU, ref: ref, tolerance: 0.02, toleranceText: "±2 points outside bracket (PRD §9)",
                                    bracket: windows.min()!...windows.max()!))
                }
            } else {
                // Not read every 10 ms (the load phase, or idle before the command): ps over the longer window.
                let refCPU = (y.cpu - x.cpu) / dt
                if max(refCPU, sgCPU) >= 0.01 {
                    add(Observation("process cpu (each process ≥ 1%, longer window)", reference: "ps TIME before and after (longer window)", unit: .oneCore,
                                    sightglass: sgCPU, ref: refCPU, tolerance: 0.02, toleranceText: "±2 points (PRD §9)"))
                }
            }
        }
        ownerOfPid = map

        // The load children, read every 10 ms by this tool and interpolated to Sightglass's window.
        let placements = Self.placements(started: r.started, ended: r.ended, interval: Double(options.topInterval))
        for pid in load?.cpuPids ?? [] {
            guard let row = rows.first(where: { $0["pid"].double == Double(pid) }) else { continue }
            let v = placements.compactMap { recorder.childCPU(pid, from: $0.start, to: $0.end) }
            add(Observation("process cpu (load child)", reference: "proc_pid_rusage of own child every 10 ms, same window", unit: .oneCore,
                            sightglass: row["cpu"].double, ref: v.isEmpty ? nil : v[v.count / 2], tolerance: 0.02,
                            toleranceText: "±2 points outside bracket", bracket: v.isEmpty ? nil : v.min()!...v.max()!))
        }
        _ = (loadBefore, loadAfter)

        // Footprint of the three largest of this user's processes, and of the memory child.
        // The memory child is checked once per round, under its own name, even when it is also
        // among the three largest (it holds 1 GiB); counting it twice gave it more rounds than there are.
        var pids = byFootprint.sorted { $0.bytes > $1.bytes }.map(\.pid).filter { $0 != load?.memoryPid }.prefix(3).map { $0 }
        if let m = load?.memoryPid { pids.append(m) }
        // `top` lists at most 500 processes, by CPU; on a Mac with more, the idle memory child can
        // be left out. Its row then comes from the same listing sorted by memory, read right after.
        var memoryRow: JSONValue?
        if let m = load?.memoryPid, !rows.contains(where: { $0["pid"].double == Double(m) }) {
            let byMemory = sh(options.sightglass, "top", "--sample", "--processes", "--json", "--count", "500", "--by", "memory", "--interval", "0.5")
            memoryRow = JSONValue.parse(byMemory.output)?.array.first { $0["pid"].double == Double(m) }
            if let owner = memoryRow?["owner"].string { ownerOfPid[m] = owner }
        }
        for pid in pids {
            let f = Footprint.parse(sh("/usr/bin/footprint", "-p", String(pid)).output)
            let sgBytes = (rows.first { $0["pid"].double == Double(pid) } ?? (pid == load?.memoryPid ? memoryRow : nil))?["footprintBytes"].double
            if pid == load?.memoryPid, sgBytes == nil || f == nil {
                note("memory child \(pid): sightglass \(sgBytes.map { String($0) } ?? "none") (in rows: \(rows.contains { $0["pid"].double == Double(pid) }), by memory: \(memoryRow != nil)), footprint \(f.map { String($0) } ?? "none"); \(rows.count) rows")
            }
            add(Observation(pid == load?.memoryPid ? "process footprintBytes (memory child)" : "process footprintBytes (3 largest)",
                            reference: "footprint -p (read after)", unit: .bytes, sightglass: sgBytes, ref: f,
                            tolerance: max((f ?? 0) * 0.05, 1_048_576), toleranceText: "±5% (PRD §9)"))
        }
        if index == 0, let m = load?.memoryPid ?? pids.first {
            let v = Footprint.parseVmmap(sh("/usr/bin/vmmap", "--summary", String(m)).output)
            let sgBytes = rows.first { $0["pid"].double == Double(m) }?["footprintBytes"].double
            add(Observation("process footprintBytes (vmmap)", reference: "vmmap --summary Physical footprint", unit: .bytes, sightglass: sgBytes,
                            ref: v, tolerance: max((v ?? 0) * 0.05, 1_048_576), toleranceText: "±5% (PRD §9)"))
        }
    }

    /// CPU seconds and energy of the load children, read directly.
    func loadRusage() -> (time: Double, perPid: [Int32: (cpu: Double, energy: Double)])? {
        guard let pids = load?.cpuPids, !pids.isEmpty else { return nil }
        var out: [Int32: (Double, Double)] = [:]
        for pid in pids { if let r = Native.rusage(pid) { out[pid] = (r.cpuSeconds, r.energyJoules) } }
        return (Clock.wall(), out)
    }

    // MARK: Per owner

    /// `sightglass top --json`: do the owners add up to what the CPU did in the same window?
    func ownersRound() {
        let loadBefore = loadRusage()
        let sg = RunningCommand(options.sightglass, ["top", "--sample", "--json", "--count", "500", "--interval", String(options.topInterval)])
        let top = RunningCommand("/usr/bin/top", ["-l", "2", "-s", String(options.topInterval), "-n", "1000", "-stats", "pid,cpu,power"])
        let r = sg.wait()
        let loadAfter = loadRusage()
        let topR = top.wait()
        guard r.status == 0, let j = JSONValue.parse(r.output) else {
            note("sightglass top failed: \(r.status) \(r.error.prefix(200))")
            return
        }
        let window = j["windowSeconds"].double ?? Double(options.topInterval)
        // The output places its window (wall clock, microseconds); older output did not, and
        // then the window is taken to end just before the JSON is printed and the process exits.
        let ref: CPUShares?
        if let start = j["windowStart"].string.flatMap(JSONOutput.date), let stop = j["windowEnd"].string.flatMap(JSONOutput.date) {
            ref = recorder.shares(from: start.timeIntervalSince1970, to: stop.timeIntervalSince1970)
        } else {
            let end = r.ended - 0.02
            ref = recorder.shares(from: end - window, to: end)
        }
        var owners = j["owners"].array
        if !j["other"].isNull { owners.append(j["other"]) }
        let rows = owners.compactMap { $0["cpu"].reading }.reduce(0, +)
        // The remainder field carries what no row can: unreadable processes and ones that ended
        // inside the window. Rows plus remainder are what the output claims as the total.
        let remainder = j["remainder"]["cpu"].reading ?? 0
        let sum = rows + remainder
        let busy = ref?.busyCores

        add(Observation("owners: Σ cpu of all rows + remainder", reference: "host_processor_info busy cores, same window", unit: .oneCore,
                        sightglass: sum, ref: busy, tolerance: 0.10, toleranceText: "±10 points",
                        note: String(format: "rows %.2f + remainder %.2f cores", rows, remainder)))
        if let busy, busy > 0.01 {
            add(Observation("owners: attributedCPUFraction", reference: "Σ rows ÷ host busy cores (same window)", unit: .percentPoints,
                            sightglass: j["attributedCPUFraction"].reading, ref: min(1, rows / busy), tolerance: 0.05))
            remember("unattributedCores", busy - rows)
            remember("attributedShare", rows / busy)
        }
        let hasRemainder = j["unattributed"].isNull == false || j["remainder"].isNull == false
            || owners.contains { ($0["owner"]["name"].string ?? "").lowercased().contains("not readable") }
        add(.text("owners: rows + remainder = total", reference: "a remainder row or field for unreadable processes",
                  sightglass: hasRemainder ? "present" : "absent", ref: "present"))

        let topRows = TopProcesses.parseLast(topR.output)
        let topSum = topRows.map(\.cpu).reduce(0, +) / 100
        if let busy {
            add(Observation("reference sanity: Σ top per-process %CPU", reference: "host busy cores (top is privileged and sees every process)",
                            unit: .oneCore, sightglass: topSum, ref: busy, tolerance: 0.15 * busy + 0.1, toleranceText: "±(15% + 10 points)",
                            note: "checks the reference, not Sightglass; top also misses processes that exit inside its window").info())
        }

        // The base of the CPU figures a user sees side by side. The output states it
        // (`cpuConvention`, `busyCores`, `coreCount`); compared on that base, no owner may exceed
        // the whole Mac's busy cores over the same window.
        let convention = j["cpuConvention"].string ?? ""
        let printedBusy = j["busyCores"].reading
        if let busy, let maxOwner = owners.compactMap({ $0["cpu"].reading }).max() {
            add(Observation("presentation: largest owner CPU vs busy cores, same base", reference: "an owner never shows more than the whole Mac",
                            unit: .oneCore, sightglass: maxOwner, ref: busy, tolerance: 0.10, toleranceText: "owner ≤ busy cores + 10 points",
                            bracket: 0...(busy + 0.10), note: "convention: \(convention.isEmpty ? "not stated" : convention)"))
        }
        add(.text("presentation: owner CPU base stated with the busy total", reference: "cpuConvention, busyCores and coreCount in the JSON",
                  sightglass: (convention.contains("one core") && printedBusy != nil && j["coreCount"].double == Double(ncpu)) ? "stated" : "missing",
                  ref: "stated"))

        // Energy against top's POWER column, grouped by the owner of each pid.
        var power: [String: Double] = [:]
        for row in topRows { if let owner = ownerOfPid[row.pid], let p = row.power { power[owner, default: 0] += p } }
        var pairs: [(Double, Double)] = []
        var zeroShown = 0, zeroShownNames: [String] = []
        for o in owners {
            guard let name = o["owner"]["name"].string, let w = o["energyWatts"].reading else { continue }
            let p = power[name] ?? 0
            if p > 0 || w > 0 { pairs.append((w, p)) }
            // As the command prints it (Format.power), not re-rounded here.
            if p >= 5, Double(Format.power(w).value) == 0 { zeroShown += 1; zeroShownNames.append("\(name) (top POWER \(String(format: "%.1f", p)), \(String(format: "%.3f", w)) W)") }
        }
        add(Observation("owners: energy rank vs top POWER", reference: "top -stats power summed per owner (relative)", unit: .count,
                        sightglass: Self.spearman(pairs), ref: 1, tolerance: 0.3, toleranceText: "Spearman ρ ≥ 0.7"))
        add(Observation("owners: printed 0.0 W while top POWER ≥ 5", reference: "a consumer top ranks is not shown as zero", unit: .count,
                        sightglass: Double(zeroShown), ref: 0, tolerance: 0, toleranceText: "none",
                        note: zeroShownNames.prefix(4).joined(separator: "; ")))

        // The owner holding the load children.
        if let lb = loadBefore, let la = loadAfter, let pid = load?.cpuPids.first, let ownerName = ownerOfPid[pid],
           let o = owners.first(where: { $0["owner"]["name"].string == ownerName }) {
            let seconds = la.time - lb.time
            let cpu = lb.perPid.compactMap { p, b in la.perPid[p].map { ($0.cpu - b.cpu) / seconds } }.reduce(0, +)
            let energy = lb.perPid.compactMap { p, b in la.perPid[p].map { ($0.energy - b.energy) / seconds } }.reduce(0, +)
            add(Observation("owners: cpu of owner holding load children", reference: "Σ proc_pid_rusage of the children (lower bound)", unit: .oneCore,
                            sightglass: o["cpu"].reading, ref: cpu, tolerance: 0.05, toleranceText: "≥ children − 5 points",
                            bracket: (cpu - 0.05)...(cpu + Double(ncpu))))
            add(Observation("owners: energy of owner holding load children", reference: "Σ ri_energy_nj of the children (lower bound)", unit: .watts,
                            sightglass: o["energyWatts"].reading, ref: energy, tolerance: 0.1 * energy, toleranceText: "≥ children − 10%",
                            bracket: (energy * 0.9)...(energy + 100)))
            remember("loadChildrenWatts", energy)
        }
    }

    static func spearman(_ pairs: [(Double, Double)]) -> Double? {
        guard pairs.count >= 4 else { return nil }
        func ranks(_ v: [Double]) -> [Double] {
            let sorted = v.enumerated().sorted { $0.element < $1.element }
            var r = [Double](repeating: 0, count: v.count)
            var i = 0
            while i < sorted.count {
                var j = i
                while j + 1 < sorted.count, sorted[j + 1].element == sorted[i].element { j += 1 }
                let avg = Double(i + j) / 2
                for k in i...j { r[sorted[k].offset] = avg }
                i = j + 1
            }
            return r
        }
        let a = ranks(pairs.map(\.0)), b = ranks(pairs.map(\.1))
        let ma = a.reduce(0, +) / Double(a.count), mb = b.reduce(0, +) / Double(b.count)
        var num = 0.0, da = 0.0, db = 0.0
        for i in a.indices { num += (a[i] - ma) * (b[i] - mb); da += pow(a[i] - ma, 2); db += pow(b[i] - mb, 2) }
        return da > 0 && db > 0 ? num / sqrt(da * db) : nil
    }

    // MARK: Once per phase

    func onceChecks() {
        portsChecks()
        extensionChecks()
        machineChecks()
        powerProfileChecks()
    }

    func portsChecks() {
        let r = sh(options.sightglass, "ports", "--json")
        guard let rows = JSONValue.parse(r.output)?.array else { note("sightglass ports failed: \(r.error.prefix(200))"); return }
        let sgRows = rows.compactMap { row -> Listener? in
            guard let pid = row["pid"].double, let port = row["port"].double, row["proto"].string == "tcp" else { return nil }
            // Rows now list every address of one listener; older output had one address per row.
            let addresses = row["addresses"].array.compactMap(\.string)
            return Listener(pid: Int32(pid), port: Int(port), address: addresses.isEmpty ? (row["address"].string ?? "") : addresses.sorted().joined(separator: ","))
        }
        let lsof = LsofListen.parse(sh("/usr/sbin/lsof", "-nP", "-iTCP", "-sTCP:LISTEN").output)
        // `-p tcp` prints nothing when started through Foundation's Process on macOS 27.2.1 (it works from a
        // shell); all protocols are listed instead and the parser keeps the TCP rows.
        let netstat = NetstatListen.parse(sh("/usr/sbin/netstat", "-anv").output)
        struct Key: Hashable { var pid: Int32; var port: Int }
        let sgKeys = Set(sgRows.map { Key(pid: $0.pid, port: $0.port) })
        let lsofKeys = Set(lsof.map { Key(pid: $0.pid, port: $0.port) })
        let netKeys = Set(netstat.map { Key(pid: $0.listener.pid, port: $0.listener.port) })
        let missingOwn = lsofKeys.subtracting(sgKeys), extra = sgKeys.subtracting(lsofKeys).subtracting(netKeys)
        add(Observation("ports: this user's listeners (pid, port)", reference: "lsof -nP -iTCP -sTCP:LISTEN", unit: .count,
                        sightglass: Double(sgKeys.intersection(lsofKeys).count), ref: Double(lsofKeys.count), tolerance: 0,
                        note: "missing: \(missingOwn.map { "\($0.port)/\($0.pid)" }.sorted().joined(separator: " ")); not in lsof or netstat: \(extra.count)"))
        if netstat.isEmpty {
            // A process started by this (unsigned) tool sees no internet sockets in netstat on macOS 27.2.1,
            // even through sh or python3; from Terminal the same command lists every user's sockets.
            note("netstat -anv listed no TCP sockets to this tool; compare `sightglass ports` with `netstat -anv | grep LISTEN` from Terminal")
        } else {
            let missingAll = netKeys.subtracting(sgKeys)
            let missingNames = netstat.filter { missingAll.contains(Key(pid: $0.listener.pid, port: $0.listener.port)) }
                .map { "\($0.listener.port) \($0.process)" }
            add(Observation("ports: all listeners (pid, port)", reference: "netstat -anv, TCP rows (unprivileged, shows every user)", unit: .count,
                            sightglass: Double(sgKeys.intersection(netKeys).count), ref: Double(netKeys.count), tolerance: 0,
                            note: "not shown: \(Array(Set(missingNames)).sorted().joined(separator: ", "))"))
        }
        // Each row's addresses against lsof's for the same (pid, port). lsof shows a dual-stack wildcard
        // as two "*" entries (IPv4 and IPv6); Sightglass lists "*" once.
        var lsofAddresses: [Key: Set<String>] = [:]
        for l in lsof { lsofAddresses[Key(pid: l.pid, port: l.port), default: []].insert(l.address) }
        var mismatched: [String] = []
        for row in sgRows {
            let key = Key(pid: row.pid, port: row.port)
            guard let expected = lsofAddresses[key] else { continue }
            let shown = Set(row.address.split(separator: ",").map(String.init))
            if shown != expected { mismatched.append("\(row.port)/\(row.pid): \(shown.sorted()) vs \(expected.sorted())") }
        }
        add(Observation("ports: addresses of each listener", reference: "lsof -nP -iTCP -sTCP:LISTEN, same (pid, port)", unit: .count,
                        sightglass: Double(mismatched.count), ref: 0, tolerance: 0, toleranceText: "none differ",
                        note: mismatched.prefix(4).joined(separator: "; ")))
        var perKey: [Key: Int] = [:]
        for l in sgRows { perKey[Key(pid: l.pid, port: l.port), default: 0] += 1 }
        let repeated = perKey.filter { $0.value > 1 }
        add(Observation("ports: rows per listening (pid, port)", reference: "one row per listener; addresses listed in it", unit: .count,
                        sightglass: Double(repeated.count), ref: 0, tolerance: 0, toleranceText: "no repeats",
                        note: "repeated: \(repeated.map { "\($0.key.port) ×\($0.value)" }.sorted().joined(separator: ", "))"))
        if let port = load?.loopbackPort, let pid = load?.loopbackPid {
            let mine = sgRows.filter { $0.port == port && $0.pid == pid }
            add(Observation("ports: load child on 127.0.0.1 and ::1, same port", reference: "lsof: one process, one port", unit: .count,
                            sightglass: Double(mine.count), ref: 1, tolerance: 0, toleranceText: "1 row"))
        }
    }

    /// Owners of kind "app" whose app is not running: only an extension or widget of it is.
    func extensionChecks() {
        let r = sh(options.sightglass, "top", "--sample", "--processes", "--json", "--count", "500", "--interval", "0.5")
        guard let rows = JSONValue.parse(r.output)?.array else { return }
        var paths: [Int32: String] = [:]
        for line in sh("/bin/ps", "-A", "-o", "pid=,comm=").output.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let space = t.firstIndex(of: " "), let pid = Int32(t[..<space]) else { continue }
            paths[pid] = String(t[t.index(after: space)...])
        }
        let running = Set(paths.values)
        var notRunning: Set<String> = []
        for row in rows where row["ownerKind"].string == "app" {
            guard let pid = row["pid"].double, let path = paths[Int32(pid)], let owner = row["owner"].string,
                  let r = path.range(of: ".app/Contents/") else { continue }
            let bundle = String(path[..<r.lowerBound]) + ".app"
            let inside = path[r.upperBound...]
            guard inside.hasPrefix("PlugIns/") || inside.hasPrefix("XPCServices/") || inside.hasPrefix("Library/") else { continue }
            if !running.contains(where: { $0.hasPrefix(bundle + "/Contents/MacOS/") }) { notRunning.insert(owner) }
        }
        add(Observation("owners: apps shown that are not running", reference: "ps: the app's own executable is running", unit: .count,
                        sightglass: Double(notRunning.count), ref: 0, tolerance: 0, toleranceText: "none, or labelled as extensions",
                        note: notRunning.sorted().joined(separator: ", ")))
    }

    func machineChecks() {
        guard let j = JSONValue.parse(sh(options.sightglass, "vitals", "--sample", "--json", "--interval", "0.2").output) else { return }
        let m = j["machine"]
        let s = SysctlText.values(sh("/usr/sbin/sysctl", "hw.model", "machdep.cpu.brand_string", "hw.perflevel0.logicalcpu",
                                    "hw.perflevel1.logicalcpu", "hw.memsize").output)
        add(.text("machine.modelIdentifier", reference: "sysctl hw.model", sightglass: m["modelIdentifier"].string, ref: s["hw.model"]))
        add(.text("machine.chip", reference: "sysctl machdep.cpu.brand_string", sightglass: m["chip"].string, ref: s["machdep.cpu.brand_string"]))
        add(Observation("machine.performanceCores", reference: "sysctl hw.perflevel0.logicalcpu", unit: .count,
                        sightglass: m["performanceCores"].double, ref: Double(s["hw.perflevel0.logicalcpu"] ?? ""), tolerance: 0))
        add(Observation("machine.efficiencyCores", reference: "sysctl hw.perflevel1.logicalcpu", unit: .count,
                        sightglass: m["efficiencyCores"].double, ref: Double(s["hw.perflevel1.logicalcpu"] ?? ""), tolerance: 0))
        add(Observation("machine.memoryBytes", reference: "sysctl hw.memsize", unit: .bytes, sightglass: m["memoryBytes"].double,
                        ref: Double(s["hw.memsize"] ?? ""), tolerance: 0))
        add(.text("machine.osVersion", reference: "sw_vers ProductVersion", sightglass: m["osVersion"].string,
                  ref: SwVers.productVersion(sh("/usr/bin/sw_vers").output)))
        let boot = SysctlText.bootTime(sh("/usr/sbin/sysctl", "kern.boottime").output)
        let sgBoot = m["bootTime"].string.flatMap { JSONOutput.date($0)?.timeIntervalSince1970 }
        add(Observation("machine.bootTime", reference: "sysctl kern.boottime (µs)", unit: .seconds, sightglass: sgBoot, ref: boot,
                        tolerance: 0.001, toleranceText: "±1 ms"))
        let stamp = j["timestamp"].string.flatMap { JSONOutput.date($0)?.timeIntervalSince1970 }
        if let stamp, let sgBoot, let boot {
            add(Observation("uptime (timestamp − bootTime)", reference: "now − kern.boottime", unit: .seconds, sightglass: stamp - sgBoot,
                            ref: Clock.wall() - boot, tolerance: 2, toleranceText: "±2 s"))
        }
    }

    /// Slow, once-per-phase power references.
    func powerProfileChecks() {
        guard let j = JSONValue.parse(sh(options.sightglass, "vitals", "--sample", "--json", "--interval", "0.2").output), j["battery"]["isPresent"].bool == true else { return }
        let sp = sh("/usr/sbin/system_profiler", "SPPowerDataType").output
        let health = j["battery"]["healthFraction"].reading
        add(Observation("battery.healthFraction", reference: "system_profiler Maximum Capacity (System Settings)", unit: .percentPoints,
                        sightglass: health, ref: SystemProfilerPower.value(sp, "Maximum Capacity").map { $0 / 100 }, tolerance: 0.01))
        add(Observation("battery.cycleCount", reference: "system_profiler Cycle Count", unit: .count,
                        sightglass: j["battery"]["cycleCount"].reading, ref: SystemProfilerPower.value(sp, "Cycle Count"), tolerance: 0))
        add(Observation("battery.chargeFraction", reference: "system_profiler State of Charge (%)", unit: .percentPoints,
                        sightglass: j["battery"]["chargeFraction"].reading, ref: SystemProfilerPower.value(sp, "State of Charge (%)").map { $0 / 100 }, tolerance: 0.005))
        if let reg = IORegPlist.array(sh("/usr/sbin/ioreg", "-r", "-n", "AppleSmartBattery", "-a").output)?.first,
           let nominal = IORegPlist.number(reg, "NominalChargeCapacity"), let design = IORegPlist.number(reg, "DesignCapacity"),
           let raw = IORegPlist.number(reg, "AppleRawMaxCapacity") {
            note("battery capacities: AppleRawMaxCapacity \(Int(raw)), NominalChargeCapacity \(Int(nominal)), DesignCapacity \(Int(design)); raw/design \(String(format: "%.2f%%", raw / design * 100)), nominal/design \(String(format: "%.2f%%", nominal / design * 100))")
        }
    }

    // MARK: Power step

    /// System power with the load children running and then paused, a few seconds apart: the
    /// drop should match the energy the children's own counters report. A same-minute step,
    /// so other work on the Mac moves both readings alike. System power (SMC PSTR) follows a
    /// load change within about 1.5 s, so each side waits 3 s before reading.
    func powerStepCheck() {
        guard let pids = load?.cpuPids, !pids.isEmpty else { return }
        func power() -> Double? {
            let reads = (0..<3).compactMap { _ in
                JSONValue.parse(sh(options.sightglass, "vitals", "--sample", "--json", "--interval", "0.3").output)?["battery"]["systemPowerWatts"].reading
            }
            return reads.isEmpty ? nil : reads.sorted()[reads.count / 2]
        }
        Thread.sleep(forTimeInterval: 3)
        let before = loadRusage()
        let running = power()
        let after = loadRusage()
        for pid in pids { kill(pid, SIGSTOP) }
        Thread.sleep(forTimeInterval: 3)
        let paused = power()
        for pid in pids { kill(pid, SIGCONT) }
        guard let b = before, let a = after, let running, let paused, a.time > b.time else {
            note("power step check skipped: no reading"); return
        }
        let children = b.perPid.compactMap { pid, x in a.perPid[pid].map { ($0.energy - x.energy) / (a.time - b.time) } }.reduce(0, +)
        add(Observation("battery.systemPowerWatts drop when the load children pause", reference: "Σ ri_energy_nj of the children while running (same minute)",
                        unit: .watts, sightglass: running - paused, ref: children, tolerance: 0.3 * children, toleranceText: "drop ≥ 70% of children",
                        bracket: (0.7 * children)...(children + 20),
                        note: String(format: "running %.2f W, paused %.2f W", running, paused)))
    }

    // MARK: Across phases

    func crossPhaseChecks() {
        func median(_ key: String, _ p: String) -> Double? { Stats.median(crossPhase[p + ":" + key] ?? []) }
        if let idle = median("cpuTemperature", "idle"), let loaded = median("cpuTemperature", "load") {
            add(Observation("thermal.cpuTemperatureCelsius rises under load", reference: "plausibility: load median − idle median ≥ 3 °C (idle is not controlled)", unit: .celsius,
                            sightglass: loaded - idle, ref: 3, tolerance: 0, toleranceText: "≥ 3 °C", bracket: 3...80).info())
            let idleValues = crossPhase["idle:cpuTemperature"] ?? []
            let mean = idleValues.reduce(0, +) / Double(max(idleValues.count, 1))
            let sd = sqrt(idleValues.map { pow($0 - mean, 2) }.reduce(0, +) / Double(max(idleValues.count - 1, 1)))
            add(Observation("thermal.cpuTemperatureCelsius idle stability", reference: "standard deviation over idle rounds", unit: .celsius,
                            sightglass: sd, ref: 0, tolerance: 4, toleranceText: "≤ 4 °C"))
        }
        if let idle = median("systemPower", "idle"), let loaded = median("systemPower", "load"), let children = median("loadChildrenWatts", "load") {
            // The idle and load medians are minutes apart on a Mac whose other work moves system
            // power by 10 W or more, so this is context; the step check below decides.
            add(Observation("battery.systemPowerWatts rise vs load children energy", reference: "Σ ri_energy_nj of load children (per-process counter)",
                            unit: .watts, sightglass: loaded - idle, ref: children, tolerance: 0.2 * children, toleranceText: "rise ≥ 80% of children",
                            bracket: (0.8 * children)...(children + 40),
                            note: "idle baseline taken minutes earlier, not controlled; see the pause step check").info())
        }
        if let share = median("attributedShare", "idle") { note("median attributed share, idle: \(String(format: "%.1f%%", share * 100))") }
        if let share = median("attributedShare", "load") { note("median attributed share, load: \(String(format: "%.1f%%", share * 100))") }
        if let rest = median("unattributedCores", "idle") { note("median unattributed CPU, idle: \(String(format: "%.1f%%", rest * 100)) of one core") }
        if let rest = median("unattributedCores", "load") { note("median unattributed CPU, load: \(String(format: "%.1f%%", rest * 100)) of one core") }
    }
}
