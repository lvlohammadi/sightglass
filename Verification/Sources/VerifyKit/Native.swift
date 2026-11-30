import Darwin
import Foundation

/// Per-core tick counters, read here directly and independently of the engine's own reader.
public struct Ticks: Sendable, Equatable {
    public var user: Double, system: Double, idle: Double, nice: Double
    public init(user: Double, system: Double, idle: Double, nice: Double) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
    public var busy: Double { user + system + nice }
    public var all: Double { user + system + idle + nice }
}

/// CPU shares over a window, computed from two tick readings.
public struct CPUShares: Sendable {
    public var total: Double
    public var user: Double     // includes nice, as `top` and Sightglass both do
    public var system: Double
    public var idle: Double
    public var perCore: [Double]
    /// Average number of busy cores over the window.
    public var busyCores: Double { total * Double(perCore.count) }

    public init(from a: [Ticks], to b: [Ticks]) {
        var busy = 0.0, user = 0.0, system = 0.0, all = 0.0
        var cores: [Double] = []
        for i in 0..<min(a.count, b.count) {
            let du = b[i].user - a[i].user + b[i].nice - a[i].nice
            let ds = b[i].system - a[i].system
            let di = b[i].idle - a[i].idle
            let sum = du + ds + di
            cores.append(sum > 0 ? (du + ds) / sum : 0)
            busy += du + ds; user += du; system += ds; all += sum
        }
        total = all > 0 ? busy / all : 0
        self.user = all > 0 ? user / all : 0
        self.system = all > 0 ? system / all : 0
        idle = all > 0 ? 1 - total : 0
        perCore = cores
    }
}

/// Raw kernel memory counters, read directly with host_statistics64.
public struct VMCounters: Sendable, Equatable {
    public var pageSize: Double
    public var free, active, inactive, speculative, wired, compressor, purgeable, external, internalPages: Double
    public var storedInCompressor: Double
}

public enum Native {
    private static let host = mach_host_self()

    public static func coreTicks() -> [Ticks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        return (0..<Int(count)).map { i in
            let b = i * Int(CPU_STATE_MAX)
            func v(_ s: Int32) -> Double { Double(UInt32(bitPattern: info[b + Int(s)])) }
            return Ticks(user: v(CPU_STATE_USER), system: v(CPU_STATE_SYSTEM), idle: v(CPU_STATE_IDLE), nice: v(CPU_STATE_NICE))
        }
    }

    public static func vmCounters() -> VMCounters? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return nil }
        var page: vm_size_t = 0
        host_page_size(host, &page)
        return VMCounters(pageSize: Double(page), free: Double(stats.free_count), active: Double(stats.active_count),
                          inactive: Double(stats.inactive_count), speculative: Double(stats.speculative_count),
                          wired: Double(stats.wire_count), compressor: Double(stats.compressor_page_count),
                          purgeable: Double(stats.purgeable_count), external: Double(stats.external_page_count),
                          internalPages: Double(stats.internal_page_count),
                          storedInCompressor: Double(stats.total_uncompressed_pages_in_compressor))
    }

    /// Cycles and CPU time of one of this tool's own processes, split by core type: the kernel's
    /// performance-counter view of the frequency the process ran at, independent of IOReport.
    public struct CoreCounters: Sendable, Equatable {
        public var seconds: Double, pSeconds: Double, cycles: Double, pCycles: Double
        public init(seconds: Double, pSeconds: Double, cycles: Double, pCycles: Double) {
            self.seconds = seconds; self.pSeconds = pSeconds; self.cycles = cycles; self.pCycles = pCycles
        }
    }

    public static func coreCounters(_ pid: Int32) -> CoreCounters? {
        var info = rusage_info_v6()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        guard r == 0 else { return nil }
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let scale = Double(tb.numer) / Double(tb.denom) / 1e9
        return CoreCounters(seconds: Double(info.ri_user_time + info.ri_system_time) * scale,
                            pSeconds: Double(info.ri_user_ptime + info.ri_system_ptime) * scale,
                            cycles: Double(info.ri_cycles), pCycles: Double(info.ri_pcycles))
    }

    /// Average frequency of each core type between two readings of the same processes.
    /// P: Δ P-core cycles ÷ Δ P-core time. E: the rest. Nil where a type ran less than 50 ms.
    public static func frequencies(before: [CoreCounters], after: [CoreCounters]) -> (p: Double?, e: Double?) {
        var pc = 0.0, pt = 0.0, ec = 0.0, et = 0.0
        for (a, b) in zip(before, after) {
            pc += b.pCycles - a.pCycles; pt += b.pSeconds - a.pSeconds
            ec += (b.cycles - b.pCycles) - (a.cycles - a.pCycles); et += (b.seconds - b.pSeconds) - (a.seconds - a.pSeconds)
        }
        return (pt > 0.05 ? pc / pt : nil, et > 0.05 ? ec / et : nil)
    }

    /// `vm.swapusage` used bytes, read directly.
    public static func swapUsed() -> Double? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? Double(usage.xsu_used) : nil
    }

    /// CPU time and energy of one of this tool's own processes.
    public static func rusage(_ pid: Int32) -> (cpuSeconds: Double, energyJoules: Double)? {
        var info = rusage_info_v6()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        guard r == 0 else { return nil }
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let ns = Double(info.ri_user_time + info.ri_system_time) * Double(tb.numer) / Double(tb.denom)
        return (ns / 1e9, Double(info.ri_energy_nj) / 1e9)
    }

    /// Volume capacities through Foundation, read with a fresh URL so nothing is cached.
    public static func volume(_ path: String) -> (total: Double, available: Double, important: Double?)? {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let v = try? url.resourceValues(forKeys: keys), let total = v.volumeTotalCapacity,
              let available = v.volumeAvailableCapacity else { return nil }
        return (Double(total), Double(available), v.volumeAvailableCapacityForImportantUsage.map(Double.init))
    }
}

