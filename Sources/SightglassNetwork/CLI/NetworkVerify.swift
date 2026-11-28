import Darwin
import Foundation
import SightglassEngine

/// `sightglass net verify`: checks the module against the system's own tools on this Mac.
///
/// It generates its own traffic only over loopback and to the router; the only other target is one
/// the user names with `--target`.
enum NetworkVerify {
    struct Check: Codable {
        var name: String
        var reference: String
        var repetitions: Int
        var medianDifference: String
        var worstDifference: String
        var tolerance: String
        var passed: Bool
        var detail: String
    }

    struct Output: Codable {
        var checks: [Check]
        var windows: [WindowRow]
        var cpuPerSampleMilliseconds: [Double]
    }

    struct WindowRow: Codable {
        var load: String
        var interface: String
        var seconds: Double
        var measuredRx: UInt64
        var measuredTx: UInt64
        var attributedRx: UInt64
        var attributedTx: UInt64
        var remainderRx: Int64
        var remainderTx: Int64
        var netstatLowRx: UInt64
        var netstatHighRx: UInt64
        var netstatLowTx: UInt64
        var netstatHighTx: UInt64
        var inside: Bool
    }

    static func run(windows: Int, interval: Double, json: Bool, target: String? = nil) async throws {
        var checks: [Check] = []
        let link = LinkReader.read()
        let router = link.routerIPv4
        let tunnel = TunnelDetector.detect(TunnelDetector.currentInputs())
        let monitor = NetworkMonitor(roles: LinkReader.roles(link: link, tunnel: tunnel.value),
                                     mediumInterfaces: LinkReader.mediumInterfaces(link))
        var rows: [WindowRow] = []
        var cpu: [Double] = []

        // 1. Per-app + remainder against netstat -ib, bracketed: netstat runs right before and
        //    right after each of our reads, so the true value over our window lies between
        //    (after_end − before_start) and (before_end − after_start).
        let loads: [(String, Load)] = [("idle", .idle), ("loopback transfer", .loopback), ("router transfer", .router(router))]
        let perLoad = max(1, windows / loads.count)
        for (label, load) in loads {
            let generator = TrafficGenerator(load)
            generator.start()
            var before = (pre: netstat(), sample: await monitor.sample(scope: .all), post: netstat())
            for _ in 0..<perLoad {
                try await Task.sleep(for: .seconds(interval))
                let pre = netstat()
                let sample = await monitor.sample(scope: .all)
                let post = netstat()
                cpu.append(sample.sampleCPUSeconds * 1000)
                for r in sample.reconciliation where ["lo0", link.primaryInterface ?? "en0"].contains(r.interface) || r.kind == .tunnel {
                    guard let a0 = before.pre[r.interface], let a1 = before.post[r.interface],
                          let b0 = pre[r.interface], let b1 = post[r.interface] else { continue }
                    let lowRx = b0.rx &- a1.rx, highRx = b1.rx &- a0.rx
                    let lowTx = b0.tx &- a1.tx, highTx = b1.tx &- a0.tx
                    let summedRx = UInt64(bitPattern: Int64(r.attributedRx) + r.remainderRx)
                    let summedTx = UInt64(bitPattern: Int64(r.attributedTx) + r.remainderTx)
                    let inside = (lowRx...max(lowRx, highRx)).contains(summedRx) && (lowTx...max(lowTx, highTx)).contains(summedTx)
                    rows.append(WindowRow(load: label, interface: r.interface, seconds: sample.windowSeconds ?? 0,
                                          measuredRx: r.measuredRx, measuredTx: r.measuredTx, attributedRx: r.attributedRx,
                                          attributedTx: r.attributedTx, remainderRx: r.remainderRx, remainderTx: r.remainderTx,
                                          netstatLowRx: lowRx, netstatHighRx: highRx, netstatLowTx: lowTx, netstatHighTx: highTx,
                                          inside: inside))
                }
                before = (pre, sample, post)
            }
            generator.stop()
        }
        for interface in Set(rows.map(\.interface)).sorted() {
            let mine = rows.filter { $0.interface == interface }
            let diffs = mine.map { r -> Double in
                let mid = (Double(r.netstatLowRx) + Double(r.netstatHighRx) + Double(r.netstatLowTx) + Double(r.netstatHighTx)) / 2
                return abs(Double(r.attributedRx) + Double(r.remainderRx) + Double(r.attributedTx) + Double(r.remainderTx) - mid)
            }
            let unattributed = mine.map { r -> Double in
                let total = Double(r.measuredRx + r.measuredTx)
                return total > 0 ? Double(r.remainderRx + r.remainderTx) / total : 0
            }
            checks.append(Check(
                name: "Σ apps + remainder, \(interface)", reference: "netstat -ib delta (bracketed)", repetitions: mine.count,
                medianDifference: bytesText(median(diffs)), worstDifference: bytesText(diffs.max() ?? 0),
                tolerance: "inside the netstat bracket", passed: mine.allSatisfy(\.inside),
                detail: "\(mine.filter(\.inside).count)/\(mine.count) inside; unattributed share median \(percent(median(unattributed))), worst \(percent(unattributed.max() ?? 0))"))
        }

        // 2. Per-process bytes against nettop over the same window.
        checks.append(await nettopCheck(monitor: monitor, interval: interval, rounds: 3))

        // 3. Known transfer: exactly 50,000,000 bytes between this process and a child process over loopback.
        checks.append(contentsOf: await knownTransfer(monitor: monitor, repetitions: 3))

        // 4. Latency against ping.
        if let router { checks.append(pingCheck(router, label: "router")) }
        if let target, let address = IPAddress(target) ?? DNSTiming.measure(target).addresses.first(where: { $0.family == .v4 }) {
            checks.append(pingCheck(address, label: target))
        }

        // 5. Configuration against route, scutil and ifconfig.
        checks.append(contentsOf: configurationChecks(link: link, tunnel: tunnel))

        if json { return try NetworkCLI.printJSON(Output(checks: checks, windows: rows, cpuPerSampleMilliseconds: cpu)) }
        var table = NetworkText.Table(["CHECK", "REFERENCE", "N", "MEDIAN Δ", "WORST Δ", "TOLERANCE", "RESULT"], right: [2, 3, 4])
        table.maxWidth = 52
        for c in checks { table.add([c.name, c.reference, String(c.repetitions), c.medianDifference, c.worstDifference, c.tolerance, c.passed ? "pass" : "FAIL"]) }
        print(table.render())
        print("")
        for c in checks where !c.detail.isEmpty { print("\(c.name): \(c.detail)") }
        let sortedCPU = cpu.sorted()
        if !sortedCPU.isEmpty {
            print(String(format: "\nCPU per sample (process rusage, includes netstat-free monitor work only): median %.2f ms, max %.2f ms over %d samples",
                         median(sortedCPU), sortedCPU.last ?? 0, sortedCPU.count))
        }
    }

