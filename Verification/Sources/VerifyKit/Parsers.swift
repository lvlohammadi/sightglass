import Foundation

// Parsers for the text the macOS reference tools print. Each is a pure function of the
// tool's output so it can be tested against captured fixtures.

private func lines(_ text: String) -> [Substring] { text.split(separator: "\n", omittingEmptySubsequences: false) }
private func fields(_ line: Substring) -> [Substring] { line.split(whereSeparator: { $0 == " " || $0 == "\t" }) }
private func number(_ s: Substring) -> Double? { Double(s.trimmingCharacters(in: CharacterSet(charactersIn: ".,"))) }

/// Sizes as printed by sysctl and top: "4096.00M", "17G", "88M", "512K", "123B". Binary multiples.
public func parseBinarySize(_ text: some StringProtocol) -> Double? {
    let t = text.trimmingCharacters(in: .whitespaces)
    guard let unit = t.last else { return nil }
    let multipliers: [Character: Double] = ["B": 1, "K": 1024, "M": 1_048_576, "G": 1_073_741_824, "T": 1_099_511_627_776]
    if let m = multipliers[unit], let v = Double(t.dropLast()) { return v * m }
    return Double(t)
}

// MARK: vm_stat

public struct VMStat: Sendable, Equatable {
    public var pageSize: Double
    public var pages: [String: Double]
    public func bytes(_ key: String) -> Double? { pages[key].map { $0 * pageSize } }

    /// Activity Monitor's definitions, from the same counters.
    public var appBytes: Double? {
        guard let anon = pages["Anonymous pages"], let purgeable = pages["Pages purgeable"] else { return nil }
        return max(0, anon - purgeable) * pageSize
    }
    public var wiredBytes: Double? { bytes("Pages wired down") }
    public var compressedBytes: Double? { bytes("Pages occupied by compressor") }
    public var cachedBytes: Double? {
        guard let file = pages["File-backed pages"], let purgeable = pages["Pages purgeable"] else { return nil }
        return (file + purgeable) * pageSize
    }
    public var usedBytes: Double? {
        guard let a = appBytes, let w = wiredBytes, let c = compressedBytes else { return nil }
        return a + w + c
    }
    /// Pages on the free list plus speculative pages: what the kernel itself calls free.
    public var freeBytes: Double? {
        guard let f = pages["Pages free"], let s = pages["Pages speculative"] else { return nil }
        return (f + s) * pageSize
    }

    public static func parse(_ text: String) -> VMStat? {
        var pageSize = 0.0
        var pages: [String: Double] = [:]
        for line in lines(text) {
            if line.hasPrefix("Mach Virtual Memory Statistics"),
               let r = line.range(of: "page size of "), let v = Double(line[r.upperBound...].prefix { $0.isNumber }) {
                pageSize = v
                continue
            }
            guard let colon = line.lastIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            if let v = number(line[line.index(after: colon)...].split(separator: " ").first ?? "") { pages[key] = v }
        }
        return pageSize > 0 && !pages.isEmpty ? VMStat(pageSize: pageSize, pages: pages) : nil
    }
}

// MARK: sysctl

public enum SysctlText {
    /// `sysctl vm.swapusage`: "vm.swapusage: total = 4096.00M  used = 2831.88M  free = 1264.12M  (encrypted)".
    public static func swapUsage(_ text: String) -> (total: Double, used: Double, free: Double)? {
        func value(_ key: String) -> Double? {
            guard let r = text.range(of: key + " = ") else { return nil }
            return parseBinarySize(text[r.upperBound...].prefix { !$0.isWhitespace })
        }
        guard let t = value("total"), let u = value("used"), let f = value("free") else { return nil }
        return (t, u, f)
    }

    /// `sysctl vm.loadavg`: "vm.loadavg: { 3.21 3.15 3.30 }".
    public static func loadAverage(_ text: String) -> [Double]? {
        guard let open = text.firstIndex(of: "{"), let close = text.firstIndex(of: "}") else { return nil }
        let v = text[text.index(after: open)..<close].split(separator: " ").compactMap { Double($0) }
        return v.count == 3 ? v : nil
    }

