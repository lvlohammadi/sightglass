import Foundation
import SightglassEngine

/// Container figures computed exactly as the `docker stats` command computes them
/// (docker/cli `cli/command/container/stats_helpers.go`), so the two always agree
/// on the same raw sample.
///
/// - **CPU %** = (Δ container CPU time ÷ Δ system CPU time) × online CPUs × 100,
///   where Δ is between two samples of `cpu_stats.cpu_usage.total_usage` and
///   `cpu_stats.system_cpu_usage`, and online CPUs is `online_cpus` (or the length
///   of `percpu_usage` when that is 0). 100% is one CPU of the runtime's virtual
///   machine fully busy, not one core of the Mac. When system time advanced but
///   container time did not, the result is 0, as in `docker stats`. When there is
///   no earlier sample, or the counters went backwards (the container restarted),
///   it is unavailable; `docker stats` prints 0 there.
/// - **Memory used** = `memory_stats.usage` minus the inactive file cache:
///   `stats.total_inactive_file` on cgroup v1, `stats.inactive_file` on v2, each
///   subtracted only when smaller than usage.
/// - **Memory %** = used ÷ `memory_stats.limit` × 100. The limit is the container's
///   own limit, or the virtual machine's memory when it has none.
/// - **Network** = the sum of `rx_bytes` and `tx_bytes` over every interface, since the container started.
/// - **Block I/O** = the sum of `io_service_bytes_recursive` entries whose `op` starts
///   with "r" (read) or "w" (write), case-insensitive, since the container started.
/// - **PIDs** = `pids_stats.current`.
enum ContainerStatsCalculator {
    /// CPU percent between `previous` and `current`. See the type's documentation.
    static func cpuPercent(previous: DockerStats.CPUStats?, current: DockerStats.CPUStats?) -> Reading<Double> {
        guard let current, let total = current.cpuUsage?.totalUsage, let system = current.systemCPUUsage else {
            return .unavailable(String(localized: "The runtime did not report CPU counters", bundle: .sightglass))
        }
        guard let previous, let previousTotal = previous.cpuUsage?.totalUsage,
              let previousSystem = previous.systemCPUUsage, previousSystem > 0 else {
            return .unavailable(String(localized: "Needs a second sample", bundle: .sightglass))
        }
        var online = Double(current.onlineCPUs ?? 0)
        if online == 0 { online = Double(current.cpuUsage?.perCPUUsage?.count ?? 0) }
        guard online > 0 else { return .unavailable(String(localized: "The runtime did not report how many CPUs are online", bundle: .sightglass)) }
        guard system >= previousSystem, total >= previousTotal else {
            return .unavailable(String(localized: "The counters restarted between samples", bundle: .sightglass))
        }
        let cpuDelta = Double(total) - Double(previousTotal)
        let systemDelta = Double(system) - Double(previousSystem)
        guard systemDelta > 0 else { return .unavailable(String(localized: "No time passed between the two samples", bundle: .sightglass)) }
        guard cpuDelta > 0 else { return .measured(0) }
        return .measured(cpuDelta / systemDelta * online * 100)
    }

    /// Memory in use without the inactive file cache.
    static func memoryUsed(_ memory: DockerStats.MemoryStats?) -> Reading<UInt64> {
        guard let memory, let usage = memory.usage else { return .unavailable(String(localized: "The runtime did not report memory use", bundle: .sightglass)) }
        let stats = memory.stats ?? [:]
        if let inactive = stats["total_inactive_file"], inactive < usage { return .measured(usage - inactive) }
        if let inactive = stats["inactive_file"], inactive < usage { return .measured(usage - inactive) }
        return .measured(usage)
    }

    /// The memory limit the percentage is taken against.
    static func memoryLimit(_ memory: DockerStats.MemoryStats?) -> Reading<UInt64> {
        guard let limit = memory?.limit, limit > 0 else { return .unavailable(String(localized: "The runtime did not report a memory limit", bundle: .sightglass)) }
        return .measured(limit)
    }

    /// Used ÷ limit × 100.
    static func memoryPercent(_ memory: DockerStats.MemoryStats?) -> Reading<Double> {
        memoryUsed(memory).combined(with: memoryLimit(memory)) { used, limit in Double(used) / Double(limit) * 100 }
    }

    /// Received and sent bytes since the container started, summed over interfaces.
    static func network(_ networks: [String: DockerStats.NetworkStats]?) -> (received: Reading<UInt64>, sent: Reading<UInt64>) {
        guard let networks else {
            let reason = "No network statistics (host or no networking)"
            return (.unavailable(reason), .unavailable(reason))
        }
        var rx: UInt64 = 0, tx: UInt64 = 0
        for n in networks.values {
            rx &+= n.rxBytes ?? 0
            tx &+= n.txBytes ?? 0
        }
        return (.measured(rx), .measured(tx))
    }

    /// Bytes read and written since the container started.
    static func blockIO(_ blkio: DockerStats.BlkioStats?) -> (read: Reading<UInt64>, written: Reading<UInt64>) {
        guard let entries = blkio?.ioServiceBytesRecursive else {
            // docker stats shows 0B / 0B here; the runtime simply reported nothing.
            return (.measured(0), .measured(0))
        }
        var read: UInt64 = 0, written: UInt64 = 0
        for e in entries {
            switch e.op?.first {
            case "r", "R": read &+= e.value ?? 0
            case "w", "W": written &+= e.value ?? 0
            default: break
            }
        }
        return (.measured(read), .measured(written))
    }
}

/// Byte formatting identical to `docker stats`: binary units with four significant
/// digits for memory (`46.43MiB`), decimal units with three for I/O (`1.71kB`).
public enum DockerStatsFormat {
    /// go-units `BytesSize`: `%.4g` in KiB, MiB, GiB …
    public static func binary(_ value: Double) -> String {
        format(value, base: 1024, units: ["B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB", "ZiB", "YiB"], precision: 4)
    }

    /// go-units `HumanSizeWithPrecision(value, 3)`: `%.3g` in kB, MB, GB …
    public static func decimal(_ value: Double) -> String {
        format(value, base: 1000, units: ["B", "kB", "MB", "GB", "TB", "PB", "EB", "ZB", "YB"], precision: 3)
    }

    /// `%.2f%%`.
    public static func percent(_ value: Double) -> String { String(format: "%.2f%%", value) }

    static func format(_ value: Double, base: Double, units: [String], precision: Int) -> String {
        var size = value
        var index = 0
        while size >= base, index < units.count - 1 {
            size /= base
            index += 1
        }
        return String(format: "%.\(precision)g", size) + units[index]
    }
}