    // MARK: Helpers

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    static func bytesText(_ v: Double) -> String { v < 1024 ? "\(Int(v.rounded())) B" : Format.bytes(UInt64(v)).text }
    static func percent(_ v: Double) -> String { String(format: "%.1f%%", v * 100) }

    @discardableResult
    static func shell(_ path: String, _ arguments: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func netstat() -> [String: (rx: UInt64, tx: UInt64)] {
        ToolParsers.netstatInterfaceBytes(shell("/usr/sbin/netstat", ["-ib"]))
    }

    // MARK: nettop

    static func nettopCheck(monitor: NetworkMonitor, interval: Double, rounds: Int) async -> Check {
        var diffs: [Double] = []
        var compared = 0
        var within = 0
        var notes: [String] = []
        for _ in 0..<rounds {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
            p.arguments = ["-P", "-L", "2", "-x", "-n", "-s", String(Int(max(1, interval.rounded())))]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return Check(name: "Per-process bytes", reference: "nettop", repetitions: 0, medianDifference: "—", worstDifference: "—", tolerance: "—", passed: false, detail: "nettop could not start") }
            // Our samples are taken as nettop prints each sample's header.
            var text = ""
            var headers = 0
            var first: NetworkSample?
            var second: NetworkSample?
            let handle = pipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                text += String(decoding: chunk, as: UTF8.self)
                let seen = text.components(separatedBy: "bytes_in").count - 1
                while headers < seen {
                    headers += 1
                    if headers == 1 { first = await monitor.sample(scope: .all) }
                    if headers == 2 { second = await monitor.sample(scope: .all) }
                }
            }
            p.waitUntilExit()
            _ = first
            let samples = ToolParsers.nettopSamples(text)
            guard samples.count == 2, let flows = second?.connections.value else { notes.append("a round produced no comparison"); continue }
            var ours: [Int32: UInt64] = [:]
            for c in flows { ours[c.pid, default: 0] += c.window.totalBytes }
            let a = Dictionary(samples[0].map { ($0.pid, $0.bytesIn + $0.bytesOut) }, uniquingKeysWith: +)
            for row in samples[1] {
                guard let start = a[row.pid], let mine = ours[row.pid] else { continue }
                let theirs = (row.bytesIn + row.bytesOut) >= start ? (row.bytesIn + row.bytesOut) - start : 0
                guard theirs > 0 || mine > 0 else { continue }
                compared += 1
                let d = abs(Double(mine) - Double(theirs))
                diffs.append(d)
                if d <= max(4096, 0.05 * Double(max(mine, theirs))) { within += 1 }
            }
        }
        let rel = "\(within)/\(compared) processes within 5% or 4 KB"
        return Check(name: "Per-process bytes (own processes)", reference: "nettop -P -L 2 -x -n", repetitions: compared,
                     medianDifference: bytesText(median(diffs)), worstDifference: bytesText(diffs.max() ?? 0),
                     tolerance: "5% or 4 KB per process", passed: compared > 0 && within * 10 >= compared * 9,
                     detail: rel + (notes.isEmpty ? "" : "; " + notes.joined(separator: "; "))
                        + ". nettop drops a flow that closes inside the window; this module keeps its final bytes.")
    }

    // MARK: Known transfer

    static func knownTransfer(monitor: NetworkMonitor, repetitions: Int) async -> [Check] {
        let size = 50_000_000
        var payloadDiffs: [Double] = []
        var overheads: [Double] = []
        var exact = 0
        var details: [String] = []
        for _ in 0..<repetitions {
            _ = await monitor.sample(scope: .all)
            guard let result = LoopbackTransfer.run(bytes: size) else { details.append("transfer could not run"); continue }
            let sample = await monitor.sample(scope: .all)
            guard let flows = sample.connections.value else { continue }
            let sent = flows.filter { $0.pid == getpid() && $0.interface == "lo0" && $0.remote.port == result.port }.reduce(0) { $0 + $1.window.txBytes }
            let received = flows.filter { $0.pid == result.childPid && $0.interface == "lo0" }.reduce(0) { $0 + $1.window.rxBytes }
            let closed = flows.contains { $0.pid == result.childPid && $0.isClosed }
            payloadDiffs.append(abs(Double(sent) - Double(size)) + abs(Double(received) - Double(size)))
            if sent == UInt64(size) && received == UInt64(size) { exact += 1 }
            if let lo = sample.reconciliation.first(where: { $0.interface == "lo0" }) {
                overheads.append(Double(lo.remainderRx))
                details.append("sent \(sent) B by pid \(getpid()), received \(received) B by nc pid \(result.childPid) (flow closed inside the window: \(closed)); lo0 remainder \(lo.remainderRx) B, ≈headers of counted packets \(lo.estimatedHeadersRx) B")
            }
        }
        return [
            Check(name: "Known 50,000,000 B loopback transfer, payload", reference: "bytes written by the sender and read by the receiver",
                  repetitions: payloadDiffs.count, medianDifference: bytesText(median(payloadDiffs)), worstDifference: bytesText(payloadDiffs.max() ?? 0),
                  tolerance: "exact", passed: exact == repetitions && repetitions > 0, detail: details.joined(separator: " | ")),
            Check(name: "Same transfer, lo0 bytes beyond payload", reference: "lo0 interface counter", repetitions: overheads.count,
                  medianDifference: bytesText(median(overheads)), worstDifference: bytesText(overheads.max() ?? 0),
                  tolerance: "≤ 1% of the transfer (headers and acks)", passed: !overheads.isEmpty && (overheads.max() ?? .infinity) <= 0.01 * Double(size) + 65536,
                  detail: "The interface counts IP and TCP headers and pure acknowledgements; flows count payload only."),
        ]
    }

    // MARK: Ping

    static func pingCheck(_ target: IPAddress, label: String) -> Check {
        var diffs: [Double] = []
        var details: [String] = []
        for _ in 0..<3 {
            let probe = ICMPProbe(target: target)
            var ours: [ProbeResult] = []
            for seq in 0..<10 { ours.append(probe.send(sequence: UInt16(seq), timeout: 1)); usleep(200_000) }
            let theirs = ToolParsers.ping(shell("/sbin/ping", ["-c", "10", "-i", "0.2", "-t", "15", target.description]))
            let mine = QualityStats(ours)
            guard let a = mine.median, !theirs.roundTrips.isEmpty else { details.append("no replies"); continue }
            let b = median(theirs.roundTrips)
            diffs.append(abs(a - b))
            details.append(String(format: "ours median %.2f ms (loss %.0f%%), ping median %.2f ms (%d/%d)", a * 1000, (mine.loss ?? 0) * 100,
                                  b * 1000, theirs.received ?? 0, theirs.transmitted ?? 0))
        }
        let worst = diffs.max() ?? .infinity
        return Check(name: "Latency to \(label)", reference: "ping -c 10 -i 0.2, run right after", repetitions: diffs.count,
                     medianDifference: String(format: "%.2f ms", median(diffs) * 1000), worstDifference: String(format: "%.2f ms", worst * 1000),
                     tolerance: "≤ 2 ms median difference", passed: !diffs.isEmpty && worst <= 0.002, detail: details.joined(separator: "; "))
    }

    // MARK: Configuration

    static func configurationChecks(link: LinkDetails, tunnel: Reading<TunnelState>) -> [Check] {
        var checks: [Check] = []
        func check(_ name: String, _ reference: String, ours: String, theirs: String, pass: Bool) {
            checks.append(Check(name: name, reference: reference, repetitions: 1, medianDifference: pass ? "none" : "differs",
                                worstDifference: pass ? "none" : "differs", tolerance: "identical", passed: pass,
                                detail: "ours \(ours); reference \(theirs)"))
        }
        let routeDefault = ToolParsers.routeGet(shell("/sbin/route", ["-n", "get", "default"]))
        check("Router", "route -n get default", ours: link.routerIPv4?.description ?? "none", theirs: routeDefault.gateway ?? "none",
              pass: link.routerIPv4?.description == routeDefault.gateway)
        let nwi = ToolParsers.scutilNWI(shell("/usr/sbin/scutil", ["--nwi"]))
        check("Default interface", "route -n get default + scutil --nwi", ours: link.primaryInterface ?? "none",
              theirs: "\(routeDefault.interface ?? "none") / \(nwi.primaryIPv4 ?? "none")",
              pass: link.primaryInterface == routeDefault.interface && link.primaryInterface == nwi.primaryIPv4)
        let internet = IPAddress("1.1.1.1").flatMap { RouteTable.lookup($0) }
        let routeInternet = ToolParsers.routeGet(shell("/sbin/route", ["-n", "get", "1.1.1.1"]))
        check("Interface for internet traffic", "route -n get 1.1.1.1", ours: internet?.interface ?? "none",
              theirs: routeInternet.interface ?? "none", pass: internet?.interface == routeInternet.interface)
        let resolvers = ToolParsers.scutilDNS(shell("/usr/sbin/scutil", ["--dns"]))
        let unscoped = Set(resolvers.filter { $0.domain == nil }.flatMap(\.nameservers))
        let ours = Set(link.dnsServers.map(\.description))
        check("DNS servers", "scutil --dns (resolvers without a domain)", ours: ours.sorted().joined(separator: ","),
              theirs: unscoped.sorted().joined(separator: ","), pass: !ours.isEmpty && ours.isSubset(of: unscoped))
        let interfaces = ToolParsers.ifconfig(shell("/sbin/ifconfig", []))
        let state = tunnel.value
        let tunnelInterface = state?.active == true ? state?.interface : nil
        let p2pCarrying = routeInternet.interface.flatMap { name in interfaces.first { $0.name == name && $0.isPointToPoint && $0.isUp } }
        check("Tunnel carrying internet traffic", "ifconfig (POINTOPOINT, UP) + route -n get 1.1.1.1 + scutil --nwi",
              ours: tunnelInterface ?? "none", theirs: "\(p2pCarrying?.name ?? "none") (in scutil --nwi list: \(p2pCarrying.map { nwi.interfaces.contains($0.name) } ?? false))",
              pass: tunnelInterface == p2pCarrying?.name)
        return checks
    }
}

