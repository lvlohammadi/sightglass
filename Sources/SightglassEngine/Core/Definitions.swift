/// The definition of every figure Sightglass shows: what it measures, its unit, the window
/// it covers, how it is rounded, and where it comes from. One place, so the views, the
/// command-line tool and `docs/ARCHITECTURE.md` cannot drift apart; a test checks that
/// the document lists every entry.
///
/// Rules that apply to all of them:
/// - Rates are a counter's change divided by the measured elapsed time between two reads
///   from a monotonic clock, never by the nominal interval.
/// - Values are kept unrounded; rounding (half up) happens only when a figure is displayed,
///   and nothing is ever summed from rounded values.
/// - A reading that cannot be trusted is unavailable and shown as a dash, never as 0.
public struct FigureDefinition: Sendable, Equatable {
    public var name: String
    public var unit: String
    public var window: String
    public var rounding: String
    public var source: String

    public static let all: [FigureDefinition] = [
        .init(name: "CPU total", unit: "% of all cores", window: "between two samples (1 s)", rounding: "whole percent",
              source: "per-core ticks from host_processor_info: (user + nice + system) / all ticks"),
        .init(name: "CPU per core", unit: "% of that core", window: "between two samples (1 s)", rounding: "whole percent",
              source: "the same ticks, one core"),
        .init(name: "Busy cores", unit: "cores", window: "between two samples", rounding: "one decimal",
              source: "CPU total × logical core count"),
        .init(name: "CPU per owner", unit: "% of one core (Activity Monitor), or % of all cores by setting", window: "between two process sweeps (2 s with a view open, 5 s otherwise)",
              rounding: "one decimal below 10%, whole percent above", source: "proc_pid_rusage user + system time, mach units converted with mach_timebase_info"),
        .init(name: "Load average", unit: "runnable threads", window: "1, 5 and 15 minutes (kernel)", rounding: "two decimals", source: "getloadavg"),
        .init(name: "Memory used", unit: "bytes, binary units (1 GB = 2³⁰ bytes) as Activity Monitor", window: "instant",
              rounding: "one decimal below 100", source: "host_statistics64: (internal − purgeable) + wired + compressor pages × page size"),
        .init(name: "Memory composition", unit: "bytes, binary units", window: "instant", rounding: "one decimal below 100",
              source: "app = internal − purgeable; wired; compressed = compressor pages; cached = external + purgeable; free = the rest"),
        .init(name: "Memory pressure", unit: "normal, warning, critical", window: "instant", rounding: "none", source: "kern.memorystatus_vm_pressure_level 1, 2, 4"),
        .init(name: "Swap used", unit: "bytes, binary units", window: "instant", rounding: "one decimal below 100", source: "vm.swapusage"),
        .init(name: "Memory per owner", unit: "bytes, binary units", window: "instant at the sweep", rounding: "one decimal below 100",
              source: "physical footprint (ri_phys_footprint), as Activity Monitor and top show"),
        .init(name: "Network rate", unit: "bytes per second, decimal units (1 MB = 10⁶ bytes)", window: "between two samples (1 s)",
              rounding: "one decimal from 1 MB/s, whole KB/s below", source: "64-bit interface counters from the IFMIB_IFDATA sysctl; physical interfaces only in totals"),
        .init(name: "Disk activity", unit: "bytes per second, decimal units", window: "between two samples (1 s)", rounding: "one decimal from 1 MB/s",
              source: "IOBlockStorageDriver statistics, per disk, summed over disks present in both samples"),
        .init(name: "Disk space", unit: "bytes, decimal units (1 GB = 10⁹ bytes) as Finder", window: "instant (30 s tier)",
              rounding: "one decimal below 100", source: "volume total and available capacity; available includes purgeable, read every 5 minutes and estimated in between"),
        .init(name: "GPU use", unit: "% of the GPU", window: "the driver's own short window", rounding: "whole percent", source: "IOAccelerator PerformanceStatistics, Device Utilization %"),
        .init(name: "System power", unit: "watts", window: "the controller's one-second reading", rounding: "one decimal from 1 W, whole mW below",
              source: "SMC key PSTR; the battery gauge's SystemLoad (60 s old) only as an estimate when the SMC fails"),
        .init(name: "Energy per owner", unit: "watts", window: "between two process sweeps", rounding: "one decimal from 1 W, whole mW below",
              source: "ri_energy_nj: energy of the CPU cores that ran the owner's processes; no GPU, display or memory"),
        .init(name: "Temperature", unit: "°C", window: "instant (5 s with a view open, 10 s otherwise)", rounding: "whole degree",
              source: "SMC: average of every performance-core (Tp*) and efficiency-core (Te*) sensor; estimated on chips not verified"),
        .init(name: "Fan speed", unit: "revolutions per minute", window: "instant", rounding: "whole rpm", source: "SMC F<n>Ac, read only"),
        .init(name: "Battery", unit: "% of full charge; health % of design capacity", window: "instant", rounding: "whole percent",
              source: "IOPSCopyPowerSourcesInfo; AppleSmartBattery BatteryData AppleRawMaxCapacity / DesignCapacity"),
        .init(name: "Remainder", unit: "as the column it sits in", window: "the same sweep window as the rows", rounding: "as the column",
              source: "machine total minus the sum of the rows; always an estimate; unavailable when the rows exceed the total"),
        .init(name: "Sightglass itself", unit: "% of one core; bytes", window: "sensor tier (5 or 10 s)", rounding: "one decimal",
              source: "the app's own rusage CPU time and physical footprint"),
    ]
}
