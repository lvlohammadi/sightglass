/// The definition of every figure Sightglass shows: what it measures, its unit and base, the
/// window and clock it covers, how it is rounded, and where it comes from. One place, so the
/// views, the command-line tool and `docs/ARCHITECTURE.md` cannot drift apart: the document's
/// table is `FigureDefinition.markdownTable`, and a test checks it is there word for word.
///
/// Rules that apply to all of them:
/// - Rates are a counter's change divided by the measured elapsed time between two reads of
///   `CLOCK_UPTIME_RAW`, never by the nominal interval. That clock stops while the Mac sleeps,
///   as the counters do. The first sample of a rate is unavailable, never zero.
/// - Values are kept unrounded; rounding (half up) happens only when a figure is displayed,
///   and nothing is ever summed from rounded values.
/// - A measured non-zero value is never displayed as zero: below the last shown digit it
///   reads "<1", "<0.1" or "<1 mW" (`Format.fixed`).
/// - A reading that cannot be trusted is unavailable and shown as a dash, never as 0. A sum
///   or remainder with a missing or estimated part is marked estimated (≈).
/// - Memory uses binary units (1 GB = 2³⁰ bytes, as Activity Monitor); storage and rates use
///   decimal units (1 GB = 10⁹ bytes, as Finder and network tools).
/// - JSON dates are ISO 8601 in UTC with microseconds.
public struct FigureDefinition: Sendable, Equatable {
    public var name: String
    /// The unit, and for a share, what 100% (or 1.0 in JSON) means.
    public var unit: String
    public var window: String
    /// The clock that times the window, or why none is needed.
    public var clock: String
    public var rounding: String
    public var source: String

    static let uptime = "CLOCK_UPTIME_RAW (stops in sleep)"
    /// Read rates come from `PerformancePolicy`; `top` and `vitals` use their --interval.
    static let vitals = "between two reads: 1 s while a view shows it; otherwise by performance mode (Efficient: the menu bar refresh if shown there, else 10 s; Balanced 2 s; Detailed 1 s)"
    static let sweep = "between two process sweeps: 2 s with a view open; otherwise Efficient 30 s, Balanced 10 s, Detailed 5 s"
    static let sensorsWindow = "instant, read every 5 s with a view open; otherwise Efficient 30 s, Balanced 10 s, Detailed 5 s"
    static let ratio = "none: a ratio of tick counts"
    static let instant = "none: one read"

