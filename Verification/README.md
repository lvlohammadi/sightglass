# sightglass-verify

An accuracy check for Sightglass, kept apart from the product's own code and tests. It runs the
built `sightglass` command, reads macOS's own tools over the same windows, and prints, for every
number in the JSON, the Sightglass value, the reference value, the difference, the tolerance, and
whether it passes. It repeats this with the Mac as it is ("idle") and under load it makes itself,
and reports the median and worst difference of each check.

The method, the tolerances and the results of a run on the M3 Pro are in
[docs/accuracy-audit.md](../docs/accuracy-audit.md).

## Run it

```bash
swift build -c release --product sightglass        # in the repository root
cd Verification
swift build -c release
.build/release/sightglass-verify --markdown results.md --evidence evidence.txt
```

A full run (30 idle and 30 load rounds) takes about 10 minutes. `--idle 3 --load 3` is a quick look.
`--help` lists the options. The exit status is 1 while any check fails.

No `sudo` is needed. The tool installs nothing and writes only inside a temporary folder that it
deletes when it finishes.

## The load it makes

While the load rounds run:

- **CPU:** several of its own child processes spin (`--cpu-workers`, 4 by default).
- **Memory:** one child holds random, incompressible memory (`--memory`, in MiB).
- **Disk:** one child writes uncached data in even slices to a few files in the temporary folder
  (`--disk`, in MiB/s).
- **Network:** one child sends data over a loopback socket (`--loopback`, in MiB/s). It also listens
  on `127.0.0.1` and `::1` with the same port, as dual-stack servers do.

Each child exits when its parent goes away, and after 30 minutes or 4 minutes per load round plus 10, whichever is longer. If a child stops early, the load phase ends there with a note instead of measuring rounds without their load.

## What it compares

| Area | Sightglass | Reference |
|---|---|---|
| CPU | total, user, system, idle, each core, clusters | `host_processor_info` read every 10 ms in this process and interpolated to Sightglass's window; `top -l 2` (info) |
| Load | 1, 5, 15 minutes | `sysctl vm.loadavg` before and after |
| Memory | used, app, wired, compressed, cached, free, pressure, swap, paging rates | `vm_stat` and `sysctl` before and after (a bracket), Activity Monitor's definitions |
| Per process | CPU, footprint | `ps` CPU time, `footprint -p`, `vmmap --summary`, `proc_pid_rusage` of the load children |
| Per owner | CPU sum, coverage, energy | host busy cores over the same window, `top -stats power` |
| Disk | total, free, purgeable, read and write rates | `df -k`, Foundation volume keys; `IOBlockStorageDriver` every 10 ms (same window); `iostat` and `ioreg` (info) |
| Network | totals and rates per interface, route, DNS, VPN | interface MIB every 10 ms (same window); `netstat -ib` before and after; `route -n get default`, `scutil --dns`, `scutil --nwi`, `netstat -rn` |
| GPU | utilisation, memory | `IOAccelerator PerformanceStatistics` every 10 ms around the sample, and through `ioreg` (the same counter; a consistency check) |
| Battery | charge, charging, AC, adapter, cycles, health, power | `pmset -g batt`, `pmset -g ac`, `ioreg AppleSmartBattery`, `system_profiler SPPowerDataType` |
| Temperatures, fans | all | **No unprivileged reference exists.** Internal consistency, plausible range, stability, and a rise under load only |
| Ports | listeners | `lsof -nP -iTCP -sTCP:LISTEN` |
| Machine | model, chip, cores, memory, OS, boot time | `sysctl`, `sw_vers` |
| Presentation | text output and formatters | the JSON from a run in the same window; Finder's and Activity Monitor's units |

Some checks fail on purpose: each one shows a defect listed in the audit and will pass once the
defect is fixed.

## Known limits

- A child of this tool sees no internet sockets in `netstat -anv` on macOS 27.2.1, even through `sh`
  or `python3`; from Terminal it sees every user's. So the comparison of Sightglass's ports with
  every user's listeners is done by hand from Terminal, and the tool says so.
- `netstat -p tcp` prints nothing at all when started through Foundation's `Process`, so the tool
  never passes `-p`.
- `sightglass top --json` states its window (`windowStart`, `windowEnd`, microseconds), and the owner
  checks use it. The vitals output gives only the sample's timestamp, so its window is still placed
  from the start and exit times of the process: each same-window reference is the bracket over every
  place the window can be inside that span. Under heavy outside load (a load average near 30) a few
  rounds of the loopback and disk rates can fall outside that bracket.
- Rows marked **info** compare with a tool that measures a different window (`top`'s own samples,
  `iostat`, before-and-after deltas, the battery gauge). They are shown for context and never decide
  pass or fail.

## Checks added on 2026-11-30

- **Cluster frequency** against the kernel's cycle counters of the tool's own busy children, split by
  core type (`proc_pid_rusage` v6); one child per efficiency core runs at background priority, so the efficiency cluster is kept busy and
  has a reference. Load phase only.
- **`Attribution.processes`**: the engine's aggregator with every process listed; each owner's processes
  must add up to the owner.
- **Per-app network**: `sightglass net apps --scope loopback` against the `lo0` counter during the
  tool's loopback transfer.
- **Recorded history**: `sightglass history` over a span inside the load, against busy cores and the
  load children's own CPU time. Needs the app to be recording; otherwise the tool says so.
- **Rates of growing counters** (interface and disk bytes) are bracketed exactly by the reads on
  either side of each stated window edge, without interpolation.
- **GPU** against the counter at the read instant and its mean over the stated window.

## The app's own cost

```bash
.build/release/sightglass-verify measure --pid "$(pgrep -x Sightglass)" --seconds 300
```

Reads the process's CPU time, energy, wakeups and physical footprint with `proc_pid_rusage` every
10 s and prints the averages: the figures PRD §9's budget is stated in. The audit cross-checks it
with `xctrace`'s Activity Monitor template.

## Tests

```bash
swift test
```

The parsers are tested against output captured on the M3 Pro, with host names, user names, serial
numbers and addresses replaced (`Tests/VerifyKitTests/Fixtures`).
