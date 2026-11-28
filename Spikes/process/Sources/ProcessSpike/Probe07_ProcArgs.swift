import Darwin
import Foundation

struct ProcArgs { var execPath: String; var argv: [String] }

/// kern.argmax: upper bound for the KERN_PROCARGS2 blob.
let argMax: Int = {
    var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
    var v: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctl(&mib, 2, &v, &size, nil, 0) == 0 ? Int(v) : 1 << 20
}()

/// sysctl [CTL_KERN, KERN_PROCARGS2, pid].
/// Layout: int32 argc | exec_path\0 | \0 padding | argv[0]\0 … argv[argc-1]\0 | env…
/// The environment that follows argv is NOT read here (it can hold secrets).
func procArgs(_ pid: pid_t, buffer: inout [UInt8]) -> ProcArgs? {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = buffer.count
    guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
    let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
    var i = MemoryLayout<Int32>.size
    func readString() -> String? {
        guard i < size else { return nil }
        let start = i
        while i < size, buffer[i] != 0 { i += 1 }
        let s = String(decoding: buffer[start..<i], as: UTF8.self)
        i += 1  // skip NUL
        return s
    }
    guard let exec = readString() else { return nil }
    while i < size, buffer[i] == 0 { i += 1 }  // padding after exec path
    var argv: [String] = []
    argv.reserveCapacity(Int(max(argc, 0)))
    for _ in 0..<max(argc, 0) { guard let a = readString() else { break }; argv.append(a) }
    return ProcArgs(execPath: exec, argv: argv)
}

// MARK: - Redaction for spike output (patterns only; never prompts, tokens or file contents)

private let sensitiveFlag = try! NSRegularExpression(pattern: "(key|token|secret|passw|auth|prompt|cookie|credential|bearer|header|env)", options: [.caseInsensitive])
private let safeWord = try! NSRegularExpression(pattern: "^[A-Za-z0-9_.:@+-]{1,28}$")

private func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
    re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
}

private func redactPath(_ p: String) -> String {
    let home = NSHomeDirectory()
    for tmp in ["/private/tmp/", "/tmp/", "/private/var/folders/", "/var/folders/"] where p.hasPrefix(tmp) {
        return tmp + "<redacted>/" + (p as NSString).lastPathComponent
    }
    guard p.hasPrefix(home + "/") else { return p.count > 110 ? String(p.prefix(110)) + "…" : p }
    let rest = String(p.dropFirst(home.count + 1))
    // keep dot-directories, Library and Applications (tool installs); hide everything else under ~
    if rest.hasPrefix(".") || rest.hasPrefix("Library/") || rest.hasPrefix("Applications/") {
        let s = "~/" + rest
        return s.count > 110 ? String(s.prefix(110)) + "…" : s
    }
    return "~/<redacted>/" + (rest as NSString).lastPathComponent
}

func redactedArgv(_ argv: [String]) -> String {
    var out: [String] = []
    var hideNext = false
    for (idx, a) in argv.enumerated() {
        if idx == 0 { out.append(redactPath(a)); continue }
        if hideNext { out.append("<redacted>"); hideNext = false; continue }
        if a.hasPrefix("-") {
            if let eq = a.firstIndex(of: "=") {
                let key = String(a[..<eq])
                let val = String(a[a.index(after: eq)...])
                let shown = matches(sensitiveFlag, key) ? "<redacted>" : (val.hasPrefix("/") ? redactPath(val) : (matches(safeWord, val) ? val : "<v:\(val.count)>"))
                out.append("\(key.prefix(48))=\(shown)")
            } else {
                out.append(String(a.prefix(48)))
                if matches(sensitiveFlag, a) { hideNext = true }
            }
        } else if a.hasPrefix("/") || a.hasPrefix("~") || a.hasPrefix("./") {
            out.append(redactPath(a))
        } else if matches(safeWord, a) {
            out.append(a)
        } else {
            out.append("<arg:\(a.count)>")
        }
        if out.count >= 22 { out.append("…(+\(argv.count - idx - 1))"); break }
    }
    return out.joined(separator: " ")
}

private let interesting = ["claude", "codex", "cursor", "docker", "ollama", "lms", "lmstudio", "lm studio", "mlx", "llama",
                           "vllm", "virtualization", "orbstack", "colima", "podman", "limactl", "qemu", "vfkit", "krunkit",
                           "node", "bun", "deno", "python", "copilot", "gemini", "aider", "opencode", "windsurf", "zed", "container"]

/// 7. Command-line arguments.
func probeProcArgs() {
    header("7. Command line (sysctl KERN_PROCARGS2)")
    print("kern.argmax = \(argMax)")
    let pids = listAllPids()
    let kinfo = kinfoProcAll()
    var buffer = [UInt8](repeating: 0, count: argMax)

    var ownOK = 0, ownTotal = 0, otherOK = 0, otherTotal = 0
    var errs: [Int32: Int] = [:]
    var maxArgc = 0
    var rows: [String: (count: Int, pids: [pid_t])] = [:]
    for pid in pids where pid > 0 {
        let own = kinfo[pid]?.uid == getuid()
        if own { ownTotal += 1 } else { otherTotal += 1 }
        errno = 0
        guard let a = procArgs(pid, buffer: &buffer) else { errs[errno, default: 0] += 1; continue }
        if own { ownOK += 1 } else { otherOK += 1 }
        maxArgc = max(maxArgc, a.argv.count)
        guard own else { continue }
        let hay = (a.execPath + " " + a.argv.prefix(3).joined(separator: " ")).lowercased()
        if interesting.contains(where: { hay.contains($0) }) {
            let comm = procName(pid) ?? kinfo[pid]?.comm ?? "?"
            let key = "name=\(comm) | exec=\(redactPath(a.execPath)) | argc=\(a.argv.count) | argv: \(redactedArgv(a.argv))"
            rows[key, default: (0, [])].count += 1
            rows[key]!.pids.append(pid)
        }
    }
    print("own uid: \(ownOK)/\(ownTotal) readable; other uid/root: \(otherOK)/\(otherTotal) readable; max argc \(maxArgc)")
    print("failures by errno: \(errs.map { "\(errnoString($0.key)) x\($0.value)" })")

    print("matching processes (own uid, arguments redacted, grouped):")
    for (k, v) in rows.sorted(by: { $0.key < $1.key }) {
        let cwdNote = v.pids.first.flatMap { cwd(of: $0) }.map { d -> String in
            let home = NSHomeDirectory()
            return d == "/" ? "/" : d == home ? "~" : d.hasPrefix(home + "/.") || d.hasPrefix(home + "/Library") ? shortenHome(d) : d.hasPrefix(home) ? "~/<project dir>" : d
        } ?? "?"
        print("  x\(v.count) \(k) | cwd: \(cwdNote)")
    }

    let t = measure(runs: 20) { for pid in pids { _ = procArgs(pid, buffer: &buffer) } }
    print("cost over all \(pids.count) pids (one reused \(argMax)-byte buffer): \(t) -> \(f(t.avg / Double(pids.count) * 1000, 2)) us/pid")
    // Size-query variant
    let t2 = measure(runs: 20) {
        for pid in pids {
            var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
            var size = 0
            _ = sysctl(&mib, 3, nil, &size, nil, 0)
        }
    }
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, getpid()]
    var size = 0
    _ = sysctl(&mib, 3, nil, &size, nil, 0)
    print("size query (oldp = nil) for self returns \(size) bytes; cost of size query alone over all pids: \(t2)")
}
