# Capabilities on this Mac

What each data source does for an unprivileged, unsandboxed process, checked by running code on the owner's Mac. Anything marked "No" is shown as unavailable (a dash with a reason) in the product, never as zero and never as a guess.

- **Machine:** MacBook Pro `Mac15,6`, Apple M3 Pro, 11 cores (6 efficiency `cpu0` to `cpu5`, 5 performance `cpu6` to `cpu10`), 18 GB, macOS 27.2.1 (26B131).
- **Date:** 2026-11-28.
- **Evidence:** the M0 spike in [`Spikes/hardware`](../Spikes/hardware/FINDINGS.md) and [`Spikes/process`](../Spikes/process/FINDINGS.md), plus the engine's own smoke tests (`Tests/SightglassEngineTests/SystemSourceTests.swift`).
- **Cost:** wall time per call, mean, from `ContinuousClock` over 200 to 1000 iterations. Where the thread mostly waits on another process (SMC, HID), the CPU cost is given too.

## System sources

| Source | Works | Cost per sample | Notes |
|---|---|---|---|
| Per-core CPU ticks, `host_processor_info` | Yes | 4.7 µs (11 cores) | 1/100 s ticks, 32-bit. The array must be freed each call. |
| Core layout, `IODeviceTree:/cpus` `cluster-type` | Yes | 153 µs, once | Efficiency cores are the low indices. Never assume the count. |
| Load average, `getloadavg` | Yes | 0.4 µs | |
| Memory, `host_statistics64(HOST_VM_INFO64)` | Yes | 0.5 µs | Page size 16 KB. Checked against `top` and `vm_stat`; not against the Activity Monitor window (assistive access denied). |
| Swap, `vm.swapusage` | Yes | 0.6 µs | |
| Memory pressure, `kern.memorystatus_vm_pressure_level` | Yes | 1.2 µs | 1 normal, 2 warning, 4 critical. Only "normal" was seen. |
| Memory pressure dispatch source | Created, no event seen | n/a | Fires only on a change; no change happened. Not relied on. |
| Interface bytes, `getifaddrs` / `NET_RT_IFLIST2` | **No (wrong values)** | 769 µs / 82 µs | Byte counters are truncated to 32 bits and rounded down to 1024 for this process. |
| Interface bytes, sysctl `IFMIB_IFDATA` | **Yes, exact 64-bit** | 0.5 µs per interface | Used by the engine. |
| Primary interface, `SCDynamicStore` | Yes | 92 µs | Cached for 3 s. |
| Interface names, `SCNetworkInterfaceCopyAll` | Yes | 2.9 ms | Cached for 60 s. |
| Battery charge and time, `IOPSCopyPowerSourcesInfo` | Yes | 50 µs | Only tested on AC power with a full battery. |
| Battery health and cycles, `AppleSmartBattery` | Yes | 3 µs per key | Capacity keys moved under `BatteryData`. |
| Battery temperature, `AppleSmartBattery` | **No** | n/a | Key removed. Available from SMC `TB0T` to `TB2T` instead. |
| System power, `PowerTelemetryData.SystemLoad` | Stale | 12 µs | Refreshes every 60 s. Used only as an estimate when SMC fails. |
| System power, SMC `PSTR` | Yes | 182 µs wall, 16 µs CPU | Updates every second. Used by the engine. |
| GPU utilisation and memory, `IOAccelerator` `PerformanceStatistics` | Yes | 20 µs | Changes every sample. |
| Temperatures, HID sensor services | Yes, limited | 1.4 ms wall per sensor | 45 of 46 answer, but no name identifies CPU cores or GPU. Used only for the SSD (`NAND CH0 temp`). |
| Temperatures, SMC `Tp*`, `Te*`, `Tg*`, `TB*T` | Yes | 182 µs wall, 16 µs CPU per key | Mapped to performance cores, efficiency cores and GPU by load tests. 79 keys every 5 s ≈ 1.3 ms CPU. |
| Fan speed, SMC `FNum`, `F<n>Ac`, `Mn`, `Mx` | Yes, read only | 182 µs per key | 2 fans. Nothing in the app can write to the SMC. |
| CPU, ANE and DRAM energy, IOReport Energy Model | **No (frozen)** | n/a | 195 of 196 channels did not move under load. Confirms PRD §4.5. |
| GPU energy, IOReport `GPU Energy` | Yes | 1.4 to 1.9 ms with residency | Not used yet: SMC `PG0C` and `PSTR` cover the panel. |
| Cluster frequency, IOReport CPU residency + `pmgr` tables | Yes | part of the 1.9 ms sample | Not used yet (the panel shows a dash). Costs about 0.19% of a core at 1 Hz. |
| Thermal state, `ProcessInfo.thermalState` | Yes | < 0.1 µs | Only "nominal" was seen. |
| Volume space, `volumeAvailableCapacityForImportantUsage` | Yes, slow | 7 ms | Read on the 30 s tier only. `URL` caches values, so a new URL is built each time. |
| Disk I/O, `IOBlockStorageDriver` `Statistics` | Yes | 27 µs | The empty SD slot is a second driver with zeros. |
| Combined fast sample (CPU, memory, network, GPU) | Yes | 207 µs at 1 Hz | 0.021% of one core, against a 0.5% budget. |