extension Native {
    /// Per-interface byte counters from the interface MIB, read here with this tool's own code.
    public static func interfaceBytes() -> [String: (rx: Double, tx: Double)] {
        var countMIB: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT]
        var count: Int32 = 0
        var length = MemoryLayout<Int32>.size
        guard sysctl(&countMIB, 5, &count, &length, nil, 0) == 0, count > 0 else { return [:] }
        var out: [String: (Double, Double)] = [:]
        for index in 1...count {
            var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL]
            var data = ifmibdata()
            var size = MemoryLayout<ifmibdata>.size
            guard sysctl(&mib, 6, &data, &size, nil, 0) == 0 else { continue }
            let name = withUnsafeBytes(of: data.ifmd_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !name.isEmpty { out[name] = (Double(data.ifmd_data.ifi_ibytes), Double(data.ifmd_data.ifi_obytes)) }
        }
        return out
    }
}

/// One background reading of every counter that has a rate in Sightglass.
public struct CounterSample: Sendable {
    public var time: Double
    public var ticks: [Ticks]
    public var interfaces: [String: (rx: Double, tx: Double)]
    public var disk: (read: Double, written: Double)?
    public var gpu: (utilization: Double?, memory: Double?)
    public var children: [Int32: Double]   // CPU seconds of this tool's load children
    public var swapUsed: Double? = nil
}

