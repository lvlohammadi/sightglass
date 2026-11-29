# Architecture

How Sightglass is built: the modules, how data flows from the system to the menu bar, the concurrency model, the sampling tiers, and the definition of every number it shows. Requirements are in [PRD.md](PRD.md), design in [DESIGN.md](DESIGN.md), measured platform behaviour in [capabilities.md](capabilities.md).

## Modules

| Target | Owns | May import |
|---|---|---|
| `CSightglassPrivate` | C declarations for the few private system interfaces: the read-only SMC call, HID temperature services, IOReport, the responsible-process call. | system headers |
| `SightglassEngine` | Samplers behind protocols, the `Sampler` actor, attribution (owners, worktrees, remainder), formatting rules, figure definitions. No UI. | Foundation, IOKit, SystemConfiguration, Synchronization |
| `SightglassCLI` | Argument parsing and text and JSON output for `sightglass`. | `SightglassEngine` |
| `sightglass` | The command-line tool's entry point. | `SightglassCLI` |
| `SightglassUI` | Status items, panels, the main window, settings, view models, design tokens. | `SightglassEngine`, AppKit, SwiftUI |
| `SightglassApp` | The menu bar app's entry point only. | `SightglassUI` |

Other sessions add `SightglassHistory` (SQLite history), `SightglassDeveloper` (worktrees, agents, containers), `SightglassPackages` (package managers and caches) and `SightglassNetwork` (per-app traffic, quality, Wi-Fi). Each sits behind a protocol the UI consumes.

**Build decision.** The app is built with Swift Package Manager and wrapped into `build/Sightglass.app` by `scripts/make-app.sh` (Info.plist with `LSUIElement`, ad-hoc signature). Xcode 27.2 is installed and works with the same package (`swift build`, `swift test`), but no Xcode project is checked in: one build description keeps `swift build` and `swift test` the single source of truth, and nothing generated lands in the repository. Signing is ad hoc only; there is no Developer ID route (owner decision, 2026-11-29).

## Data flow

```
system interfaces ──► sources (one per subsystem, protocol + System… implementation)
                          │ raw cumulative counters, never rates
                          ▼
                   Sampler (actor, off the main thread)
                          │ calculators turn two readings into rates over measured time
                          │ attribution turns two process sweeps into owners + remainder
                          ▼
                   Snapshot (value type, one per tick) ──► AsyncStream (newest only)
                          │                                     │
                          ▼                                     ▼
                   history ring buffers              AppModel (@MainActor, @Observable)
                   (1 h at 1 s, in memory)                    │
                                                ┌──────────────┼──────────────┐
                                                ▼              ▼              ▼
                                         status items       panels       main window
```

- **Sources** read the system and return cumulative counters (`CoreTicks`, `MemoryCounters`, `InterfaceCounters`, per-disk `DiskIOSnapshot`, `ProcessSweep`). They never compute rates. Each has a protocol so tests replace it.
- **Calculators** (`CPUCalculator`, `MemoryCalculator`, `NetworkCalculator`, `DiskIOCalculator`) turn two readings and the measured elapsed time into `Reading` values. A first sample, a counter that went backwards or a zero interval gives `.unavailable`, never 0.
- **Attribution.** `OwnerClassifier` gives every readable process exactly one owner (container runtime, then model server, then agent session, then the app macOS holds responsible, with helpers folded in while their app runs). `OwnerAggregator` turns two sweeps into per-owner rates. `Remainder` is the machine's total minus the rows, so rows plus remainder add up. `WorktreeResolver` slices the same processes by git worktree.
- **The app** keeps no data of its own beyond what views need: the latest snapshot, owner lists ordered by `BandedRanking`, and a copy of the history only while a panel or window is open.

## Concurrency

- Swift 6 language mode, strict concurrency, everywhere.
- `Sampler` is an actor. One task sleeps until the next tier is due (10% tolerance), samples the due tiers, publishes one snapshot, and repeats. Rates use `CLOCK_UPTIME_RAW` (monotonic, stops during sleep, as the counters do).
- System sources are `Sendable`. The few that hold handles or caches keep them behind a `Mutex`; IOKit handles are wrapped in `IOObject`, released on deinit.
- `AppModel` and everything in `SightglassUI` run on the main actor. The model consumes the sampler's stream; views read the model through Observation.
- Snapshots are value types: nothing is shared mutably across the actor boundary.

## Sampling tiers

| Tier | Interval | What |
|---|---|---|
| Vitals | 1 s (0.5 to 5 s, setting) | CPU ticks, memory, interface counters, GPU, disk activity |
| Processes | 2 s while a panel or window shows per-process data, 5 s otherwise | process sweep, attribution, remainder; thread counts every third sweep while a view is open |
| Sensors | 5 s with a view open, 10 s otherwise | temperatures, fans, system power, battery, the app's own cost |
| Slow | 30 s | disk space (purgeable every 5 minutes), worktree branch names (every 5 minutes) |

