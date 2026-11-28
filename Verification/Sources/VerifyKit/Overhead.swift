import Darwin
import Foundation

/// The cost of a running process measured from outside, the way PRD §9 states its budget:
/// CPU as a share of one core averaged over the run, physical footprint, and energy.
public struct OverheadResult: Sendable {
    public var seconds: Double
    public var cpuShareOfOneCore: Double
    public var watts: Double
    public var footprintLast: Double
    public var footprintPeak: Double
    public var footprintMedian: Double
    public var wakeupsPerSecond: Double
    public var samples: Int
}

public enum Overhead {
    struct Read { var time: Double; var cpu: Double; var energy: Double; var footprint: Double; var wakeups: Double }

    static func read(_ pid: Int32) -> Read? {
        var info = rusage_info_v6()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        guard r == 0 else { return nil }
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let cpu = Double(info.ri_user_time + info.ri_system_time) * Double(tb.numer) / Double(tb.denom) / 1e9
        return Read(time: Clock.wall(), cpu: cpu, energy: Double(info.ri_energy_nj) / 1e9, footprint: Double(info.ri_phys_footprint),
                    wakeups: Double(info.ri_pkg_idle_wkups + info.ri_interrupt_wkups))
    }

    /// Samples `pid` every `every` seconds for `seconds`. Nil if the process cannot be read or exits.
    public static func measure(pid: Int32, seconds: Double, every: Double = 10, log: (String) -> Void = { _ in }) -> OverheadResult? {
        guard let first = read(pid) else { return nil }
        var footprints = [first.footprint]
        var last = first
        let end = first.time + seconds
        while Clock.wall() < end {
            Thread.sleep(forTimeInterval: min(every, max(0, end - Clock.wall())))
            guard let r = read(pid) else { return nil }
            footprints.append(r.footprint)
            last = r
            log(String(format: "t=%5.0f s  cpu so far %.3f%% of one core  footprint %.1f MiB", r.time - first.time,
                       (r.cpu - first.cpu) / (r.time - first.time) * 100, r.footprint / 1_048_576))
        }
        let dt = last.time - first.time
        return OverheadResult(seconds: dt, cpuShareOfOneCore: (last.cpu - first.cpu) / dt, watts: (last.energy - first.energy) / dt,
                              footprintLast: last.footprint, footprintPeak: footprints.max() ?? 0,
                              footprintMedian: Stats.median(footprints) ?? 0, wakeupsPerSecond: (last.wakeups - first.wakeups) / dt,
                              samples: footprints.count)
    }
}