// MARK: Traffic generation (loopback and router only)

enum Load: Sendable {
    case idle
    case loopback
    case router(IPAddress?)
}

/// Background traffic for the accuracy windows: a loopback TCP stream inside this process, or a
/// stream of small HTTP requests and UDP datagrams to the router.
final class TrafficGenerator: @unchecked Sendable {
    private let load: Load
    private let running = ManagedAtomicFlag()
    private var threads: [Thread] = []

    init(_ load: Load) { self.load = load }

    func start() {
        running.set(true)
        switch load {
        case .idle: break
        case .loopback:
            let server = socket(AF_INET, SOCK_STREAM, 0)
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            listen(server, 1)
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &length) } }
            let port = addr.sin_port
            let flag = running
            let reader = Thread {
                let c = accept(server, nil, nil)
                var buffer = [UInt8](repeating: 0, count: 1 << 16)
                while recv(c, &buffer, buffer.count, 0) > 0 {}
                close(c); close(server)
            }
            let writer = Thread {
                let s = socket(AF_INET, SOCK_STREAM, 0)
                var to = sockaddr_in()
                to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                to.sin_family = sa_family_t(AF_INET)
                to.sin_addr.s_addr = inet_addr("127.0.0.1")
                to.sin_port = port
                _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                let chunk = [UInt8](repeating: 0x5a, count: 1 << 16)
                while flag.get() {
                    _ = send(s, chunk, chunk.count, 0)
                    usleep(500) // about 100 MB/s at most
                }
                close(s)
            }
            threads = [reader, writer]
        case .router(let address):
            guard let address, address.family == .v4 else { return }
            let flag = running
            let http = Thread {
                while flag.get() {
                    _ = TrafficGenerator.httpGet(address)
                    usleep(20_000)
                }
            }
            let udp = Thread {
                let s = socket(AF_INET, SOCK_DGRAM, 0)
                var to = sockaddr_in()
                to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                to.sin_family = sa_family_t(AF_INET)
                to.sin_port = UInt16(9).bigEndian // discard
                address.bytes.withUnsafeBytes { raw in withUnsafeMutableBytes(of: &to.sin_addr) { $0.copyMemory(from: raw) } }
                let datagram = [UInt8](repeating: 0, count: 1200)
                while flag.get() {
                    _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, datagram, datagram.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                    usleep(2_000) // about 600 KB/s
                }
                close(s)
            }
            threads = [http, udp]
        }
        threads.forEach { $0.start() }
    }

    func stop() {
        running.set(false)
        usleep(100_000)
    }

    static func httpGet(_ address: IPAddress) -> Int {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var to = sockaddr_in()
        to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        to.sin_family = sa_family_t(AF_INET)
        to.sin_port = UInt16(80).bigEndian
        address.bytes.withUnsafeBytes { raw in withUnsafeMutableBytes(of: &to.sin_addr) { $0.copyMemory(from: raw) } }
        let ok = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0 else { return 0 }
        let request = Array("GET / HTTP/1.0\r\nHost: \(address)\r\n\r\n".utf8)
        _ = send(s, request, request.count, 0)
        var buffer = [UInt8](repeating: 0, count: 4096)
        var total = 0
        while true {
            let n = recv(s, &buffer, buffer.count, 0)
            if n <= 0 { break }
            total += n
        }
        return total
    }
}

