import Darwin
import Foundation
import CPrivate

// MARK: - Printing

func header(_ s: String) { print("\n=== \(s) ===") }
func unavailable(_ what: String, _ reason: String) { print("UNAVAILABLE: \(what): \(reason)") }
func errnoString(_ e: Int32 = errno) -> String { "\(String(cString: strerror(e))) (errno \(e))" }
func f(_ v: Double, _ digits: Int = 3) -> String { String(format: "%.\(digits)f", v) }
func shortenHome(_ p: String) -> String {
    let home = NSHomeDirectory()
    return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
}

// MARK: - Timing

func ms(_ d: Duration) -> Double {
    Double(d.components.seconds) * 1e3 + Double(d.components.attoseconds) / 1e15
}

struct Timing: CustomStringConvertible {
    var avg: Double, min: Double, max: Double, cpuAvg: Double, runs: Int
    var description: String {
        "avg \(f(avg)) ms wall (min \(f(min)), max \(f(max))), \(f(cpuAvg)) ms CPU, n=\(runs)"
    }
}

/// CPU time (user+system) this process has used so far, in ms. getrusage is in real microseconds.
func selfCPUms() -> Double {
    var ru = rusage()
    getrusage(RUSAGE_SELF, &ru)
    let u = Double(ru.ru_utime.tv_sec) * 1e3 + Double(ru.ru_utime.tv_usec) / 1e3
    let s = Double(ru.ru_stime.tv_sec) * 1e3 + Double(ru.ru_stime.tv_usec) / 1e3
    return u + s
}

@discardableResult
func measure(runs: Int, _ body: () -> Void) -> Timing {
    let clock = ContinuousClock()
    var lo = Double.infinity, hi = 0.0, sum = 0.0
    let cpu0 = selfCPUms()
    for _ in 0..<runs {
        let d = ms(clock.measure(body))
        sum += d; lo = Swift.min(lo, d); hi = Swift.max(hi, d)
    }
    let cpu = (selfCPUms() - cpu0) / Double(runs)
    return Timing(avg: sum / Double(runs), min: lo, max: hi, cpuAvg: cpu, runs: runs)
}

// MARK: - mach time

/// On Apple silicon numer/denom = 125/3 (one tick = 41.67 ns). On Intel it is 1/1.
let machTimebase: (numer: UInt64, denom: UInt64) = {
    var tb = mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    return (UInt64(tb.numer), UInt64(tb.denom))
}()

func machToNs(_ t: UInt64) -> UInt64 {
    // 128-bit safe: multipliedFullWidth then divide.
    let (hi, lo) = t.multipliedFullWidth(by: machTimebase.numer)
    return machTimebase.denom.dividingFullWidth((hi, lo)).quotient
}

// MARK: - C tuple -> String

/// Fixed-size C char arrays import as tuples. Reads up to the first NUL (or the whole tuple).
func string<T>(fromTuple t: T) -> String {
    withUnsafeBytes(of: t) { raw in
        String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
}

// MARK: - libproc basics (all from `import Darwin`)

func listAllPids() -> [pid_t] {
    // proc_listallpids(nil, 0) returns the NUMBER of pids (not bytes).
    let n = proc_listallpids(nil, 0)
    guard n > 0 else { return [] }
    var buf = [pid_t](repeating: 0, count: Int(n) + 64)
    let got = proc_listallpids(&buf, Int32(buf.count * MemoryLayout<pid_t>.stride))
    guard got > 0 else { return [] }
    return Array(buf.prefix(Int(got)))
}

func bsdInfo(_ pid: pid_t) -> proc_bsdinfo? {
    var bi = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bi, size) == size ? bi : nil
}

func rusageV6(_ pid: pid_t) -> rusage_info_v6? {
    var ri = rusage_info_v6()
    let r = withUnsafeMutablePointer(to: &ri) { p in
        // proc_pid_rusage wants `rusage_info_t *` (= void **); rebind the struct pointer.
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
        }
    }
    return r == 0 ? ri : nil
}

func taskInfo(_ pid: pid_t) -> proc_taskinfo? {
    var ti = proc_taskinfo()
    let size = Int32(MemoryLayout<proc_taskinfo>.size)
    return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, size) == size ? ti : nil
}

func procPath(_ pid: pid_t) -> String? {
    // PROC_PIDPATHINFO_MAXSIZE = 4 * MAXPATHLEN (macro, not imported into Swift).
    var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let n = proc_pidpath(pid, &buf, UInt32(buf.count))
    guard n > 0 else { return nil }
    return String(decoding: buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

func procName(_ pid: pid_t) -> String? {
    var buf = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
    let n = proc_name(pid, &buf, UInt32(buf.count))
    guard n > 0 else { return nil }
    return String(decoding: buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

/// Best available name: pbi_name (up to 32 chars) falls back to pbi_comm (16 chars).
func name(of bi: proc_bsdinfo) -> String {
    let n = string(fromTuple: bi.pbi_name)
    return n.isEmpty ? string(fromTuple: bi.pbi_comm) : n
}

// MARK: - Subprocess helpers (for comparisons against system tools only)

struct RunResult { var status: Int32; var out: String; var wallMs: Double }

func run(_ path: String, _ args: [String]) -> RunResult? {
    guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    let clock = ContinuousClock()
    let start = clock.now
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return RunResult(status: p.terminationStatus,
                     out: String(decoding: data, as: UTF8.self),
                     wallMs: ms(clock.now - start))
}

/// Starts a child we own and can kill. stdout/stderr go to /dev/null.
func spawnChild(_ path: String, _ args: [String]) -> Process? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    return p
}

func sleepMs(_ v: Int) { usleep(useconds_t(v * 1000)) }

/// Variadic C functions are not imported into Swift; reach it through dlsym instead.
func sandboxCheckSelf() -> String {
    typealias Fn = @convention(c) (pid_t, UnsafePointer<CChar>?, Int32) -> Int32
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_check") else { return "unknown (symbol missing)" }
    let fn = unsafeBitCast(sym, to: Fn.self)
    return fn(getpid(), nil, 0) == 0 ? "no" : "YES"
}

func shortBsdInfo(_ pid: pid_t) -> proc_bsdshortinfo? {
    var bi = proc_bsdshortinfo()
    let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
    return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &bi, size) == size ? bi : nil
}
