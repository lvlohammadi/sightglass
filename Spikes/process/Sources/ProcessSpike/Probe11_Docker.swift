import Darwin
import Foundation

struct HTTPResponse { var status: Int; var body: Data; var ms: Double }
struct ProbeError: Error, CustomStringConvertible { var description: String; init(_ d: String) { description = d } }

/// Plain HTTP/1.1 GET over a unix stream socket. Read-only. `Connection: close` so EOF ends the body.
func unixSocketGET(socketPath: String, path: String, timeoutSeconds: Int = 10) -> Result<HTTPResponse, ProbeError> {
    let clock = ContinuousClock()
    let start = clock.now
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return .failure(ProbeError("socket: \(errnoString())")) }
    defer { close(fd) }
    var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(socketPath.utf8)
    let cap = MemoryLayout.size(ofValue: addr.sun_path)   // 104 on macOS
    guard pathBytes.count < cap else { return .failure(ProbeError("socket path longer than \(cap - 1) bytes")) }
    withUnsafeMutableBytes(of: &addr.sun_path) { dst in
        for (i, b) in pathBytes.enumerated() { dst[i] = b }
    }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let rc = withUnsafePointer(to: &addr) { p in
        p.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard rc == 0 else { return .failure(ProbeError("connect: \(errnoString())")) }

    let request = "GET \(path) HTTP/1.1\r\nHost: localhost\r\nUser-Agent: sightglass-spike\r\nAccept: application/json\r\nConnection: close\r\n\r\n"
    let reqBytes = Array(request.utf8)
    var sent = 0
    while sent < reqBytes.count {
        let n = reqBytes.withUnsafeBytes { send(fd, $0.baseAddress! + sent, reqBytes.count - sent, 0) }
        guard n > 0 else { return .failure(ProbeError("send: \(errnoString())")) }
        sent += n
    }
    var data = Data()
    var buf = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = recv(fd, &buf, buf.count, 0)
        if n == 0 { break }
        if n < 0 { if data.isEmpty { return .failure(ProbeError("recv: \(errnoString())")) } else { break } }
        data.append(buf, count: n)
    }
    guard let sep = data.range(of: Data("\r\n\r\n".utf8)) else { return .failure(ProbeError("no HTTP header terminator in \(data.count) bytes")) }
    let head = String(decoding: data[..<sep.lowerBound], as: UTF8.self)
    var body = Data(data[sep.upperBound...])
    let statusLine = head.split(separator: "\r\n").first ?? ""
    let status = Int(statusLine.split(separator: " ").dropFirst().first ?? "") ?? 0
    if head.lowercased().contains("transfer-encoding: chunked") { body = dechunk(body) }
    return .success(HTTPResponse(status: status, body: body, ms: ms(clock.now - start)))
}