    /// `sysctl kern.boottime`: "{ sec = 1795852664, usec = 455737 } ..." -> seconds since 1970.
    public static func bootTime(_ text: String) -> Double? {
        guard let s = text.range(of: "sec = "), let u = text.range(of: "usec = ") else { return nil }
        guard let sec = Double(text[s.upperBound...].prefix { $0.isNumber }),
              let usec = Double(text[u.upperBound...].prefix { $0.isNumber }) else { return nil }
        return sec + usec / 1e6
    }

    /// `sysctl a b c` -> ["a": "value", ...].
    public static func values(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in lines(text) {
            guard let r = line.range(of: ": ") else { continue }
            out[String(line[..<r.lowerBound])] = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return out
    }
}

// MARK: top

public struct TopHeader: Sendable, Equatable {
    public var user: Double, system: Double, idle: Double   // fractions
    public var loadAverage: [Double]
    public var physMemUsed: Double?, physMemWired: Double?, physMemCompressor: Double?, physMemUnused: Double?

    /// The last sample's header in `top -l N` output.
    public static func parseLast(_ text: String) -> TopHeader? {
        var result: TopHeader?
        var cur = TopHeader(user: 0, system: 0, idle: 0, loadAverage: [])
        var sawCPU = false
        for line in lines(text) {
            if line.hasPrefix("Load Avg:") {
                cur.loadAverage = line.dropFirst(9).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            } else if line.hasPrefix("CPU usage:") {
                let parts = line.dropFirst(10).split(separator: ",")
                func pct(_ i: Int) -> Double { Double(parts[i].trimmingCharacters(in: .whitespaces).prefix { $0.isNumber || $0 == "." }).map { $0 / 100 } ?? 0 }
                if parts.count >= 3 { cur.user = pct(0); cur.system = pct(1); cur.idle = pct(2); sawCPU = true }
            } else if line.hasPrefix("PhysMem:") {
                // "PhysMem: 17G used (4323M wired, 5986M compressor), 88M unused."
                let t = String(line.dropFirst(8))
                func size(before word: String) -> Double? {
                    guard let r = t.range(of: " " + word) else { return nil }
                    let head = t[..<r.lowerBound]
                    let token = head.split(whereSeparator: { $0 == " " || $0 == "(" || $0 == "," }).last ?? ""
                    return parseBinarySize(token)
                }
                cur.physMemUsed = size(before: "used"); cur.physMemWired = size(before: "wired")
                cur.physMemCompressor = size(before: "compressor"); cur.physMemUnused = size(before: "unused")
                if sawCPU { result = cur }
            }
        }
        return result
    }
}

public struct TopProcessRow: Sendable, Equatable {
    public var pid: Int32
    public var cpu: Double      // percent of one core, as printed
    public var power: Double?
}

public enum TopProcesses {
    /// Rows of the LAST sample of `top -l N -stats pid,cpu,power`. Columns are whitespace-separated.
    public static func parseLast(_ text: String) -> [TopProcessRow] {
        var blocks: [[TopProcessRow]] = []
        var current: [TopProcessRow]?
        for line in lines(text) {
            let f = fields(line)
            if f.first == "PID" { if let c = current { blocks.append(c) }; current = []; continue }
            guard current != nil, f.count >= 2, let pid = Int32(f[0]) else { continue }
            let cpu = Double(f[1]) ?? 0
            let power = f.count >= 3 ? Double(f[2]) : nil
            current?.append(TopProcessRow(pid: pid, cpu: cpu, power: power))
        }
        if let c = current { blocks.append(c) }
        return blocks.last ?? []
    }
}

// MARK: ps

public enum PS {
    /// macOS `ps -o time` values: "0:01.23", "24:48.56", "123:45.67" (minutes may exceed 59),
    /// or "1-02:03:04" on some systems. Returns seconds.
    public static func time(_ s: some StringProtocol) -> Double? {
        var t = Substring(s)
        var days = 0.0
        if let dash = t.firstIndex(of: "-") { days = Double(t[..<dash]) ?? 0; t = t[t.index(after: dash)...] }
        let parts = t.split(separator: ":").map { Double($0) }
        guard !parts.contains(where: { $0 == nil }) else { return nil }
        let p = parts.compactMap { $0 }
        switch p.count {
        case 2: return days * 86_400 + p[0] * 60 + p[1]
        case 3: return days * 86_400 + p[0] * 3_600 + p[1] * 60 + p[2]
        default: return nil
        }
    }