A gap longer than five intervals (the Mac slept, the app was paused) drops the baseline instead of averaging across it. Readers that only a view needs stop when no view is open: the history copy, thread counts, the faster process and sensor tiers.

## History

In memory: one hour of every vitals series at the vitals interval (3,600 samples per series, ring buffers, a fixed amount of memory from the first tick). Graphs downsample by averaging buckets and keep gaps as gaps. Longer history, per-owner history and the SQLite store come from the `SightglassHistory` module; panels read history through a protocol so either source works.

## Menu bar item

Rasterised once per change into a bitmap and handed to the status bar button as an image (a template, so macOS tints it per menu bar; coloured only while a value needs attention). Each column is sized for its worst case (`StatusItemMetrics`), so labels and units are always drawn and the width never changes while running. AppKit re-renders every status item into the menu bar's replicas on each change (about 12 ms of main-thread time on macOS 27.2), so the item redraws only when what it shows changes, at most once per "Menu bar refresh" interval.

## Definitions of every number

Defined in code in `FigureDefinition.all` (`Sources/SightglassEngine/Core/Definitions.swift`); a test keeps this table in step with it.

- Memory is shown in binary units, as Activity Monitor does (1 GB = 2³⁰ bytes).
- Disk space is shown in decimal units, as Finder does (1 GB = 10⁹ bytes). Rates (network, disk) are decimal.
- Rates are a counter's change over the measured elapsed time between two reads, never over the nominal interval.
- Percentages and every other figure are rounded half up at display only; nothing is accumulated from rounded values.
- Unavailable is a dash with the reason on hover; estimates carry ≈.

| Figure | Unit | Window | Rounding | Source |
|---|---|---|---|---|
| CPU total | % of all cores | between two samples (1 s) | whole percent | per-core ticks from host_processor_info: (user + nice + system) / all ticks |
| CPU per core | % of that core | between two samples (1 s) | whole percent | the same ticks, one core |
| Busy cores | cores | between two samples | one decimal | CPU total × logical core count |
| CPU per owner | % of one core (Activity Monitor), or % of all cores by setting | between two process sweeps (2 s with a view open, 5 s otherwise) | one decimal below 10%, whole percent above | proc_pid_rusage user + system time, mach units converted with mach_timebase_info |
| Load average | runnable threads | 1, 5 and 15 minutes (kernel) | two decimals | getloadavg |
| Memory used | bytes, binary units (1 GB = 2³⁰ bytes) as Activity Monitor | instant | one decimal below 100 | host_statistics64: (internal − purgeable) + wired + compressor pages × page size |
| Memory composition | bytes, binary units | instant | one decimal below 100 | app = internal − purgeable; wired; compressed = compressor pages; cached = external + purgeable; free = the rest |
| Memory pressure | normal, warning, critical | instant | none | kern.memorystatus_vm_pressure_level 1, 2, 4 |
| Swap used | bytes, binary units | instant | one decimal below 100 | vm.swapusage |
| Memory per owner | bytes, binary units | instant at the sweep | one decimal below 100 | physical footprint (ri_phys_footprint), as Activity Monitor and top show |
| Network rate | bytes per second, decimal units (1 MB = 10⁶ bytes) | between two samples (1 s) | one decimal from 1 MB/s, whole KB/s below | 64-bit interface counters from the IFMIB_IFDATA sysctl; physical interfaces only in totals |
| Disk activity | bytes per second, decimal units | between two samples (1 s) | one decimal from 1 MB/s | IOBlockStorageDriver statistics, per disk, summed over disks present in both samples |
| Disk space | bytes, decimal units (1 GB = 10⁹ bytes) as Finder | instant (30 s tier) | one decimal below 100 | volume total and available capacity; available includes purgeable, read every 5 minutes and estimated in between |
| GPU use | % of the GPU | the driver's own short window | whole percent | IOAccelerator PerformanceStatistics, Device Utilization % |
| System power | watts | the controller's one-second reading | one decimal from 1 W, whole mW below | SMC key PSTR; the battery gauge's SystemLoad (60 s old) only as an estimate when the SMC fails |
| Energy per owner | watts | between two process sweeps | one decimal from 1 W, whole mW below | ri_energy_nj: energy of the CPU cores that ran the owner's processes; no GPU, display or memory |
| Temperature | °C | instant (5 s with a view open, 10 s otherwise) | whole degree | SMC: average of every performance-core (Tp*) and efficiency-core (Te*) sensor; estimated on chips not verified |
| Fan speed | revolutions per minute | instant | whole rpm | SMC F<n>Ac, read only |
| Battery | % of full charge; health % of design capacity | instant | whole percent | IOPSCopyPowerSourcesInfo; AppleSmartBattery BatteryData AppleRawMaxCapacity / DesignCapacity |
| Remainder | as the column it sits in | the same sweep window as the rows | as the column | machine total minus the sum of the rows; always an estimate; unavailable when the rows exceed the total |
| Sightglass itself | % of one core; bytes | sensor tier (5 or 10 s) | one decimal | the app's own rusage CPU time and physical footprint |