private func dechunk(_ d: Data) -> Data {
    var out = Data()
    var i = d.startIndex
    while i < d.endIndex {
        guard let eol = d[i...].range(of: Data("\r\n".utf8)) else { break }
        let sizeLine = String(decoding: d[i..<eol.lowerBound], as: UTF8.self).split(separator: ";").first.map(String.init) ?? ""
        guard let size = Int(sizeLine.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
        let start = eol.upperBound
        let end = min(start + size, d.endIndex)
        out.append(d[start..<end])
        i = min(end + 2, d.endIndex)
    }
    return out
}

/// Key names and value types only (no values): safe to print for any JSON.
private func keyTree(_ v: Any, indent: String = "      ", depth: Int = 0, maxDepth: Int = 3) -> [String] {
    var lines: [String] = []
    if let dict = v as? [String: Any] {
        for k in dict.keys.sorted() {
            let val = dict[k]!
            let type: String
            switch val {
            case is String: type = "string"
            case let n as NSNumber: type = CFGetTypeID(n) == CFBooleanGetTypeID() ? "bool" : "number"
            case let a as [Any]: type = "array[\(a.count)]"
            case let d as [String: Any]: type = "object{\(d.count)}"
            case is NSNull: type = "null"
            default: type = "?"
            }
            lines.append("\(indent)\(k): \(type)")
            if depth < maxDepth {
                if let d = val as? [String: Any] {
                    // dictionaries keyed by user data (labels, interfaces): show only the shape of one entry
                    lines += keyTree(d, indent: indent + "  ", depth: depth + 1, maxDepth: maxDepth)
                } else if let a = val as? [Any], let first = a.first, first is [String: Any] {
                    lines += keyTree(first, indent: indent + "  [0].", depth: depth + 1, maxDepth: maxDepth)
                }
            }
        }
    }
    return lines
}

private func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

/// 11. Docker-compatible sockets.
func probeDocker() {
    header("11. Docker-compatible sockets")
    let home = NSHomeDirectory()
    let candidates = [
        "\(home)/.docker/run/docker.sock", "/var/run/docker.sock", "\(home)/.orbstack/run/docker.sock",
        "\(home)/.colima/default/docker.sock", "\(home)/.rd/docker.sock",
        "\(home)/.local/share/containers/podman/machine/podman.sock",
    ]
    var live: String?
    for path in candidates {
        var st = stat()
        let exists = lstat(path, &st) == 0
        var desc = exists ? ((st.st_mode & S_IFMT) == S_IFSOCK ? "socket" : (st.st_mode & S_IFMT) == S_IFLNK ? "symlink -> \(shortenHome((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "?"))" : "exists (not a socket)") : "absent"
        if exists {
            switch unixSocketGET(socketPath: path, path: "/_ping", timeoutSeconds: 3) {
            case .success(let r):
                desc += " | GET /_ping -> \(r.status) '\(String(decoding: r.body.prefix(16), as: UTF8.self))' in \(f(r.ms, 2)) ms"
                if r.status == 200, live == nil { live = path }
            case .failure(let e): desc += " | no daemon: \(e)"
            }
        }
        print("  \(shortenHome(path)): \(desc)")
    }
    let container = ["/usr/local/bin/container", "/opt/homebrew/bin/container", "/usr/bin/container"].first { FileManager.default.isExecutableFile(atPath: $0) }
    print("  Apple `container` tool: \(container ?? "not installed (not in /usr/local/bin, /opt/homebrew/bin, /usr/bin)")")

    guard let sock = live else { unavailable("Docker API", "no daemon answered on any candidate socket"); return }
    print("using \(shortenHome(sock))")

    func getJSON(_ path: String, label: String) -> Any? {
        switch unixSocketGET(socketPath: sock, path: path) {
        case .failure(let e): unavailable("GET \(label)", e.description); return nil
        case .success(let r):
            guard r.status == 200, let j = try? JSONSerialization.jsonObject(with: r.body) else {
                unavailable("GET \(label)", "status \(r.status), \(r.body.count) bytes"); return nil
            }
            print("  GET \(label) -> 200, \(r.body.count) bytes, \(f(r.ms, 2)) ms")
            return j
        }
    }
    func timeGET(_ path: String, runs: Int) -> String {
        var total = 0.0, n = 0
        for _ in 0..<runs { if case .success(let r) = unixSocketGET(socketPath: sock, path: path) { total += r.ms; n += 1 } }
        return n == 0 ? "n/a" : "\(f(total / Double(n), 2)) ms avg over \(n)"
    }

    if let v = getJSON("/version", label: "/version") as? [String: Any] {
        print("    keys: \(v.keys.sorted().joined(separator: ", "))")
        print("    Version=\(v["Version"] ?? "?") ApiVersion=\(v["ApiVersion"] ?? "?") MinAPIVersion=\(v["MinAPIVersion"] ?? "?") Os=\(v["Os"] ?? "?") Arch=\(v["Arch"] ?? "?") Platform.Name=\((v["Platform"] as? [String: Any])?["Name"] ?? "?")")
    }
    print("    /_ping cost: \(timeGET("/_ping", runs: 10)); /version cost: \(timeGET("/version", runs: 10))")

    guard let list = getJSON("/containers/json?all=1", label: "/containers/json?all=1") as? [[String: Any]] else { return }
    var states: [String: Int] = [:]
    var withCompose = 0
    for c in list {
        states[c["State"] as? String ?? "?", default: 0] += 1
        if (c["Labels"] as? [String: Any])?["com.docker.compose.project"] != nil { withCompose += 1 }
    }
    print("    \(list.count) containers; State histogram: \(states); with label com.docker.compose.project: \(withCompose)")
    print("    cost: \(timeGET("/containers/json?all=1", runs: 10))")
    if let first = list.first(where: { ($0["Ports"] as? [Any])?.isEmpty == false }) ?? list.first {
        print("    element key names (types only):")
        // Labels / NetworkSettings are keyed by user data: print only label keys that start with com.docker.compose.
        var shape = first
        if let labels = first["Labels"] as? [String: Any] {
            shape["Labels"] = Dictionary(uniqueKeysWithValues: labels.keys.filter { $0.hasPrefix("com.docker.compose.") }.map { ($0, "" as Any) })
        }
        if let ns = first["NetworkSettings"] as? [String: Any], let nets = ns["Networks"] as? [String: Any], let one = nets.values.first {
            shape["NetworkSettings"] = ["Networks": ["<network name>": one]]
        }
        shape["Mounts"] = (first["Mounts"] as? [Any]).map { Array($0.prefix(1)) } ?? []
        keyTree(shape, maxDepth: 2).forEach { print($0) }
    }

    guard let running = list.first(where: { $0["State"] as? String == "running" }), let id = running["Id"] as? String else {
        print("  no running container: stats call skipped"); return
    }
    let sid = String(id.prefix(12))
    print("  stats for one running container (id \(sid)…):")
    // one-shot: single sample, precpu_stats is zeroed -> keep the previous sample yourself.
    guard let s1 = getJSON("/containers/\(id)/stats?stream=false&one-shot=true", label: "/containers/<id>/stats?stream=false&one-shot=true") as? [String: Any] else { return }
    print("    key names (types only):")
    var shape = s1
    if let nets = s1["networks"] as? [String: Any], let one = nets.values.first { shape["networks"] = ["<interface>": one] }
    shape["name"] = ""; shape["id"] = ""
    keyTree(shape, maxDepth: 3).forEach { print($0) }
    print("    cost one-shot: \(timeGET("/containers/\(id)/stats?stream=false&one-shot=true", runs: 5))")

    sleepMs(2000)
    guard let s2 = getJSON("/containers/\(id)/stats?stream=false&one-shot=true", label: "same, 2 s later") as? [String: Any] else { return }
    func cpu(_ s: [String: Any], _ key: String = "cpu_stats") -> (total: Double, system: Double, online: Double) {
        let c = s[key] as? [String: Any] ?? [:]
        return (num((c["cpu_usage"] as? [String: Any])?["total_usage"]), num(c["system_cpu_usage"]), num(c["online_cpus"]))
    }
    let a = cpu(s1), b = cpu(s2)
    let cpuDelta = b.total - a.total, sysDelta = b.system - a.system
    let pct = sysDelta > 0 ? cpuDelta / sysDelta * b.online * 100 : 0
    print("    CPU% from two one-shot samples = (Δcpu_usage.total_usage / Δsystem_cpu_usage) × online_cpus × 100 = (\(Int(cpuDelta)) / \(Int(sysDelta))) × \(Int(b.online)) × 100 = \(f(pct, 2))%")
    let pre = cpu(s2, "precpu_stats")
    print("    precpu_stats in a one-shot reply: total_usage=\(Int(pre.total)) system_cpu_usage=\(Int(pre.system)) (zero => not usable; diff two calls instead)")
    let mem = s2["memory_stats"] as? [String: Any] ?? [:]
    let mstats = mem["stats"] as? [String: Any] ?? [:]
    let usage = num(mem["usage"]), limit = num(mem["limit"])
    let inactiveFile = num(mstats["inactive_file"])
    print("    memory: usage=\(Int(usage)) limit=\(Int(limit)) stats.inactive_file=\(Int(inactiveFile)) -> `docker stats` MEM = usage - inactive_file = \(Int(usage - inactiveFile)) B (\(f((usage - inactiveFile) / 1048576, 1)) MiB), \(f(limit > 0 ? (usage - inactiveFile) / limit * 100 : 0, 2))% of limit")
    if let nets = s2["networks"] as? [String: Any] {
        var rx = 0.0, tx = 0.0
        for (_, v) in nets { let d = v as? [String: Any] ?? [:]; rx += num(d["rx_bytes"]); tx += num(d["tx_bytes"]) }
        print("    network: \(nets.count) interface(s), sum rx_bytes=\(Int(rx)) tx_bytes=\(Int(tx)) (cumulative since container start)")
    } else { print("    network: no `networks` key (host network mode or stopped)") }
    if let blk = (s2["blkio_stats"] as? [String: Any])?["io_service_bytes_recursive"] as? [[String: Any]] {
        var rd = 0.0, wr = 0.0
        for e in blk { let op = (e["op"] as? String ?? "").lowercased(); if op == "read" { rd += num(e["value"]) } else if op == "write" { wr += num(e["value"]) } }
        print("    block I/O: io_service_bytes_recursive entries \(blk.count) (keys: major, minor, op, value) -> read \(Int(rd)) B, write \(Int(wr)) B")
    } else { print("    block I/O: blkio_stats.io_service_bytes_recursive is null/absent") }
    print("    pids_stats.current = \(Int(num((s2["pids_stats"] as? [String: Any])?["current"])))")

    // Non-one-shot: daemon samples twice itself (precpu filled) but blocks about 1-2 s.
    if case .success(let r) = unixSocketGET(socketPath: sock, path: "/containers/\(id)/stats?stream=false"), let j = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any] {
        let c = cpu(j), p = cpu(j, "precpu_stats")
        let pc = (c.system - p.system) > 0 ? (c.total - p.total) / (c.system - p.system) * c.online * 100 : 0
        print("  GET /containers/<id>/stats?stream=false (no one-shot): \(f(r.ms, 0)) ms, precpu filled (system_cpu_usage=\(Int(p.system))), CPU = \(f(pc, 2))%")
    }
    let running_count = list.filter { $0["State"] as? String == "running" }.count
    print("  running containers: \(running_count) -> one stats call each per refresh")
}