/// A tiny thread-safe flag.
final class ManagedAtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set(_ v: Bool) { lock.lock(); value = v; lock.unlock() }
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Sends an exact number of bytes from this process to a child `nc` listening on loopback.
enum LoopbackTransfer {
    struct Result { var childPid: Int32; var port: UInt16 }

    static func run(bytes: Int) -> Result? {
        let port = UInt16.random(in: 40_000...60_000)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        child.arguments = ["-l", "127.0.0.1", String(port)]
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        guard (try? child.run()) != nil else { return nil }
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var to = sockaddr_in()
        to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        to.sin_family = sa_family_t(AF_INET)
        to.sin_addr.s_addr = inet_addr("127.0.0.1")
        to.sin_port = port.bigEndian
        var connected = false
        for _ in 0..<50 {
            let rc = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            if rc == 0 { connected = true; break }
            usleep(20_000)
        }
        guard connected else { child.terminate(); return nil }
        let chunk = [UInt8](repeating: 0x41, count: 1 << 16)
        var left = bytes
        while left > 0 {
            let n = send(s, chunk, min(chunk.count, left), 0)
            if n <= 0 { break }
            left -= n
        }
        shutdown(s, SHUT_WR)
        child.waitUntilExit()
        return left == 0 ? Result(childPid: child.processIdentifier, port: port) : nil
    }
}
