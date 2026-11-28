import Foundation

struct BenchResult {
    let name: String
    let iterations: Int
    let meanUs: Double
    let medianUs: Double
    let p95Us: Double
    let minUs: Double
    /// Process CPU time (user + system, all threads) per iteration, microseconds.
    let cpuUs: Double
}

/// Process CPU time in microseconds (user + system) from getrusage.
func processCPUTimeUs() -> Double {
    var ru = rusage()
    getrusage(RUSAGE_SELF, &ru)
    let u = Double(ru.ru_utime.tv_sec) * 1e6 + Double(ru.ru_utime.tv_usec)
    let s = Double(ru.ru_stime.tv_sec) * 1e6 + Double(ru.ru_stime.tv_usec)
    return u + s
}

func durationUs(_ d: Duration) -> Double {
    Double(d.components.seconds) * 1e6 + Double(d.components.attoseconds) / 1e12
}

/// Wall time with ContinuousClock, tight loop. `gapMs` > 0 sleeps between iterations ("cold" cost,
/// closer to what a 1 Hz sampler pays once caches have been evicted).
@discardableResult
func bench(_ name: String, iterations: Int = 300, gapMs: Int = 0, _ body: () -> Void) -> BenchResult {
    let clock = ContinuousClock()
    for _ in 0..<3 { body() }
    var samples = [Double]()
    samples.reserveCapacity(iterations)
    var cpu = 0.0
    for _ in 0..<iterations {
        if gapMs > 0 { usleep(UInt32(gapMs) * 1000) }
        let c0 = processCPUTimeUs()
        let t0 = clock.now
        body()
        let d = clock.now - t0
        cpu += processCPUTimeUs() - c0
        samples.append(durationUs(d))
    }
    samples.sort()
    let mean = samples.reduce(0, +) / Double(samples.count)
    let r = BenchResult(
        name: name, iterations: iterations, meanUs: mean,
        medianUs: samples[samples.count / 2],
        p95Us: samples[min(samples.count - 1, Int(Double(samples.count) * 0.95))],
        minUs: samples[0], cpuUs: cpu / Double(iterations))
    let gap = gapMs > 0 ? " gap=\(gapMs)ms" : ""
    print(String(format: "  BENCH %@ n=%d%@: mean %.1f us, median %.1f us, p95 %.1f us, min %.1f us, cpu %.1f us",
                 name, iterations, gap, r.meanUs, r.medianUs, r.p95Us, r.minUs, r.cpuUs))
    return r
}

func section(_ title: String) {
    print("\n=== \(title) ===")
}

func unavailable(_ what: String, _ reason: String) {
    print("  UNAVAILABLE: \(what): \(reason)")
}

func fmtBytes(_ b: UInt64) -> String {
    let gb = Double(b) / 1_073_741_824
    if gb >= 1 { return String(format: "%.2f GiB", gb) }
    return String(format: "%.1f MiB", Double(b) / 1_048_576)
}

func machError(_ kr: kern_return_t) -> String {
    let s = String(cString: mach_error_string(kr))
    return String(format: "0x%08x (%@)", UInt32(bitPattern: kr), s)
}

func pad(_ s: String, _ width: Int) -> String {
    s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
}
