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

/// Reads the tick counters every few milliseconds in the background, so the reference can
/// be interpolated to the exact edges of a window Sightglass measured in another process.
public final class TickRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [(time: Double, ticks: [Ticks])] = []
    private var thread: Thread?
    private var running = false
    public let interval: Double

    public init(interval: Double = 0.01) { self.interval = interval }

    public func start() {
        lock.lock(); running = true; lock.unlock()
        let t = Thread { [self] in
            while true {
                lock.lock(); let go = running; lock.unlock()
                if !go { break }
                let ticks = Native.coreTicks()
                let now = Clock.wall()
                lock.lock()
                samples.append((now, ticks))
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

    /// Counters linearly interpolated to `time`. Nil when outside the recorded span.
    public func ticks(at time: Double) -> [Ticks]? {
        lock.lock(); defer { lock.unlock() }
        guard let first = samples.first, let last = samples.last, time >= first.time, time <= last.time else { return nil }
        var lo = 0, hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].time <= time { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        let f = b.time > a.time ? (time - a.time) / (b.time - a.time) : 0
        return zip(a.ticks, b.ticks).map { x, y in
            Ticks(user: x.user + (y.user - x.user) * f, system: x.system + (y.system - x.system) * f,
                  idle: x.idle + (y.idle - x.idle) * f, nice: x.nice + (y.nice - x.nice) * f)
        }
    }

    public func shares(from start: Double, to end: Double) -> CPUShares? {
        guard let a = ticks(at: start), let b = ticks(at: end) else { return nil }
        return CPUShares(from: a, to: b)
    }
}