    /// `ps -A -o pid=,time=,rss=` -> pid: (cpu seconds, rss bytes).
    public static func parse(_ text: String) -> [Int32: (cpu: Double, rss: Double)] {
        var out: [Int32: (Double, Double)] = [:]
        for line in lines(text) {
            let f = fields(line)
            guard f.count >= 2, let pid = Int32(f[0]), let t = time(f[1]) else { continue }
            out[pid] = (t, f.count >= 3 ? (Double(f[2]) ?? 0) * 1024 : 0)
        }
        return out
    }
}

// MARK: footprint, vmmap

public enum Footprint {
    /// `footprint -p PID`: "zsh [76943]: 64-bit    Footprint: 2416 KB (16384 bytes per page)".
    public static func parse(_ text: String) -> Double? {
        guard let r = text.range(of: "Footprint: ") else { return nil }
        let rest = text[r.upperBound...].split(separator: " ")
        guard rest.count >= 2, let v = Double(rest[0]) else { return nil }
        let unit: [Substring: Double] = ["B": 1, "KB": 1024, "MB": 1_048_576, "GB": 1_073_741_824]
        return unit[rest[1]].map { v * $0 }
    }

    /// `vmmap --summary PID`: "Physical footprint:         2432K".
    public static func parseVmmap(_ text: String) -> Double? {
        for line in lines(text) where line.hasPrefix("Physical footprint:") {
            return parseBinarySize(line.dropFirst("Physical footprint:".count))
        }
        return nil
    }
}

// MARK: Disk

public struct DFRow: Sendable, Equatable {
    public var filesystem: String, totalBytes: Double, usedBytes: Double, availableBytes: Double, mountPoint: String
}

public enum DF {
    /// `df -k`. Mount points may contain spaces, so the columns are taken from the left.
    public static func parse(_ text: String) -> [DFRow] {
        lines(text).dropFirst().compactMap { line in
            let f = fields(line)
            guard f.count >= 9, let total = Double(f[1]), let used = Double(f[2]), let avail = Double(f[3]) else { return nil }
            return DFRow(filesystem: String(f[0]), totalBytes: total * 1024, usedBytes: used * 1024, availableBytes: avail * 1024,
                         mountPoint: f[8...].joined(separator: " "))
        }
    }
}

public enum DiskutilInfo {
    /// `diskutil info /`: values in exact bytes, e.g. "Container Free Space: 74.5 GB (74525884416 Bytes) ...".
    public static func bytes(_ text: String, key: String) -> Double? {
        for line in lines(text) where line.trimmingCharacters(in: .whitespaces).hasPrefix(key + ":") {
            guard let open = line.firstIndex(of: "("), let r = line.range(of: " Bytes)") else { return nil }
            return Double(line[line.index(after: open)..<r.lowerBound])
        }
        return nil
    }
}

public enum IOStat {
    /// `iostat -d -K -w S -c N`: the last line, summed over disks. MB/s there is MiB/s.
    public static func lastMiBPerSecond(_ text: String) -> Double? {
        let rows = lines(text).filter { line in
            let f = fields(line)
            return !f.isEmpty && f.allSatisfy { Double($0) != nil }
        }
        guard let last = rows.last else { return nil }
        let f = fields(last).compactMap { Double($0) }
        guard f.count % 3 == 0, !f.isEmpty else { return nil }
        return stride(from: 2, to: f.count, by: 3).map { f[$0] }.reduce(0, +)
    }
}

/// `ioreg -r -c IOBlockStorageDriver -a`: total bytes read and written over all drivers.
public enum IORegBlockStorage {
    public static func totals(_ plist: String) -> (read: Double, written: Double)? {
        guard let arr = IORegPlist.array(plist) else { return nil }
        var r = 0.0, w = 0.0, found = false
        for entry in arr {
            guard let stats = entry["Statistics"] as? [String: Any] else { continue }
            found = true
            r += (stats["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0
            w += (stats["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0
        }
        return found ? (r, w) : nil
    }
}

// MARK: Network

public struct InterfaceBytes: Sendable, Equatable {
    public var name: String, received: Double, sent: Double
}

public enum NetstatIB {
    /// `netstat -ib`: one row per interface, from its `<Link#n>` line.
    public static func parse(_ text: String) -> [String: InterfaceBytes] {
        var out: [String: InterfaceBytes] = [:]
        for line in lines(text) {
            let f = fields(line)
            guard f.count >= 10, f[2].hasPrefix("<Link#"), out[String(f[0])] == nil else { continue }
            // With an address column the counters shift by one.
            let hasAddress = f.count >= 11
            let ib = hasAddress ? f[6] : f[5]
            let ob = hasAddress ? f[9] : f[8]
            if let i = Double(ib), let o = Double(ob) { out[String(f[0])] = InterfaceBytes(name: String(f[0]), received: i, sent: o) }
        }
        return out
    }
}

public enum RouteGet {
    /// `route -n get default`.
    public static func parse(_ text: String) -> (interface: String?, gateway: String?) {
        var iface: String?, gw: String?
        for line in lines(text) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("interface:") { iface = String(t.dropFirst(10)).trimmingCharacters(in: .whitespaces) }
            if t.hasPrefix("gateway:") { gw = String(t.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
        }
        return (iface, gw)
    }
}

public enum ScutilNWI {
    /// `scutil --nwi`: the "Network interfaces:" line, in order of preference.
    public static func interfaces(_ text: String) -> [String] {
        for line in lines(text) where line.hasPrefix("Network interfaces:") {
            return line.dropFirst("Network interfaces:".count).split(separator: " ").map(String.init)
        }
        return []
    }
}

public enum ScutilDNS {
    /// `scutil --dns`: name servers of the first resolver that is neither supplemental nor
    /// scoped to a domain: the default resolver.
    public static func defaultServers(_ text: String) -> [String] {
        let configuration = text.components(separatedBy: "DNS configuration (for scoped queries)").first ?? text
        for block in configuration.components(separatedBy: "resolver #").dropFirst() {
            if block.contains("domain   :") || block.contains("Supplemental") { continue }
            let servers = block.split(separator: "\n").compactMap { line -> String? in
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("nameserver["), let r = t.range(of: ": ") else { return nil }
                return String(t[r.upperBound...])
            }
            if !servers.isEmpty { return servers }
        }
        return []
    }
}

public enum NetstatRoutes {
    /// Destinations routed through `iface` by non-scoped routes (no `I` flag) in `netstat -rn -f inet`.
    public static func unscopedDestinations(_ text: String, through iface: (String) -> Bool) -> [String] {
        lines(text).compactMap { line in
            let f = fields(line)
            guard f.count >= 4, iface(String(f[3])), !f[2].contains("I") else { return nil }
            return String(f[0])
        }
    }

    /// Share of the IPv4 address space covered by the given destinations ("default", "1", "2/7", "128.0/1").
    public static func coverage(_ destinations: [String]) -> Double {
        var covered = 0.0
        for d in destinations {
            if d == "default" { return 1 }
            let parts = d.split(separator: "/")
            let octets = parts[0].split(separator: ".").count
            let bits = parts.count == 2 ? Int(parts[1]) ?? 32 : octets * 8
            covered += pow(2, -Double(bits))
        }
        return min(1, covered)
    }
}

// MARK: Power

public struct PmsetBattery: Sendable, Equatable {
    public var percent: Double
    public var state: String          // "charged", "charging", "discharging", "finishing charge", "AC attached"
    public var onAC: Bool

    /// macOS counts "finishing charge" (the slow top-up near full) as charging; "charged",
    /// "AC attached; not charging" (held back, e.g. by optimised charging) and "discharging" are not.
    public var isCharging: Bool { state == "charging" || state == "finishing charge" }

    /// `pmset -g batt`.
    public static func parse(_ text: String) -> PmsetBattery? {
        let onAC = text.contains("'AC Power'")
        for line in lines(text) where line.contains("InternalBattery") {
            guard let pct = line.range(of: "%;") else { continue }
            let head = line[..<pct.lowerBound]
            let digits = head.reversed().prefix { $0.isNumber }
            guard let p = Double(String(digits.reversed())) else { continue }
            let rest = line[pct.upperBound...].split(separator: ";")
            let state = rest.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return PmsetBattery(percent: p, state: state, onAC: onAC)
        }
        return nil
    }

    /// `pmset -g ac`: "Wattage = 68W".
    public static func adapterWatts(_ text: String) -> Double? {
        for line in lines(text) where line.trimmingCharacters(in: .whitespaces).hasPrefix("Wattage") {
            return Double(line.split(separator: "=").last?.trimmingCharacters(in: CharacterSet(charactersIn: " W")) ?? "")
        }
        return nil
    }
}

public enum SystemProfilerPower {
    /// `system_profiler SPPowerDataType`: "Cycle Count: 211", "Maximum Capacity: 93%", "State of Charge (%): 100".
    public static func value(_ text: String, _ key: String) -> Double? {
        for line in lines(text) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix(key + ":") else { continue }
            return Double(t.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " %")))
        }
        return nil
    }
}

/// `ioreg ... -a` output as property lists.
public enum IORegPlist {
    public static func array(_ text: String) -> [[String: Any]]? {
        guard let data = text.data(using: .utf8),
              let any = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return nil }
        return any as? [[String: Any]]
    }

    public static func number(_ dict: [String: Any]?, _ path: String...) -> Double? {
        var cur: Any? = dict
        for key in path { cur = (cur as? [String: Any])?[key] }
        return (cur as? NSNumber)?.doubleValue
    }
}

// MARK: Ports

public struct Listener: Sendable, Hashable {
    public var pid: Int32, port: Int, address: String
}

public enum LsofListen {
    /// `lsof -nP -iTCP -sTCP:LISTEN`: NAME is "*:7000 (LISTEN)", "127.0.0.1:5432 (LISTEN)", "[::1]:5432 (LISTEN)".
    public static func parse(_ text: String) -> [Listener] {
        lines(text).dropFirst().compactMap { line in
            let f = fields(line)
            guard f.count >= 10, let pid = Int32(f[1]), let name = f.dropLast().last, let colon = name.lastIndex(of: ":"),
                  let port = Int(name[name.index(after: colon)...]) else { return nil }
            var address = String(name[..<colon])
            if address.hasPrefix("[") { address = String(address.dropFirst().dropLast()) }
            return Listener(pid: pid, port: port, address: address)
        }
    }
}

public enum NetstatListen {
    /// `netstat -anv -p tcp`: LISTEN rows with "process:pid"; local address "127.0.0.1.5432", "*.7000", "::1.1082".
    public static func parse(_ text: String) -> [(listener: Listener, process: String)] {
        lines(text).compactMap { line in
            let f = fields(line)
            guard f.count >= 11, f[0].hasPrefix("tcp"), f[5] == "LISTEN" else { return nil }
            let local = f[3]
            guard let dot = local.lastIndex(of: "."), let port = Int(local[local.index(after: dot)...]) else { return nil }
            guard let procField = f.first(where: { $0.contains(":") && Int32($0.split(separator: ":").last ?? "") != nil && !$0.hasPrefix(":") && $0 != local }),
                  let pid = Int32(procField.split(separator: ":").last!) else { return nil }
            let name = procField.split(separator: ":").dropLast().joined(separator: ":")
            return (Listener(pid: pid, port: port, address: String(local[..<dot])), name)
        }
    }
}

// MARK: Machine

public enum SwVers {
    public static func productVersion(_ text: String) -> String? {
        for line in lines(text) where line.hasPrefix("ProductVersion:") {
            return line.dropFirst("ProductVersion:".count).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}
