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

The module targets, all used by the app and the command-line tool: `SightglassHistory` (SQLite history), `SightglassDeveloper` (worktrees, agents, containers), `SightglassPackages` (package managers and caches), `SightglassNetwork` (per-app traffic, quality, Wi-Fi), `SightglassAI` (model servers, coding-tool usage, provider status), `SightglassInsights` (findings, cause chains, alert rules) and `SightglassHelperKit` (the optional privileged helper's protocol; the helper itself is `sightglass-helper`). Each sits behind a protocol the UI consumes; their stores are built lazily, when a view first reads them.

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
- `Sampler` is an actor. One task at utility priority sleeps until the next feed is due (with the plan's timer tolerance), reads the due feeds, publishes one snapshot, and repeats. Rates use `CLOCK_UPTIME_RAW` (monotonic, stops during sleep, as the counters do).
- System sources are `Sendable`. The few that hold handles or caches keep them behind a `Mutex`; IOKit handles are wrapped in `IOObject`, released on deinit.
- `AppModel` and everything in `SightglassUI` run on the main actor. The model consumes the sampler's stream; views read the model through Observation.
- Snapshots are value types: nothing is shared mutably across the actor boundary.

## Performance modes and sampling

What the engine reads, and how often, is decided in one place: `PerformancePolicy.plan(mode:power:demand:)`, a pure function of the performance mode, the power state and what is on screen. It returns a `SamplingPlan` with an interval for each feed; a feed with no interval is never read. `PerformanceController` (in `SightglassUI/Models`) gathers the inputs and gives the sampler a new plan when one changes.

| Feed | Efficient | Balanced | Detailed | While a view shows it |
|---|---|---|---|---|
| CPU, memory, network | the menu bar refresh if it shows them, else 10 s | 2 s | 1 s | 1 s |
| GPU, disk activity | 10 s | 2 s | 1 s | 1 s |
| Sensors (temperatures, fans, own cost), battery and system power | 30 s (5 s if the menu bar shows them) | 10 s | 5 s | 5 s |
| Process sweep and attribution | 30 s | 10 s | 5 s | 2 s; thread counts every third sweep in the CPU panel and the window |
| Disk space | 120 s | 60 s | 30 s | 30 s |

- **Efficient is the default.** With only the menu bar it reads what the menu bar shows at its refresh (2 s by default) and everything else just often enough to keep the hour of history.
- **A view opens:** its feeds go to full rate at once (the sampler restarts its wait so a 30 s sleep does not delay the panel) and stay there 10 s after it closes.
- **Power:** on battery, in Low Power Mode or under serious thermal pressure the mode in effect steps once toward Efficient.
- **Wake-ups:** a slow feed that would come due before the next wake-up is read on the current one, so the engine wakes only at the pace of its fastest feed; nothing is read early.
- **Gaps:** a feed whose last read is more than five of its intervals old (the Mac slept, the app was paused) starts a new window instead of averaging across it.
- **What the recorder can keep per mode.** The SQLite recorder stores what each snapshot carries, so a series can be no finer than its feed's read rate. Four series the insights rules ask for, recorded through `SnapshotBridge` since the recorder was wired into the app (they were missing before):

  | Series | Feed | Efficient | Balanced | Detailed | Note |
  |---|---|---|---|---|---|
  | Free disk space | disk space | 2 min | 1 min | 30 s | Enough for "disk filling up" in every mode |
  | Fan speed | sensors | 30 s | 10 s | 5 s | Efficient sees sustained fan use, not short spin-ups |
  | Connectivity (primary interface, router, VPN) | network | 10 s (2 s if the menu bar shows network) | 2 s | 1 s | A change of state, cheap to record as events |
  | Battery power (system power on battery) | battery | 30 s | 10 s | 5 s | Battery impact over minutes works in Efficient; short spikes need Balanced or Detailed |

  Recording them costs only rows: the reads already happen. Disk space and connectivity can be recorded in every mode; fan speed and battery power at Efficient's 30 s are coarse, so rules that judge seconds (a fan spin-up, a power spike) should say so instead of reading 30 s points as detail.
- Per-app network flows, quality probes, containers, worktree and package scans (`SightglassNetwork`, `SightglassDeveloper`, `SightglassPackages`) are read only while a view that shows them is open. Per-app and per-site traffic is held in memory, not written to the history file.

## History

In memory: one hour of every vitals series on a one-second grid (3,600 points per series, ring buffers, a fixed amount of memory from the first point). The grid follows the engine clock, not the read rate: a read that covers ten seconds fills ten points with its figures, a long silence is one empty point, and `VitalsHistory.resolution` records, per point and feed, how many seconds the read behind it covered. A graph that includes coarse points says so ("10-second points before 10:42") instead of drawing them as if read every second. Graphs downsample by averaging buckets and keep gaps as gaps. Per-owner history is one frame per process sweep, bucketed by time. Longer history and the SQLite store come from the `SightglassHistory` module; panels read history through a protocol so either source works.

## Menu bar item

Rasterised once per change into a bitmap and handed to the status bar button as an image (a template, so macOS tints it per menu bar; coloured only while a value needs attention or when the user picked a tinted style). An item is a row of cells, each one metric in one style (value, graph, bars, ring, split, segments, level, dot; DESIGN.md 16.2), chosen in `StyleSettings`. Each cell is sized for its worst case (`StatusItemMetrics`), so labels and units are always drawn and the width never changes while running. Graph cells read a 60-sample ring per metric (`MenuBarHistory`) that the status bar fills from the snapshots it already receives; owner rows' one-minute trends (`OwnerTrends`) are fed the same way from each process sweep, bounded to 24 owners per resource. AppKit re-renders every status item into the menu bar's replicas on each change (about 12 ms of main-thread time on macOS 27.2), so the item redraws only when what it shows changes, at most once per "Menu bar refresh" interval.

## Appearance

`Look` (theme, palette, graph style, density, figure font) is one value read through `Look.current`; the resource colours and figure fonts in `Tokens` are computed from it, and reading them inside a view body registers an Observation dependency, so a change in Settings redraws every open view. It is persisted by `StyleSettings` (`Styles/AppSettings+Appearance.swift`), kept apart from `AppSettings` so that file does not change shape.

## Definitions of every number

Defined in code in `FigureDefinition.all` (`Sources/SightglassEngine/Core/Definitions.swift`). The table below is generated from it, and a test fails if the two differ; `SIGHTGLASS_WRITE_DEFINITIONS=1 swift test --filter DefinitionsTests` rewrites it.

- Memory is shown in binary units, as Activity Monitor does (1 GB = 2³⁰ bytes). Storage and rates are decimal, as Finder and network tools (1 GB = 10⁹ bytes). One formatter per kind (`Format.bytes`, `Format.diskBytes`, `Format.rate`) serves the text, the panels and the menu bar; the JSON carries raw bytes.
- Rates are a counter's change over the measured elapsed time between two reads of `CLOCK_UPTIME_RAW`, never over the nominal interval. The first sample of a rate is unavailable.
- Every figure is rounded half up at display only; nothing is summed from rounded values.
- A measured non-zero value never prints as zero: below the last digit shown it reads "<1", "<0.1" or "<1 mW".
- Unavailable is a dash with the reason on hover; estimates carry ≈. A sum with a missing or estimated part is an estimate.
- The base of a percentage is part of its unit below. In JSON, shares are fractions (1.0 = 100%): `vitals` gives CPU as a share of all cores; `top` gives owners and the remainder as a share of one core and states it (`cpuConvention`, `busyCores`, `coreCount`), so rows plus remainder add up to `busyCores`.
- JSON dates are ISO 8601 in UTC with microseconds.
- `agents --json`: each entry of `agents` has `activity` (always an estimate) and `activityBasis` (what it rests on, in words). `activitySince` is the moment the tool itself recorded that the current state began (Claude Code writes it to its session file); it is left out, never null or zero, when the state is inferred from CPU, which has no such moment.

| Figure | Unit and base | Window | Clock | Rounding shown | Source |
|---|---|---|---|---|---|
| CPU total | % of all cores (100% = every core busy); JSON 0–1 | between two reads: 1 s while a view shows it; otherwise by performance mode (Efficient: the menu bar refresh if shown there, else 10 s; Balanced 2 s; Detailed 1 s) | none: a ratio of tick counts | whole percent | per-core ticks from host_processor_info: (user + nice + system) ÷ all ticks; estimated when a core's counter reset |
| CPU per core | % of that core | between two reads: 1 s while a view shows it; otherwise by performance mode (Efficient: the menu bar refresh if shown there, else 10 s; Balanced 2 s; Detailed 1 s) | none: a ratio of tick counts | whole percent | the same ticks, one core; P and E averages are the plain mean of the cluster's cores |
| Busy cores | cores (1.0 = one core busy) | between two samples; in `top`, the process window | none: a ratio of tick counts | one decimal (two in `top`) | CPU total × logical core count |
| CPU per owner or process | % of one core (100% = one core busy), as Activity Monitor; or % of all cores by setting | between two process sweeps: 2 s with a view open; otherwise Efficient 30 s, Balanced 10 s, Detailed 5 s | CLOCK_UPTIME_RAW (stops in sleep) | one decimal below 100%, whole from 100% (Format.cpuPercent) | proc_pid_rusage user + system time, mach units converted with mach_timebase_info |
| Load average | runnable threads | 1, 5 and 15 minutes | the kernel's own | two decimals | getloadavg |
| Memory used | bytes, binary; % of physical memory | instant | none: one read | one decimal below 100 GB; whole percent | host_statistics64: (internal − purgeable) + wired + compressor pages, × page size |
| Memory composition | bytes, binary; parts add up to physical memory | instant | none: one read | one decimal below 100 GB | app = internal − purgeable; wired; compressed = compressor pages; cached = external + purgeable; free = free_count (vm_stat free + speculative); other = the rest, estimated |
| Memory pressure | normal, warning, critical | instant | none: one read | none | kern.memorystatus_vm_pressure_level 1, 2, 4 |
| Swap used | bytes, binary | instant | none: one read | one decimal below 100 GB | vm.swapusage |
| Memory per owner | bytes, binary | instant at the sweep | none: one read | one decimal below 100 GB | physical footprint (ri_phys_footprint), as Activity Monitor and footprint(1) |
| Network rate | bytes per second, decimal | between two reads: 1 s while a view shows it; otherwise by performance mode (Efficient: the menu bar refresh if shown there, else 10 s; Balanced 2 s; Detailed 1 s) | CLOCK_UPTIME_RAW (stops in sleep) | one decimal from 1 MB/s; whole KB/s from 10 KB/s; one decimal KB/s below | 64-bit counters from the IFMIB_IFDATA sysctl; totals count physical interfaces only (tunnel bytes also cross one) |
| VPN | on (with the tunnel interface) or off; always an estimate | until the network configuration changes, at most 2 minutes | CLOCK_UPTIME_RAW (stops in sleep) | none | routes of 16 internet destinations, point-to-point interfaces and VPN services in System Settings (SightglassNetwork TunnelDetector); never traffic |
| Disk activity | bytes per second, decimal | between two reads: 1 s while a view shows it; otherwise by performance mode (Efficient: the menu bar refresh if shown there, else 10 s; Balanced 2 s; Detailed 1 s) | CLOCK_UPTIME_RAW (stops in sleep) | as network rate | IOBlockStorageDriver statistics, per disk, summed over disks present in both samples |
| Disk space | bytes, decimal (as Finder) | instant (30 s tier) | none: one read | one decimal below 100 GB; menu bar whole GB | volumeTotalCapacity and volumeAvailableCapacityForImportantUsage (available includes purgeable) |
| GPU use | % of the GPU | from the previous read of the counter by any process to this read: Sightglass's sampling interval when nothing else reads it; another monitor reading it shortens the window | the driver's own | whole percent | IOAccelerator PerformanceStatistics, Device Utilization %; no cumulative GPU busy counter exists to recompute it over a chosen window (IOReport GPUPH is power-state residency, not busy time) |
| GPU power | watts, the GPU alone | between two reads of the GPU feed while a view shows it (1 s with the Power panel open) | CLOCK_UPTIME_RAW (stops in sleep) | one decimal from 1 W, whole mW below | IOReport Energy Model, channel GPU Energy (nJ): the GPU's own energy counter, read twice and divided by the time between; agrees with the SMC's instant GPU power key (PG0C) on average |
| System power | watts, the whole machine (SoC, memory, display, storage) | the controller's reading, updated about once a second; follows a load change within about 1.5 s | the SMC's own | one decimal from 1 W, whole mW below; menu bar one decimal below 10 W | SMC key PSTR; the battery gauge's SystemLoad (60 s average) only as an estimate when the SMC fails |
| Energy per owner | watts | between two process sweeps: 2 s with a view open; otherwise Efficient 30 s, Balanced 10 s, Detailed 5 s | CLOCK_UPTIME_RAW (stops in sleep) | one decimal from 1 W, whole mW below | ri_energy_nj: energy the kernel charges to the CPU cores that ran the owner's processes; no GPU, display or memory. One busy P core ≈ 4 W, a lightly used E core a few mW |
| Temperature | °C | instant, read every 5 s with a view open; otherwise Efficient 30 s, Balanced 10 s, Detailed 5 s | none: one read | whole degree | SMC: mean of every performance-core (Tp*) and efficiency-core (Te*) sensor; the hottest is listed separately |
| Fan speed | revolutions per minute | instant | none: one read | whole rpm | SMC F<n>Ac, read only |
| Battery charge | % of full charge | instant | none: one read | whole percent | IOPSCopyPowerSourcesInfo current ÷ max capacity |
| Battery health | % of design capacity, as System Settings shows it | read at most once an hour | CLOCK_UPTIME_RAW (stops in sleep) | whole percent | System Settings' Maximum Capacity via system_profiler SPPowerDataType; estimated as NominalChargeCapacity ÷ DesignCapacity if that fails |
| Attributed share | % of busy cores | the process window | CLOCK_UPTIME_RAW (stops in sleep) | whole percent | sum of the owner rows' CPU ÷ busy cores over the same window |
| Remainder | as the column it sits in | the same sweep window as the rows | CLOCK_UPTIME_RAW (stops in sleep) | as the column | machine total minus the sum of the rows (other users, macOS, processes that ended); always an estimate; unavailable when the rows exceed the total |
| Timestamps | ISO 8601, UTC, microseconds | when the sample was taken | wall clock | none | Date at the sample; each feed's read window in `windows`; boot time from kern.boottime (seconds and microseconds) |
| Sightglass itself | % of one core; bytes, binary | instant, read every 5 s with a view open; otherwise Efficient 30 s, Balanced 10 s, Detailed 5 s | CLOCK_UPTIME_RAW (stops in sleep) | as CPU per owner | the app's own rusage CPU time and physical footprint |