/// Reads the counters every few milliseconds in the background, so each reference can be
/// interpolated to the exact edges of a window Sightglass measured in another process.
public final class TickRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [CounterSample] = []
    private var thread: Thread?
    private var running = false
    private var childPids: [Int32] = []
    /// While set, the GPU counter is not read. The driver's utilisation figure covers the time
    /// since the previous read by any process, so reading it here would shorten Sightglass's window.
    private var gpuPaused = false
    public let interval: Double
    private let io = IORegistryReader()

    public func pauseGPU(_ paused: Bool) { lock.lock(); gpuPaused = paused; lock.unlock() }

    /// One read of the GPU counter now, for the quiet GPU step.
    public func readGPUOnce() -> (utilization: Double?, memory: Double?) { io.gpu() }

    public init(interval: Double = 0.01) { self.interval = interval }

    public func setChildren(_ pids: [Int32]) { lock.lock(); childPids = pids; lock.unlock() }

    public func start() {
        lock.lock(); running = true; lock.unlock()
        let t = Thread { [self] in
            while true {
                lock.lock(); let go = running; let pids = childPids; let skipGPU = gpuPaused; lock.unlock()
                if !go { break }
                var children: [Int32: Double] = [:]
                for pid in pids { if let r = Native.rusage(pid) { children[pid] = r.cpuSeconds } }
                let s = CounterSample(time: Clock.wall(), ticks: Native.coreTicks(), interfaces: Native.interfaceBytes(),
                                      disk: io.diskTotals(), gpu: skipGPU ? (nil, nil) : io.gpu(), children: children,
                                      swapUsed: Native.swapUsed())
                lock.lock()
                samples.append(s)
                // Keep the last two minutes.
                if samples.count > Int(120 / interval) { samples.removeFirst(samples.count - Int(120 / interval)) }
                lock.unlock()
                Thread.sleep(forTimeInterval: interval)
            }
        }
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
    }

    public func stop() { lock.lock(); running = false; lock.unlock() }

    /// The two samples around `time` and the interpolation fraction between them.
    private func around(_ time: Double) -> (CounterSample, CounterSample, Double)? {
        lock.lock(); defer { lock.unlock() }
        guard let first = samples.first, let last = samples.last, time >= first.time, time <= last.time else { return nil }
        var lo = 0, hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].time <= time { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        return (a, b, b.time > a.time ? (time - a.time) / (b.time - a.time) : 0)
    }

    private static func lerp(_ x: Double, _ y: Double, _ f: Double) -> Double { x + (y - x) * f }

    /// Counters linearly interpolated to `time`. Nil when outside the recorded span.
    public func ticks(at time: Double) -> [Ticks]? {
        guard let (a, b, f) = around(time) else { return nil }
        return zip(a.ticks, b.ticks).map { x, y in
            Ticks(user: Self.lerp(x.user, y.user, f), system: Self.lerp(x.system, y.system, f),
                  idle: Self.lerp(x.idle, y.idle, f), nice: Self.lerp(x.nice, y.nice, f))
        }
    }

    public func shares(from start: Double, to end: Double) -> CPUShares? {
        guard let a = ticks(at: start), let b = ticks(at: end) else { return nil }
        return CPUShares(from: a, to: b)
    }

    /// Bytes per second of one interface between two instants.
    public func interfaceRate(_ name: String, from start: Double, to end: Double) -> (rx: Double, tx: Double)? {
        guard let (a0, b0, f0) = around(start), let (a1, b1, f1) = around(end), end > start,
              let x0 = a0.interfaces[name], let y0 = b0.interfaces[name], let x1 = a1.interfaces[name], let y1 = b1.interfaces[name] else { return nil }
        let rx = Self.lerp(x1.rx, y1.rx, f1) - Self.lerp(x0.rx, y0.rx, f0)
        let tx = Self.lerp(x1.tx, y1.tx, f1) - Self.lerp(x0.tx, y0.tx, f0)
        return (rx / (end - start), tx / (end - start))
    }

    /// The samples just before and just after `time`.
    private func bounds(_ time: Double) -> (CounterSample, CounterSample)? {
        guard let (a, b, _) = around(time) else { return nil }
        return (a, b)
    }

    /// The exact range a rate can take for a counter that only grows: the fewest units are those
    /// between the read after the start and the read before the end, the most those between the
    /// read before the start and the read after the end. No interpolation, so a burst between two
    /// reads at an edge cannot be misplaced, whatever the spacing of the reads.
    public static func counterRange(start: Double, end: Double, before s: (Double, Double)?, after e: (Double, Double)?) -> ClosedRange<Double>? {
        // s = (value at the read before the start, value at the read after the start); e likewise for the end.
        guard let s, let e, end > start else { return nil }
        let low = max(0, e.0 - s.1) / (end - start), high = max(0, e.1 - s.0) / (end - start)
        return min(low, high)...max(low, high)
    }

    public func interfaceRateRange(_ name: String, from start: Double, to end: Double, received: Bool) -> ClosedRange<Double>? {
        guard let (a0, b0) = bounds(start), let (a1, b1) = bounds(end) else { return nil }
        func v(_ x: CounterSample) -> Double? { x.interfaces[name].map { received ? $0.rx : $0.tx } }
        guard let s0 = v(a0), let s1 = v(b0), let e0 = v(a1), let e1 = v(b1) else { return nil }
        return Self.counterRange(start: start, end: end, before: (s0, s1), after: (e0, e1))
    }

    public func diskRateRange(from start: Double, to end: Double, read: Bool) -> ClosedRange<Double>? {
        guard let (a0, b0) = bounds(start), let (a1, b1) = bounds(end) else { return nil }
        func v(_ x: CounterSample) -> Double? { x.disk.map { read ? $0.read : $0.written } }
        guard let s0 = v(a0), let s1 = v(b0), let e0 = v(a1), let e1 = v(b1) else { return nil }
        return Self.counterRange(start: start, end: end, before: (s0, s1), after: (e0, e1))
    }

    /// The range a level's change per second can take between two instants, from the reads on either
    /// side of each: the level at the start lies between its two reads, likewise at the end.
    public static func levelChangeRange(start: Double, end: Double, before s: (Double, Double), after e: (Double, Double)) -> ClosedRange<Double>? {
        guard end > start else { return nil }
        let low = (min(e.0, e.1) - max(s.0, s.1)) / (end - start), high = (max(e.0, e.1) - min(s.0, s.1)) / (end - start)
        return low...high
    }

    public func swapGrowthRange(from start: Double, to end: Double) -> ClosedRange<Double>? {
        guard let (a0, b0) = bounds(start), let (a1, b1) = bounds(end),
              let s0 = a0.swapUsed, let s1 = b0.swapUsed, let e0 = a1.swapUsed, let e1 = b1.swapUsed else { return nil }
        return Self.levelChangeRange(start: start, end: end, before: (s0, s1), after: (e0, e1))
    }

    /// GPU utilisation readings (each the driver's ~10 ms figure) taken inside a window, for its average.
    public func gpuReadings(from start: Double, to end: Double) -> [Double] {
        lock.lock(); defer { lock.unlock() }
        return samples.filter { $0.time >= start && $0.time <= end }.compactMap(\.gpu.utilization)
    }

    /// The longest gap between two consecutive reads in a window: how well the reference resolves it.
    public func longestGap(from start: Double, to end: Double) -> Double {
        lock.lock(); defer { lock.unlock() }
        let t = samples.map(\.time).filter { $0 >= start - 0.5 && $0 <= end + 0.5 }
        return zip(t, t.dropFirst()).map { $1 - $0 }.max() ?? 0
    }

    public func interfaceNames(at time: Double) -> [String] { around(time).map { Array($0.0.interfaces.keys) } ?? [] }

    public func diskRate(from start: Double, to end: Double) -> (read: Double, written: Double)? {
        guard let (a0, b0, f0) = around(start), let (a1, b1, f1) = around(end), end > start,
              let x0 = a0.disk, let y0 = b0.disk, let x1 = a1.disk, let y1 = b1.disk else { return nil }
        return ((Self.lerp(x1.read, y1.read, f1) - Self.lerp(x0.read, y0.read, f0)) / (end - start),
                (Self.lerp(x1.written, y1.written, f1) - Self.lerp(x0.written, y0.written, f0)) / (end - start))
    }

    /// GPU readings at the sample nearest `time`, with the range seen within ±`slack` seconds.
    public func gpu(near time: Double, slack: Double) -> (utilization: ClosedRange<Double>?, memory: ClosedRange<Double>?) {
        lock.lock(); defer { lock.unlock() }
        let near = samples.filter { abs($0.time - time) <= slack }
        let u = near.compactMap(\.gpu.utilization), m = near.compactMap(\.gpu.memory)
        return (u.isEmpty ? nil : u.min()!...u.max()!, m.isEmpty ? nil : m.min()!...m.max()!)
    }

    /// CPU share of one core of a load child between two instants.
    public func childCPU(_ pid: Int32, from start: Double, to end: Double) -> Double? {
        guard let (a0, b0, f0) = around(start), let (a1, b1, f1) = around(end), end > start,
              let x0 = a0.children[pid], let y0 = b0.children[pid], let x1 = a1.children[pid], let y1 = b1.children[pid] else { return nil }
        return (Self.lerp(x1, y1, f1) - Self.lerp(x0, y0, f0)) / (end - start)
    }
}