## Per-process and developer sources

| Source | Works | Cost per sample | Notes |
|---|---|---|---|
| Process list, `proc_listallpids` | Yes | see sweep | About 620 processes on this Mac. |
| Per-process counters, `proc_pid_rusage(RUSAGE_INFO_V6)` | Yes, own user only | see sweep | About 70% of processes are readable; root and other users' processes fail with `EPERM`. Times are mach units (converted with `mach_timebase_info`). |
| Per-process energy, `ri_energy_nj` | Yes | in the sweep | Advances under load while the system-wide CPU energy counters are frozen. |
| Identity, `proc_pidinfo(PROC_PIDTBSDINFO)`, `proc_pidpath` | Yes | cached per process | Re-read only when the pid is reused or the process execs. |
| Arguments, `KERN_PROCARGS2` | Yes | cached per process | First 8 arguments kept, 240 bytes each. The environment is never read. |
| Working directory, `PROC_PIDVNODEPATHINFO` | Yes, own user only | per process | Drives the worktree slice. |
| Responsible process, `responsibility_get_pid_responsible_for_pid` | Yes | cached per process | Folds helpers, renderers and XPC services into their app. |
| Listening ports, `PROC_PIDLISTFDS` + `PROC_PIDFDSOCKETINFO` | Yes, own user only | one pass over readable processes | Matches `lsof` for the user's processes; other users' ports are not visible. |
| Per-process network bytes, rusage or proc_info | **No** | n/a | No such field exists. |
| Per-process network bytes, private `NetworkStatistics.framework` | Yes, own user only | 1.1 ms per refresh (about 190 flows) | No entitlement needed. Within 5% of `nettop` for every pid. Counts only open flows. Not wired into the engine yet: the network column shows a dash with a reason. |
| Per-process network bytes, `nettop -P -L 1 -x -n` | Yes, all users | 84 ms wall, 16 ms CPU | Entitled system tool. Without `-n` one sample takes 5.1 s. Too dear for every sweep. |
| Unprivileged ICMP, `socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)` | Yes | one round trip (4.4 ms to the router here) | With a VPN tunnel up, a public target answered faster than the router: that number is not internet latency. |
| Default gateway, `NET_RT_FLAGS` or `SCDynamicStore` | Yes | 0.03 ms | |
| Docker socket `~/.docker/run/docker.sock` | Yes | ping 1 ms, list 26 ms (13 containers), one-shot stats 1.6 ms each | Docker Desktop 4.90.0, API 1.55. Stats without `one-shot` block for 1.4 to 1.9 s. OrbStack, Colima, Rancher and Podman sockets were absent, so they are untested. |
| Apple `container` | Not installed | n/a | Untested. |
| Claude Code local files | Yes | file read | `~/.claude.json` caches the 5-hour and 7-day windows with reset times; it was 264 h stale here, so it must be shown with its age. `~/.claude/sessions/<pid>.json` maps a pid to its session, project directory and busy or idle state. |
| Codex local files | Yes | file tail | Session logs carry 5-hour and weekly `used_percent` and `resets_at`; only as fresh as the last Codex turn. |
| Cursor local files | **No** | n/a | Only plan and subscription status; usage lives on the server. |
| Root and other users' processes | **Names and paths only** | n/a | `proc_pid_rusage`, cwd, arguments and file descriptors fail with `EPERM` or `EINVAL` for them (203 of 676 pids, including WindowServer). |
| Per-app CPU and memory against `top` | Yes | n/a | Within 0.84 percentage points of `top`'s steady samples (usually within 0.35); memory within 0.15%. `top -l 2`'s second sample under-reports by about 12% and is not a fair reference. |

Measured with the engine on this Mac (`sightglass top`): a two-sweep window over 621 processes attributed 69% of the CPU activity seen by the core tick counters; the rest belongs to root and other users' processes, which need the optional helper.

## What this changes in the product

- **Component power.** CPU, Neural Engine and memory power show a dash with the reason "Not reported to apps on this chip in macOS 27". Total system power (SMC `PSTR`) and per-app energy still work.
- **Network counters** use the interface MIB. A monitor that uses `getifaddrs` on macOS 27 shows wrong totals above 4 GB.
- **System power** comes from the SMC, because the battery gauge's figure is a minute old.
- **Temperatures** come from the SMC. The CPU figure is the average over every core sensor, with the hottest sensor listed beside it. On chips other than M3 Pro, temperatures and fans are marked as estimates until fixtures from that chip pass.
- **Battery temperature** comes from the SMC, not the power-source API.
- **Cluster frequency** is not shown yet; the IOReport route works but costs about nine times the rest of the fast sample. It will be added to the CPU panel only while that panel is open.
- **Coverage.** About 30% of processes (root and other users) cannot be read without the helper; the UI states the attributed share.
- **Per-app network** is possible for the user's own processes through a private framework; until it is wired in, the column is a dash with a reason, never zero.
- **Coding-tool quotas** can be shown for Claude Code and Codex from local files, with their age; Cursor shows an estimate or nothing until an opt-in network adapter exists.

## Not tested yet

- Anything on battery power (discharge figures, time to empty, which SMC power key to show).
- Memory pressure warning and critical, and thermal states other than nominal.
- External disks, Ethernet, a second network link.
- Any chip other than M3 Pro.