    public static let all: [FigureDefinition] = [
        .init(name: "CPU total", unit: "% of all cores (100% = every core busy); JSON 0–1", window: vitals, clock: ratio,
              rounding: "whole percent", source: "per-core ticks from host_processor_info: (user + nice + system) ÷ all ticks; estimated when a core's counter reset"),
        .init(name: "CPU per core", unit: "% of that core", window: vitals, clock: ratio, rounding: "whole percent",
              source: "the same ticks, one core; P and E averages are the plain mean of the cluster's cores"),
        .init(name: "Busy cores", unit: "cores (1.0 = one core busy)", window: "between two samples; in `top`, the process window", clock: ratio,
              rounding: "one decimal (two in `top`)", source: "CPU total × logical core count"),
        .init(name: "CPU per owner or process", unit: "% of one core (100% = one core busy), as Activity Monitor; or % of all cores by setting", window: sweep,
              clock: uptime, rounding: "one decimal below 100%, whole from 100% (Format.cpuPercent)", source: "proc_pid_rusage user + system time, mach units converted with mach_timebase_info"),
        .init(name: "Load average", unit: "runnable threads", window: "1, 5 and 15 minutes", clock: "the kernel's own", rounding: "two decimals", source: "getloadavg"),
        .init(name: "Memory used", unit: "bytes, binary; % of physical memory", window: "instant", clock: instant,
              rounding: "one decimal below 100 GB; whole percent", source: "host_statistics64: (internal − purgeable) + wired + compressor pages, × page size"),
        .init(name: "Memory composition", unit: "bytes, binary; parts add up to physical memory", window: "instant", clock: instant, rounding: "one decimal below 100 GB",
              source: "app = internal − purgeable; wired; compressed = compressor pages; cached = external + purgeable; free = free_count (vm_stat free + speculative); other = the rest, estimated"),
        .init(name: "Memory pressure", unit: "normal, warning, critical", window: "instant", clock: instant, rounding: "none", source: "kern.memorystatus_vm_pressure_level 1, 2, 4"),
        .init(name: "Swap used", unit: "bytes, binary", window: "instant", clock: instant, rounding: "one decimal below 100 GB", source: "vm.swapusage"),
        .init(name: "Memory per owner", unit: "bytes, binary", window: "instant at the sweep", clock: instant, rounding: "one decimal below 100 GB",
              source: "physical footprint (ri_phys_footprint), as Activity Monitor and footprint(1)"),
        .init(name: "Network rate", unit: "bytes per second, decimal", window: vitals, clock: uptime,
              rounding: "one decimal from 1 MB/s; whole KB/s from 10 KB/s; one decimal KB/s below", source: "64-bit counters from the IFMIB_IFDATA sysctl; totals count physical interfaces only (tunnel bytes also cross one)"),
        .init(name: "VPN", unit: "on (with the tunnel interface) or off; always an estimate", window: "until the network configuration changes, at most 2 minutes", clock: uptime,
              rounding: "none", source: "routes of 16 internet destinations, point-to-point interfaces and VPN services in System Settings (SightglassNetwork TunnelDetector); never traffic"),
        .init(name: "Disk activity", unit: "bytes per second, decimal", window: vitals, clock: uptime, rounding: "as network rate",
              source: "IOBlockStorageDriver statistics, per disk, summed over disks present in both samples"),
        .init(name: "Disk space", unit: "bytes, decimal (as Finder)", window: "instant (30 s tier)", clock: instant,
              rounding: "one decimal below 100 GB; menu bar whole GB", source: "volumeTotalCapacity and volumeAvailableCapacityForImportantUsage (available includes purgeable)"),
        .init(name: "GPU use", unit: "% of the GPU", window: "from the previous read of the counter by any process to this read: Sightglass's sampling interval when nothing else reads it; another monitor reading it shortens the window", clock: "the driver's own", rounding: "whole percent",
              source: "IOAccelerator PerformanceStatistics, Device Utilization %; no cumulative GPU busy counter exists to recompute it over a chosen window (IOReport GPUPH is power-state residency, not busy time)"),
        .init(name: "GPU power", unit: "watts, the GPU alone", window: "between two reads of the GPU feed while a view shows it (1 s with the Power panel open)", clock: uptime,
              rounding: "one decimal from 1 W, whole mW below", source: "IOReport Energy Model, channel GPU Energy (nJ): the GPU's own energy counter, read twice and divided by the time between; agrees with the SMC's instant GPU power key (PG0C) on average"),
        .init(name: "System power", unit: "watts, the whole machine (SoC, memory, display, storage)", window: "the controller's reading, updated about once a second; follows a load change within about 1.5 s", clock: "the SMC's own",
              rounding: "one decimal from 1 W, whole mW below; menu bar one decimal below 10 W", source: "SMC key PSTR; the battery gauge's SystemLoad (60 s average) only as an estimate when the SMC fails"),
        .init(name: "Energy per owner", unit: "watts", window: sweep, clock: uptime, rounding: "one decimal from 1 W, whole mW below",
              source: "ri_energy_nj: energy the kernel charges to the CPU cores that ran the owner's processes; no GPU, display or memory. One busy P core ≈ 4 W, a lightly used E core a few mW"),
        .init(name: "Temperature", unit: "°C", window: sensorsWindow, clock: instant, rounding: "whole degree",
              source: "SMC: mean of every performance-core (Tp*) and efficiency-core (Te*) sensor; the hottest is listed separately"),
        .init(name: "Fan speed", unit: "revolutions per minute", window: "instant", clock: instant, rounding: "whole rpm", source: "SMC F<n>Ac, read only"),
        .init(name: "Battery charge", unit: "% of full charge", window: "instant", clock: instant, rounding: "whole percent", source: "IOPSCopyPowerSourcesInfo current ÷ max capacity"),
        .init(name: "Battery health", unit: "% of design capacity, as System Settings shows it", window: "read at most once an hour", clock: uptime, rounding: "whole percent",
              source: "System Settings' Maximum Capacity via system_profiler SPPowerDataType; estimated as NominalChargeCapacity ÷ DesignCapacity if that fails"),
        .init(name: "Attributed share", unit: "% of busy cores", window: "the process window", clock: uptime, rounding: "whole percent",
              source: "sum of the owner rows' CPU ÷ busy cores over the same window"),
        .init(name: "Remainder", unit: "as the column it sits in", window: "the same sweep window as the rows", clock: uptime, rounding: "as the column",
              source: "machine total minus the sum of the rows (other users, macOS, processes that ended); always an estimate; unavailable when the rows exceed the total"),
        .init(name: "Timestamps", unit: "ISO 8601, UTC, microseconds", window: "when the sample was taken", clock: "wall clock", rounding: "none",
              source: "Date at the sample; each feed's read window in `windows`; boot time from kern.boottime (seconds and microseconds)"),
        .init(name: "Sightglass itself", unit: "% of one core; bytes, binary", window: sensorsWindow, clock: uptime, rounding: "as CPU per owner",
              source: "the app's own rusage CPU time and physical footprint"),
    ]

    /// The table `docs/ARCHITECTURE.md` carries under "Definitions of every number".
    public static var markdownTable: String {
        func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|") }
        var lines = ["| Figure | Unit and base | Window | Clock | Rounding shown | Source |", "|---|---|---|---|---|---|"]
        for f in all {
            lines.append("| \(cell(f.name)) | \(cell(f.unit)) | \(cell(f.window)) | \(cell(f.clock)) | \(cell(f.rounding)) | \(cell(f.source)) |")
        }
        return lines.joined(separator: "\n")
    }
}
