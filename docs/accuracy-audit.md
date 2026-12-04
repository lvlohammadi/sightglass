# Accuracy audit

An independent check of every number Sightglass reports, done apart from the people who write it, on 2026-11-29. Commits audited: `07a46eb` (when the audit started) and `112fc73` (newest `origin/main` at the end). Tool: [`Verification/`](../Verification/README.md).

## State at 1.0.3 (2026-12-04, a Mac in use)

One full run of `sightglass-verify` (default rounds), 09:42–10:57, the 1.0.3 build's test copy
recording its own history file (read with `--history-db`). The Mac was in use (load 6.6 at the
start, 2.4 at the end). **270 of 273 checks pass.**

- Failing, all under load: `cpu.efficiencyFrequencyHz`, 17 of 23 rounds inside ±5%;
  `process footprintBytes (memory child)`, 23 of 30; `net apps: loopback receive rate of the
  app holding the load child`, 21 of 30. In the last two every compared round is inside the
  tolerance (worst +0.1 MiB, +27 KB/s); the remaining rounds lack one of the two values. A
  second load-only run (30 rounds) gave 22 and 20 of 30; a six-round run gave 6 of 6 and 5 of 6.
  The verifier now notes which value is missing in such a round.
- Fixed in the verifier for this run: the history span ends 45 s before the read (the
  recorder writes when its 30-s sweep ends), and the memory child is counted once per round.
- The checks failing at 1.0.2 (GPU utilisation over its window, recorded core-seconds) pass.

<details><summary>1.0.3, every check</summary>

| Number | Reference | Phase | Sightglass (median) | Reference (median) | Difference, median | Difference, worst | Tolerance | Rounds in tolerance | Result |
|---|---|---|---|---|---|---|---|---|---|
| `presentation: disk free + purgeable, numbers shown in GB` | Finder: decimal GB of volumeAvailableCapacityForImportantUsage | presentation | 72.100 | 72.085 | +0.015 | +0.015 | ±0.5 GB | 1/1 | pass |
| `presentation: disk total, number shown in GB` | Finder: decimal GB of volumeTotalCapacity | presentation | 494 | 494.385 | −0.385 | −0.385 | ±0.5 GB | 1/1 | pass |
| `presentation: memory total, number shown in GB` | Activity Monitor: binary GB of hw.memsize | presentation | 18 | 18 | 0 | 0 | ±0.05 GB | 1/1 | pass |
| `presentation: 0.03 W prints as` | a non-zero measured value is not shown as zero | presentation | 0.03 | 0.03 | — | — | exact | 1/1 | pass |
| `presentation: 300 B/s prints as` | a non-zero measured value is not shown as zero | presentation | 0.3 KB/s | 0.3 KB/s | — | — | exact | 1/1 | pass |
| `presentation: Other row = measured 0.5 + unavailable` | a partial sum is estimated or unavailable | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: CPU total with one core reset` | total over 3 of 4 cores is estimated | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: JSON timestamp resolution` | fractional seconds present | presentation | sub-second | sub-second | — | — | exact | 1/1 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | idle | 17 | 17 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | idle | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | idle | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | idle | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | idle | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | idle | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | idle | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | idle | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | idle | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | idle | 1796247213.2 s | 1796247213.2 s | +0.0 s | +0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | idle | 117514.4 s | 117514.8 s | −0.4 s | −0.4 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | idle | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | idle | 213 | 213 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | idle | 15.13 pp | 15.12 pp | 0.00 pp | 0.00 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | idle | 6.57 pp | 6.56 pp | 0.00 pp | +0.06 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | idle | 8.66 pp | 8.74 pp | 0.00 pp | +0.02 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | idle | 84.87 pp | 84.88 pp | 0.00 pp | +0.00 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | idle | 10.93 pp | 10.93 pp | 0.00 pp | +0.52 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | idle | 19.53 pp | 19.57 pp | 0.00 pp | +0.12 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | idle | 9.81 pp | 9.80 pp | 0.00 pp | 0.00 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | idle | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | idle | 15.13 pp | 12.25 pp | +2.66 pp | +5.69 pp | ±5.00 pp | 29/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | idle | 6.57 pp | 5.75 pp | +0.84 pp | −3.51 pp | ±5.00 pp | 30/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | idle | 8.66 pp | 6.63 pp | +2.08 pp | +2.78 pp | ±5.00 pp | 30/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | idle | 2.844 | 2.800 | +0.000 | +0.004 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | idle | 3.477 | 3.475 | 0 | −0.004 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | idle | 4.325 | 4.310 | 0 | −0.006 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | idle | 14085.4 MiB | 14075.7 MiB | +12.8 MiB | −109.9 MiB | ±64 MiB outside bracket | 27/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | idle | 5353.9 MiB | 5340.3 MiB | +9.0 MiB | +16.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | idle | 3499.9 MiB | 3499.5 MiB | +0.2 MiB | +104.1 MiB | ±64 MiB outside bracket | 28/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | idle | 5174.3 MiB | 5174.3 MiB | 0.0 MiB | +0.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | idle | 3471.0 MiB | 3471.0 MiB | +0.2 MiB | −59.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | idle | 325.8 MiB | 340.6 MiB | −11.7 MiB | +107.0 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | idle | 10633.9 MiB | 10633.3 MiB | 0.0 MiB | +0.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | idle | 76.42 pp | 76.37 pp | +0.07 pp | −0.60 pp | ±0.40 pp | 27/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt over the whole command | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | info |
| `memory.swapGrowthBytesPerSecond` | vm.swapusage read every 10 ms, bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±1 MiB/s outside bracket | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | idle | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | idle | 12.310 | 63.556 | −51.272 | +4681.587 | ±(50% + 50/s) | 22/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | +1.551 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | idle | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 630/630 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 630/630 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.1 KB/s | 4.7 KB/s | −4.1 KB/s | −167.2 KB/s | ±max(15%, 4 KB/s) | 15/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.1 KB/s | 4.7 KB/s | −4.1 KB/s | −167.2 KB/s | ±max(15%, 4 KB/s) | 15/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 2.7 KB/s | 4.9 KB/s | −4.7 KB/s | −170.4 KB/s | ±max(15%, 4 KB/s) | 14/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 2.0 KB/s | 5.3 KB/s | −4.3 KB/s | −138.7 KB/s | ±max(15%, 4 KB/s) | 13/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 2.7 KB/s | 4.9 KB/s | −4.7 KB/s | −170.4 KB/s | ±max(15%, 4 KB/s) | 14/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 2.0 KB/s | 5.3 KB/s | −4.3 KB/s | −138.7 KB/s | ±max(15%, 4 KB/s) | 13/30 | info |
| `network.primaryName` | route -n get default | idle | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | idle | 192.168.50.1 | 192.168.50.1 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | idle | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | idle | true | true | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.1 KB/s | 1.1 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.1 KB/s | 1.1 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 2.7 KB/s | 2.9 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 2.0 KB/s | 2.1 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 2.7 KB/s | 2.9 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 2.0 KB/s | 2.1 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 3531.9 KB/s | 3531.8 KB/s | +0.0 KB/s | +0.5 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 28.6 KB/s | 28.6 KB/s | +0.0 KB/s | +0.1 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | idle | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | idle | 68741.3 MiB | 68741.3 MiB | +1.3 MiB | +67.2 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | idle | 63006.4 MiB | 63006.4 MiB | 0.0 MiB | −13.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | idle | 5735.4 MiB | 5735.4 MiB | 0.0 MiB | −5.3 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | idle | 4003.8 KB/s | 4624.2 KB/s | −1121.7 KB/s | +27449.7 KB/s | ±max(25%, 1 MB/s) | 19/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 3531.9 KB/s | 3747.6 KB/s | +1490.2 KB/s | +37824.0 KB/s | ±max(25%, 1 MB/s) | 12/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 28.6 KB/s | 506.4 KB/s | −427.6 KB/s | −9134.5 KB/s | ±max(25%, 1 MB/s) | 22/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | idle | 0.00 pp | 0.00 pp | 0.00 pp | +10.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | idle | 1207.3 MiB | 1207.3 MiB | 0.0 MiB | +118.8 MiB | ±max(10%, 32 MiB) | 29/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | idle | 0.00 pp | 0.00 pp | 0.00 pp | +10.00 pp | ±1 pp outside range | 28/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | idle | 0.00 pp | 1.31 pp | −1.32 pp | +8.86 pp | ±5 pp | 28/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | idle | 1207.3 MiB | 1207.3 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | idle | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | idle | 68.00 W | 68.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | idle | 213 | 213 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | idle | 7.26 W | 7.14 W | −0.77 W | −4.71 W | ±max(35%, 1.5 W) | 22/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | idle | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | idle | 54.6 °C | 53.2 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | idle | 74.3 °C | 54.6 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | idle | 44.7 °C | 44.7 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | idle | 49.4 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | idle | 0.0 rpm | 0.0 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | idle | 15 | 15 | 0 | −1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | idle | 76.500 | 76.500 | 0 | −1 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | idle | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | idle | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | idle | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | idle | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | idle | 213 | 213 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | idle | 68.0 | 68.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | idle | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | idle | 14080.0 MiB | 14085.4 MiB | −24.0 MiB | +44.1 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | idle | 63037.9 MiB | 63006.4 MiB | +30.6 MiB | +46.4 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | idle | 11.00 pp | 11.00 pp | 0.00 pp | −11.00 pp | ±15 pp outside range | 30/30 | info |
| `process cpu (each process ≥ 1%)` | proc_pid_rusage every 10 ms, Sightglass's window | idle | 8.00 % of one core | 7.90 % of one core | 0.00 % of one core | −2.12 % of one core | ±2 points outside bracket (PRD §9) | 182/183 | pass |
| `process cpu (each process ≥ 1%, longer window)` | ps TIME before and after (longer window) | idle | 1.71 % of one core | 1.69 % of one core | +0.23 % of one core | −2.49 % of one core | ±2 points (PRD §9) | 82/83 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | idle | 850.5 MiB | 853.0 MiB | +0.3 MiB | −103.8 MiB | ±5% (PRD §9) | 89/90 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | idle | 907.6 MiB | 906.3 MiB | +1.3 MiB | +1.3 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | idle | 142.71 % of one core | 142.62 % of one core | −0.30 % of one core | +1.16 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | idle | 40.05 pp | 40.16 pp | +0.08 pp | −0.36 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | idle | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | idle | 118.05 % of one core | 142.62 % of one core | −24.37 % of one core | −107.28 % of one core | ±(15% + 10 points) | 24/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | idle | 31.02 % of one core | 142.62 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | idle | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | idle | 0.934 | 1 | −0.066 | −0.169 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | idle | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | idle | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | ±0.00 % of one core | 611/611 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | idle | 21.5 MiB | 21.5 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 611/611 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | idle | 0.00 W | 0.00 W | 0.00 W | +0.00 W | ±0.00 W | 611/611 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | idle | 2 | 2 | 0 | 0 | ±0 | 611/611 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | load | 18 | 18 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | load | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | load | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `ports: load child on 127.0.0.1 and ::1, same port` | lsof: one process, one port | load | 1 | 1 | 0 | 0 | 1 row | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | load | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | load | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | load | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | load | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | load | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | load | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | load | 1796247213.2 s | 1796247213.2 s | +0.0 s | +0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | load | 119729.8 s | 119730.1 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | load | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | load | 213 | 213 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | load | 58.95 pp | 58.89 pp | 0.00 pp | −0.02 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | load | 51.27 pp | 51.28 pp | 0.00 pp | −0.22 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | load | 8.19 pp | 8.15 pp | 0.00 pp | +0.13 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | load | 41.05 pp | 41.11 pp | 0.00 pp | +0.02 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | load | 50.21 pp | 50.42 pp | 0.00 pp | +0.45 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | load | 35.68 pp | 35.70 pp | 0.00 pp | −0.14 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | load | 86.69 pp | 86.73 pp | 0.00 pp | −0.01 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | load | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | load | 58.95 pp | 56.33 pp | +2.59 pp | +7.83 pp | ±5.00 pp | 29/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | load | 51.27 pp | 51.30 pp | +0.29 pp | +4.95 pp | ±5.00 pp | 30/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | load | 8.19 pp | 5.68 pp | +2.73 pp | +3.45 pp | ±5.00 pp | 30/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | load | 7.157 | 7.160 | 0 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | load | 7.322 | 7.325 | 0 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | load | 6.570 | 6.570 | +0.000 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | load | 14411.6 MiB | 14396.6 MiB | +6.7 MiB | +33.6 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | load | 5447.4 MiB | 5431.7 MiB | +10.3 MiB | +17.4 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | load | 3506.3 MiB | 3503.3 MiB | +0.3 MiB | +3.7 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | load | 5423.1 MiB | 5423.0 MiB | 0.0 MiB | +0.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | load | 2918.5 MiB | 2917.9 MiB | 0.0 MiB | −25.7 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | load | 473.4 MiB | 479.3 MiB | −5.4 MiB | −31.4 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | load | 11169.7 MiB | 11169.7 MiB | 0.0 MiB | +1.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | load | 78.19 pp | 78.11 pp | +0.04 pp | +0.18 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt over the whole command | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | info |
| `memory.swapGrowthBytesPerSecond` | vm.swapusage read every 10 ms, bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±1 MiB/s outside bracket | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | load | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | load | 8.569 | 36.584 | −24.624 | +2333.335 | ±(50% + 50/s) | 26/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | load | 0 | 0 | 0 | −2.793 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | load | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | load | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 630/630 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 630/630 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 46721.5 KB/s | 47545.6 KB/s | −824.8 KB/s | −31660.1 KB/s | ±max(15%, 4 KB/s) | 28/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 46721.5 KB/s | 47545.6 KB/s | −824.8 KB/s | −31660.1 KB/s | ±max(15%, 4 KB/s) | 28/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 0.9 KB/s | 3.3 KB/s | −2.6 KB/s | +22.0 KB/s | ±max(15%, 4 KB/s) | 21/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 0.4 KB/s | 1.8 KB/s | −1.9 KB/s | −20.0 KB/s | ±max(15%, 4 KB/s) | 26/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 0.9 KB/s | 3.3 KB/s | −2.6 KB/s | +22.0 KB/s | ±max(15%, 4 KB/s) | 21/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 0.4 KB/s | 1.8 KB/s | −1.9 KB/s | −20.0 KB/s | ±max(15%, 4 KB/s) | 26/30 | info |
| `network.primaryName` | route -n get default | load | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | load | 192.168.50.1 | 192.168.50.1 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | load | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | load | true | true | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 46721.5 KB/s | 46723.7 KB/s | +0.3 KB/s | −4.7 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 46721.5 KB/s | 46723.7 KB/s | +0.3 KB/s | −4.7 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.9 KB/s | 0.9 KB/s | +0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.4 KB/s | 0.4 KB/s | +0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.9 KB/s | 0.9 KB/s | +0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.4 KB/s | 0.4 KB/s | +0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 3545.5 KB/s | 3538.0 KB/s | +0.0 KB/s | −0.7 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 37707.5 KB/s | 37224.0 KB/s | +0.2 KB/s | −5.4 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | load | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | load | 68431.2 MiB | 68446.1 MiB | −19.5 MiB | −57.0 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | load | 62705.8 MiB | 62710.6 MiB | +1.8 MiB | −48.7 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | load | 5733.5 MiB | 5735.5 MiB | −2.0 MiB | −60.1 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | load | 41248.6 KB/s | 41555.1 KB/s | −1710.0 KB/s | −8052.1 KB/s | ±max(25%, 1 MB/s) | 27/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 3545.5 KB/s | 3954.4 KB/s | +1227.8 KB/s | +35182.5 KB/s | ±max(25%, 1 MB/s) | 16/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 37707.5 KB/s | 38974.9 KB/s | −1028.2 KB/s | +5410.2 KB/s | ±max(25%, 1 MB/s) | 30/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | load | 0.00 pp | 0.00 pp | 0.00 pp | −15.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | load | 1207.3 MiB | 1207.3 MiB | +2.5 MiB | +132.5 MiB | ±max(10%, 32 MiB) | 28/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | load | 0.00 pp | 0.00 pp | 0.00 pp | +12.00 pp | ±1 pp outside range | 29/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | load | 0.00 pp | 1.07 pp | −1.08 pp | +10.94 pp | ±5 pp | 29/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | load | 1207.3 MiB | 1207.3 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | load | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | load | 68.00 W | 68.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | load | 213 | 213 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | load | 15.01 W | 14.85 W | +0.50 W | −8.26 W | ±max(35%, 1.5 W) | 29/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | load | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | load | 69.7 °C | 67.8 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | load | 87.4 °C | 69.7 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | load | 56.3 °C | 56.3 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | load | 56.6 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | load | 2331.8 rpm | 2331.8 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `cpu.performanceFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters) | load | 3606.365 | 3599.903 | +6.571 | +8.772 | ±5% (MHz) | 23/23 | pass |
| `cpu.efficiencyFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters), background-priority child | load | 1422.176 | 1504.441 | −65.529 | +186.893 | ±5% (MHz) | 17/23 | **FAIL** |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | load | 59 | 59 | 0 | −1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | load | 78 | 78 | 0 | −1 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | load | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | load | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | load | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | load | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | load | 213 | 213 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | load | 68.0 | 68.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | load | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | load | 14438.4 MiB | 14411.6 MiB | −21.4 MiB | −55.9 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | load | 62751.8 MiB | 62705.8 MiB | +37.2 MiB | +63.6 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | load | 10.50 pp | 11.00 pp | 0.00 pp | −11.00 pp | ±15 pp outside range | 30/30 | info |
| `process cpu (each process ≥ 1%, longer window)` | ps TIME before and after (longer window) | load | 9.76 % of one core | 9.65 % of one core | +0.29 % of one core | −7.24 % of one core | ±2 points (PRD §9) | 335/342 | pass |
| `process cpu (load child)` | proc_pid_rusage of own child every 10 ms, same window | load | 100.34 % of one core | 99.99 % of one core | +0.29 % of one core | +0.47 % of one core | ±2 points outside bracket | 92/92 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | load | 848.6 MiB | 849.0 MiB | +0.3 MiB | +2.0 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (memory child)` | footprint -p (read after) | load | 1026.1 MiB | 1026.0 MiB | +0.1 MiB | +0.1 MiB | ±5% (PRD §9) | 23/30 | **FAIL** |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | load | 1026.1 MiB | 1024.0 MiB | +2.1 MiB | +2.1 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | load | 632.63 % of one core | 632.58 % of one core | +0.18 % of one core | +1.29 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | load | 84.89 pp | 84.91 pp | −0.03 pp | −0.38 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | load | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | load | 528.85 % of one core | 632.58 % of one core | −104.89 % of one core | −357.91 % of one core | ±(15% + 10 points) | 17/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | load | 505.10 % of one core | 632.58 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | load | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | load | 0.877 | 1 | −0.123 | −0.221 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | load | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `owners: cpu of owner holding load children` | Σ proc_pid_rusage of the children (lower bound) | load | 505.18 % of one core | 399.86 % of one core | 0.00 % of one core | 0.00 % of one core | ≥ children − 5 points | 23/23 | pass |
| `owners: energy of owner holding load children` | Σ ri_energy_nj of the children (lower bound) | load | 7.65 W | 7.37 W | 0.00 W | 0.00 W | ≥ children − 10% | 23/23 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | load | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | +0.00 % of one core | ±0.00 % of one core | 612/612 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | load | 21.5 MiB | 21.5 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 612/612 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | load | 0.00 W | 0.00 W | 0.00 W | +0.00 W | ±0.00 W | 612/612 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | load | 2 | 2 | 0 | 0 | ±0 | 612/612 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution.processes[].cpu (load child)` | proc_pid_rusage of own child every 10 ms, between the sweeps | load | 100.39 % of one core | 99.98 % of one core | +0.35 % of one core | +0.53 % of one core | ±2 points outside bracket | 32/32 | pass |
| `attribution.processes[].memoryBytes (memory child)` | footprint -p (read after) | load | 1026.1 MiB | 1026.0 MiB | +0.1 MiB | +0.1 MiB | ±5% | 8/8 | pass |
| `net apps: loopback receive rate of the app holding the load child` | lo0 interface counter over the command's span (bracket) | load | 47666.4 KB/s | 47690.2 KB/s | 0.0 KB/s | +27.3 KB/s | 90%–100% of lo0 | 21/30 | **FAIL** |
| `history: cpu.total average over a load span` | host_processor_info busy cores, same span | load | 6.257 | 6.247 | +0.009 | +0.013 | ±0.3 cores | 2/2 | pass |
| `history: load child core-seconds` | proc_pid_rusage of the child over the same span | load | 40.0 s | 40.0 s | 0.0 s | 0.0 s | ±max(10%, 0.5 s) | 8/8 | pass |
| `battery.systemPowerWatts drop when the load children pause` | Σ ri_energy_nj of the children while running (same minute) | load | 0.06 W | 0.00 W | 0.00 W | 0.00 W | drop ≥ 70% of children | 1/1 | pass |
| `thermal.cpuTemperatureCelsius rises under load` | plausibility: load median − idle median ≥ 3 °C (idle is not controlled) | across phases | 15.0 °C | 3.0 °C | 0.0 °C | 0.0 °C | ≥ 3 °C | 1/1 | info |
| `thermal.cpuTemperatureCelsius idle stability` | standard deviation over idle rounds | across phases | 2.4 °C | 0.0 °C | +2.4 °C | +2.4 °C | ≤ 4 °C | 1/1 | pass |
| `battery.systemPowerWatts rise vs load children energy` | Σ ri_energy_nj of load children (per-process counter) | across phases | 7.75 W | 7.37 W | 0.00 W | 0.00 W | rise ≥ 80% of children | 1/1 | info |

</details>

## State at 1.0.2 (2026-11-30, a Mac in use)

One full run of `sightglass-verify` (default rounds), 18:56–19:21, with the 1.0.2 measurement
copy recording its own history file as the only recorder (read with `--history-db`, new in
this release). The Mac was in use (music playing, another copy of Sightglass running; load 3.9
at the start, 7.4 at the end). **270 of 273 checks pass.** One run; no second run.

- Failing: `gpu.utilization (over the stated window)`, idle and load, each 26 of 30 rounds inside ±5 points
  (27 needed); `history: load child core-seconds`, 34.4 s recorded against 39.4 s, 4 of 8 rounds.
- Per-process CPU at idle, compared over Sightglass's own window from this release, passes.

<details><summary>1.0.2, every check</summary>

| Number | Reference | Phase | Sightglass (median) | Reference (median) | Difference, median | Difference, worst | Tolerance | Rounds in tolerance | Result |
|---|---|---|---|---|---|---|---|---|---|
| `presentation: disk free + purgeable, numbers shown in GB` | Finder: decimal GB of volumeAvailableCapacityForImportantUsage | presentation | 33.376 | 33.349 | +0.027 | +0.027 | ±0.5 GB | 1/1 | pass |
| `presentation: disk total, number shown in GB` | Finder: decimal GB of volumeTotalCapacity | presentation | 494 | 494.385 | −0.385 | −0.385 | ±0.5 GB | 1/1 | pass |
| `presentation: memory total, number shown in GB` | Activity Monitor: binary GB of hw.memsize | presentation | 18 | 18 | 0 | 0 | ±0.05 GB | 1/1 | pass |
| `presentation: 0.03 W prints as` | a non-zero measured value is not shown as zero | presentation | 0.03 | 0.03 | — | — | exact | 1/1 | pass |
| `presentation: 300 B/s prints as` | a non-zero measured value is not shown as zero | presentation | 0.3 KB/s | 0.3 KB/s | — | — | exact | 1/1 | pass |
| `presentation: Other row = measured 0.5 + unavailable` | a partial sum is estimated or unavailable | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: CPU total with one core reset` | total over 3 of 4 cores is estimated | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: JSON timestamp resolution` | fractional seconds present | presentation | sub-second | sub-second | — | — | exact | 1/1 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | idle | 26 | 26 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | idle | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | idle | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | idle | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | idle | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | idle | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | idle | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | idle | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | idle | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | idle | 1795852664.4 s | 1795852664.4 s | 0.0 s | 0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | idle | 199724.0 s | 199724.4 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | idle | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | idle | 212 | 212 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | idle | 26.83 pp | 26.88 pp | 0.00 pp | −0.22 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | idle | 17.91 pp | 17.89 pp | 0.00 pp | −0.18 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | idle | 8.85 pp | 8.86 pp | 0.00 pp | −0.05 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | idle | 73.17 pp | 73.12 pp | 0.00 pp | +0.22 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | idle | 31.10 pp | 31.27 pp | 0.00 pp | +0.79 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | idle | 16.04 pp | 16.09 pp | 0.00 pp | −0.32 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | idle | 37.68 pp | 37.58 pp | 0.00 pp | 0.00 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | idle | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | idle | 26.83 pp | 22.22 pp | +4.89 pp | +9.49 pp | ±5.00 pp | 15/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | idle | 17.91 pp | 17.04 pp | +1.65 pp | −11.09 pp | ±5.00 pp | 29/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | idle | 8.85 pp | 4.84 pp | +3.92 pp | +5.30 pp | ±5.00 pp | 29/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | idle | 4.063 | 4.065 | +0.001 | −0.199 | ±0.01 outside bracket | 29/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | idle | 4.004 | 4 | +0.002 | −0.037 | ±0.01 outside bracket | 29/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | idle | 4.251 | 4.255 | +0.002 | −0.014 | ±0.01 outside bracket | 29/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | idle | 14936.4 MiB | 14921.5 MiB | +13.0 MiB | +167.0 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | idle | 5167.5 MiB | 5127.5 MiB | 0.0 MiB | −309.3 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | idle | 3434.3 MiB | 3548.7 MiB | +0.3 MiB | +538.0 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | idle | 6105.6 MiB | 6130.9 MiB | +0.1 MiB | +16.1 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | idle | 2760.8 MiB | 2777.6 MiB | +0.2 MiB | −159.7 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | idle | 135.5 MiB | 144.4 MiB | +5.9 MiB | −62.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | idle | 13647.6 MiB | 13671.5 MiB | +0.1 MiB | +39.1 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | idle | 81.03 pp | 80.95 pp | +0.07 pp | +0.91 pp | ±0.40 pp | 29/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | idle | 5511.7 MiB | 5511.7 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | idle | 7168.0 MiB | 7168.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt over the whole command | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | info |
| `memory.swapGrowthBytesPerSecond` | vm.swapusage read every 10 ms, bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±1 MiB/s outside bracket | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | idle | warning | warning | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | idle | 35.255 | 215.068 | −171.789 | −2169.709 | ±(50% + 50/s) | 18/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | +5.730 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | idle | 0 | 0.870 | −0.870 | +12.979 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.0 KB/s | 0.1 KB/s | −0.1 KB/s | +1.1 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.0 KB/s | 0.1 KB/s | −0.1 KB/s | +1.1 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.7 KB/s | 3.1 KB/s | −1.2 KB/s | −53.9 KB/s | ±max(15%, 4 KB/s) | 21/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.3 KB/s | 3.4 KB/s | −2.7 KB/s | −963.5 KB/s | ±max(15%, 4 KB/s) | 23/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 1.7 KB/s | 3.1 KB/s | −1.2 KB/s | −53.9 KB/s | ±max(15%, 4 KB/s) | 21/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 1.3 KB/s | 3.4 KB/s | −2.7 KB/s | −963.5 KB/s | ±max(15%, 4 KB/s) | 23/30 | info |
| `network.primaryName` | route -n get default | idle | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | idle | 172.22.72.129 | 172.22.72.129 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | idle | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | idle | false | false | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.7 KB/s | 1.7 KB/s | +0.0 KB/s | −0.1 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.3 KB/s | 1.3 KB/s | +0.0 KB/s | −0.1 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.7 KB/s | 1.7 KB/s | +0.0 KB/s | −0.1 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.3 KB/s | 1.3 KB/s | +0.0 KB/s | −0.1 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 367.3 KB/s | 418.8 KB/s | +0.0 KB/s | +0.1 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 288.0 KB/s | 284.2 KB/s | +0.0 KB/s | +0.1 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | idle | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | idle | 31718.3 MiB | 31718.3 MiB | +0.8 MiB | −333.1 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | idle | 30637.9 MiB | 30637.0 MiB | 0.0 MiB | +0.4 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | idle | 1081.7 MiB | 1081.8 MiB | 0.0 MiB | −343.9 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | idle | 814.1 KB/s | 1546.6 KB/s | −521.6 KB/s | −11984.8 KB/s | ±max(25%, 1 MB/s) | 25/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 367.3 KB/s | 2380.2 KB/s | −2125.9 KB/s | +45316.3 KB/s | ±max(25%, 1 MB/s) | 9/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 288.0 KB/s | 846.5 KB/s | −708.6 KB/s | −39310.5 KB/s | ±max(25%, 1 MB/s) | 17/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | idle | 0.00 pp | 0.00 pp | 0.00 pp | −19.00 pp | ±15.00 pp | 29/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | idle | 890.1 MiB | 921.1 MiB | −39.0 MiB | +713.2 MiB | ±max(10%, 32 MiB) | 19/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | idle | 0.00 pp | 0.00 pp | 0.00 pp | +11.00 pp | ±1 pp outside range | 28/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | idle | 0.00 pp | 3.44 pp | −3.61 pp | −21.95 pp | ±5 pp | 26/30 | **FAIL** |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | idle | 890.1 MiB | 890.1 MiB | 0.0 MiB | +0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | idle | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | idle | 90.00 W | 90.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | idle | 212 | 212 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | idle | 14.70 W | 14.46 W | +2.62 W | −6.40 W | ±max(35%, 1.5 W) | 26/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | idle | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | idle | 73.5 °C | 71.5 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | idle | 91.3 °C | 73.5 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | idle | 59.2 °C | 59.2 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | idle | 63.5 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | idle | 2406.0 rpm | 2406.0 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | idle | 27 | 27 | 0 | +1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | idle | 81 | 81 | 0 | +1 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | idle | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | idle | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | idle | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | idle | warning | warning | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | idle | 212 | 212 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | idle | 90.0 | 90.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | idle | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | idle | 14950.4 MiB | 14936.4 MiB | −28.7 MiB | +155.1 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | idle | 5529.6 MiB | 5511.7 MiB | +17.9 MiB | +17.9 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | idle | 30612.9 MiB | 30637.9 MiB | −22.8 MiB | +47.4 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | idle | 15.50 pp | 16.00 pp | +4.00 pp | −18.00 pp | ±15 pp outside range | 28/30 | info |
| `process cpu (each process ≥ 1%)` | proc_pid_rusage every 10 ms, Sightglass's window | idle | 5.69 % of one core | 6.08 % of one core | 0.00 % of one core | −2.25 % of one core | ±2 points outside bracket (PRD §9) | 155/157 | pass |
| `process cpu (each process ≥ 1%, longer window)` | ps TIME before and after (longer window) | idle | 1.32 % of one core | 1.29 % of one core | +0.22 % of one core | −3.45 % of one core | ±2 points (PRD §9) | 71/74 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | idle | 1168.9 MiB | 1169.0 MiB | +0.4 MiB | −1.1 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | idle | 4107.5 MiB | 4096.0 MiB | +11.5 MiB | +11.5 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | idle | 261.52 % of one core | 261.18 % of one core | +0.23 % of one core | +1.06 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | idle | 61.88 pp | 61.73 pp | +0.05 pp | −0.27 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | idle | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | idle | 188.65 % of one core | 261.18 % of one core | −69.29 % of one core | −105.06 % of one core | ±(15% + 10 points) | 2/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | idle | 112.24 % of one core | 261.18 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | idle | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | idle | 0.890 | 1 | −0.110 | −0.319 | Spearman ρ ≥ 0.7 | 29/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | idle | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | idle | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | +0.00 % of one core | ±0.00 % of one core | 640/640 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | idle | 29.2 MiB | 29.2 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 640/640 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | idle | 0.00 W | 0.00 W | 0.00 W | +0.00 W | ±0.00 W | 640/640 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | idle | 1 | 1 | 0 | 0 | ±0 | 640/640 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | load | 27 | 27 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | load | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | load | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `ports: load child on 127.0.0.1 and ::1, same port` | lsof: one process, one port | load | 1 | 1 | 0 | 0 | 1 row | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | load | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | load | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | load | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | load | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | load | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | load | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | load | 1795852664.4 s | 1795852664.4 s | 0.0 s | 0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | load | 200441.3 s | 200441.6 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | load | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | load | 212 | 212 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | load | 64.87 pp | 64.92 pp | 0.00 pp | −0.04 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | load | 53.15 pp | 53.10 pp | +0.01 pp | +0.11 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | load | 9.91 pp | 9.91 pp | 0.00 pp | −0.06 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | load | 35.13 pp | 35.08 pp | 0.00 pp | +0.04 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | load | 62.80 pp | 62.63 pp | 0.00 pp | −0.38 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | load | 40.58 pp | 40.56 pp | 0.00 pp | −0.07 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | load | 92.97 pp | 93.03 pp | 0.00 pp | −0.01 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | load | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | load | 64.87 pp | 59.60 pp | +5.12 pp | +11.84 pp | ±5.00 pp | 14/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | load | 53.15 pp | 53.11 pp | +1.20 pp | +5.86 pp | ±5.00 pp | 29/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | load | 9.91 pp | 5.53 pp | +4.47 pp | +8.69 pp | ±5.00 pp | 21/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | load | 7.601 | 7.790 | 0 | −0.136 | ±0.01 outside bracket | 28/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | load | 6.713 | 6.715 | 0 | −0.029 | ±0.01 outside bracket | 29/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | load | 5.515 | 5.515 | +0.000 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | load | 15225.2 MiB | 15232.1 MiB | +7.2 MiB | +67.8 MiB | ±64 MiB outside bracket | 28/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | load | 5205.8 MiB | 5195.0 MiB | 0.0 MiB | +109.0 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | load | 3469.6 MiB | 3529.1 MiB | +0.3 MiB | +83.5 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | load | 6421.2 MiB | 6419.4 MiB | 0.0 MiB | −65.6 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | load | 2475.4 MiB | 2462.5 MiB | +0.2 MiB | +63.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | load | 118.3 MiB | 132.7 MiB | −8.5 MiB | −67.7 MiB | ±64 MiB outside bracket | 28/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | load | 14237.1 MiB | 14231.9 MiB | 0.0 MiB | −95.2 MiB | ±64 MiB outside bracket | 28/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | load | 82.60 pp | 82.64 pp | +0.04 pp | +0.37 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | load | 5511.7 MiB | 5511.7 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | load | 7168.0 MiB | 7168.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt over the whole command | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +11264.7 KB/s | ±2097.2 KB/s | 28/30 | info |
| `memory.swapGrowthBytesPerSecond` | vm.swapusage read every 10 ms, bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±1 MiB/s outside bracket | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | load | warning | warning | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | load | 107.605 | 324.499 | −157.931 | +7715.293 | ±(50% + 50/s) | 18/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | load | 0 | 0 | 0 | −10.283 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | load | 0 | 3.216 | −2.135 | +9194.891 | ±(50% + 50/s) | 27/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | load | 0 | 0 | 0 | +8937.222 | ±(50% + 50/s) | 29/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 48411.3 KB/s | 49163.9 KB/s | −773.9 KB/s | −2610.8 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 48411.3 KB/s | 49163.9 KB/s | −773.9 KB/s | −2610.8 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 1.3 KB/s | 4.0 KB/s | −3.0 KB/s | +257.5 KB/s | ±max(15%, 4 KB/s) | 17/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 1.6 KB/s | 3.7 KB/s | −2.2 KB/s | −168.7 KB/s | ±max(15%, 4 KB/s) | 22/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 1.3 KB/s | 4.0 KB/s | −3.0 KB/s | +257.5 KB/s | ±max(15%, 4 KB/s) | 17/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 1.6 KB/s | 3.7 KB/s | −2.2 KB/s | −168.7 KB/s | ±max(15%, 4 KB/s) | 22/30 | info |
| `network.primaryName` | route -n get default | load | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | load | 172.22.72.129 | 172.22.72.129 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | load | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | load | false | false | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 48411.3 KB/s | 48672.1 KB/s | +0.3 KB/s | −1.9 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 48411.3 KB/s | 48672.1 KB/s | +0.3 KB/s | −1.9 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 1.3 KB/s | 1.3 KB/s | +0.0 KB/s | −0.1 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 1.6 KB/s | 1.7 KB/s | +0.0 KB/s | −0.2 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 1.3 KB/s | 1.3 KB/s | +0.0 KB/s | −0.1 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 1.6 KB/s | 1.7 KB/s | +0.0 KB/s | −0.2 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 1713.2 KB/s | 1732.5 KB/s | +0.0 KB/s | +0.1 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 39798.2 KB/s | 40473.4 KB/s | +0.2 KB/s | +0.3 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | load | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | load | 31588.3 MiB | 31607.8 MiB | −29.9 MiB | −1055.9 MiB | ±512.0 MiB | 29/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | load | 30386.0 MiB | 30394.7 MiB | +8.0 MiB | −55.7 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | load | 1200.4 MiB | 1202.4 MiB | −23.9 MiB | +36.0 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | load | 42302.6 KB/s | 41397.8 KB/s | +1511.6 KB/s | +207372.4 KB/s | ±max(25%, 1 MB/s) | 26/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 1713.2 KB/s | 3158.2 KB/s | −2284.4 KB/s | +194341.3 KB/s | ±max(25%, 1 MB/s) | 11/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 39798.2 KB/s | 40720.6 KB/s | −1945.5 KB/s | +73012.8 KB/s | ±max(25%, 1 MB/s) | 29/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | load | 0.00 pp | 0.00 pp | 0.00 pp | +58.00 pp | ±15.00 pp | 28/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | load | 956.2 MiB | 1012.4 MiB | −91.1 MiB | −948.0 MiB | ±max(10%, 32 MiB) | 15/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | load | 0.00 pp | 0.00 pp | 0.00 pp | +9.00 pp | ±1 pp outside range | 28/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | load | 0.00 pp | 1.22 pp | −1.47 pp | +45.66 pp | ±5 pp | 26/30 | **FAIL** |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | load | 956.2 MiB | 956.2 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | load | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | load | 90.00 W | 90.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | load | 212 | 212 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | load | 16.71 W | 15.69 W | +1.62 W | +13.32 W | ±max(35%, 1.5 W) | 27/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | load | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | load | 77.8 °C | 75.7 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | load | 95.1 °C | 77.8 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | load | 63.4 °C | 63.4 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | load | 67.4 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | load | 2411.5 rpm | 2411.5 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `cpu.performanceFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters) | load | 3590.415 | 3583.122 | +5.343 | +14.677 | ±5% (MHz) | 30/30 | pass |
| `cpu.efficiencyFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters), background-priority child | load | 2074.774 | 2068.901 | +22.388 | −84.174 | ±5% (MHz) | 30/30 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | load | 64.500 | 65 | 0 | +1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | load | 83 | 83 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | load | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | load | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | load | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | load | warning | warning | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | load | 212 | 212 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | load | 90.0 | 90.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | load | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | load | 15257.6 MiB | 15225.2 MiB | +32.9 MiB | −67.7 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | load | 5529.6 MiB | 5511.7 MiB | +26.2 MiB | +46.3 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | load | 30422.2 MiB | 30386.0 MiB | −23.5 MiB | −45.6 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | load | 10.50 pp | 13.50 pp | +1.50 pp | −29.00 pp | ±15 pp outside range | 29/30 | info |
| `process cpu (each process ≥ 1%, longer window)` | ps TIME before and after (longer window) | load | 2.92 % of one core | 3.05 % of one core | +0.25 % of one core | −13.76 % of one core | ±2 points (PRD §9) | 492/527 | pass |
| `process cpu (load child)` | proc_pid_rusage of own child every 10 ms, same window | load | 99.98 % of one core | 99.70 % of one core | +0.18 % of one core | +2.23 % of one core | ±2 points outside bracket | 116/120 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | load | 1204.8 MiB | 1205.0 MiB | −0.4 MiB | −2.0 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (memory child)` | footprint -p (read after) | load | 1026.1 MiB | 1026.0 MiB | +0.1 MiB | +0.1 MiB | ±5% (PRD §9) | 30/30 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | load | 1026.1 MiB | 1024.0 MiB | +2.1 MiB | +2.1 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | load | 663.94 % of one core | 664.37 % of one core | +0.24 % of one core | +1.26 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | load | 86.86 pp | 86.84 pp | −0.03 pp | −0.19 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | load | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | load | 498.05 % of one core | 664.37 % of one core | −169.87 % of one core | −291.98 % of one core | ±(15% + 10 points) | 0/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | load | 504.37 % of one core | 664.37 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | load | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | load | 0.874 | 1 | −0.126 | −0.204 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | load | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `owners: cpu of owner holding load children` | Σ proc_pid_rusage of the children (lower bound) | load | 504.37 % of one core | 398.29 % of one core | 0.00 % of one core | 0.00 % of one core | ≥ children − 5 points | 30/30 | pass |
| `owners: energy of owner holding load children` | Σ ri_energy_nj of the children (lower bound) | load | 7.75 W | 7.36 W | 0.00 W | 0.00 W | ≥ children − 10% | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | load | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | ±0.00 % of one core | 623/623 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | load | 31.1 MiB | 31.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 623/623 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | load | 0.00 W | 0.00 W | 0.00 W | +0.00 W | ±0.00 W | 623/623 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | load | 1 | 1 | 0 | 0 | ±0 | 623/623 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution.processes[].cpu (load child)` | proc_pid_rusage of own child every 10 ms, between the sweeps | load | 99.80 % of one core | 99.38 % of one core | +0.25 % of one core | +0.63 % of one core | ±2 points outside bracket | 40/40 | pass |
| `attribution.processes[].memoryBytes (memory child)` | footprint -p (read after) | load | 1026.1 MiB | 1026.0 MiB | +0.1 MiB | +0.1 MiB | ±5% | 10/10 | pass |
| `net apps: loopback receive rate of the app holding the load child` | lo0 interface counter over the command's span (bracket) | load | 48958.2 KB/s | 49179.9 KB/s | 0.0 KB/s | +405.2 KB/s | 90%–100% of lo0 | 27/30 | pass |
| `history: cpu.total average over a load span` | host_processor_info busy cores, same span | load | 6.626 | 6.611 | +0.029 | +0.045 | ±0.3 cores | 2/2 | pass |
| `history: load child core-seconds` | proc_pid_rusage of the child over the same span | load | 34.4 s | 39.4 s | −5.0 s | −10.0 s | ±max(10%, 0.5 s) | 4/8 | **FAIL** |
| `battery.systemPowerWatts drop when the load children pause` | Σ ri_energy_nj of the children while running (same minute) | load | 4.72 W | 7.39 W | −0.45 W | −0.45 W | drop ≥ 70% of children | 1/1 | pass |
| `thermal.cpuTemperatureCelsius rises under load` | plausibility: load median − idle median ≥ 3 °C (idle is not controlled) | across phases | 4.4 °C | 3.0 °C | 0.0 °C | 0.0 °C | ≥ 3 °C | 1/1 | info |
| `thermal.cpuTemperatureCelsius idle stability` | standard deviation over idle rounds | across phases | 1.3 °C | 0.0 °C | +1.3 °C | +1.3 °C | ≤ 4 °C | 1/1 | pass |
| `battery.systemPowerWatts rise vs load children energy` | Σ ri_energy_nj of load children (per-process counter) | across phases | 2.00 W | 7.36 W | −3.89 W | −3.89 W | rise ≥ 80% of children | 0/1 | info |

</details>

## State at 1.0.1 (7ce595d, 2026-11-30)

One full run of `sightglass-verify` (default rounds), 16:46–17:11, starting at a load average of
3.8 (2.6 over 5 minutes), with the owner's installed 1.0.0 copy as the only recorder of the
history the verifier reads (it holds the recorder lock; no measurement copy was running):
**271 of 272 checks pass.** One run; no second run.

- Failing: `process cpu (each process ≥ 1%)` (idle): 179 of 204 process rounds inside ±2 points against `ps` over a longer window (the rule needs 90%); median difference +0.30 points, worst −7.6 points. It passed in the 1.0.0 run and failed in a short run earlier the same day, so it is close to
  its threshold at idle.
- `history: load child core-seconds`, which read 0.0 s at 1.0.0 because two copies recorded one
  file, passes.

<details><summary>1.0.1, every check</summary>

| Number | Reference | Phase | Sightglass (median) | Reference (median) | Difference, median | Difference, worst | Tolerance | Rounds in tolerance | Result |
|---|---|---|---|---|---|---|---|---|---|
| `presentation: disk free + purgeable, numbers shown in GB` | Finder: decimal GB of volumeAvailableCapacityForImportantUsage | presentation | 18.600 | 18.546 | +0.054 | +0.054 | ±0.5 GB | 1/1 | pass |
| `presentation: disk total, number shown in GB` | Finder: decimal GB of volumeTotalCapacity | presentation | 494 | 494.385 | −0.385 | −0.385 | ±0.5 GB | 1/1 | pass |
| `presentation: memory total, number shown in GB` | Activity Monitor: binary GB of hw.memsize | presentation | 18 | 18 | 0 | 0 | ±0.05 GB | 1/1 | pass |
| `presentation: 0.03 W prints as` | a non-zero measured value is not shown as zero | presentation | 0.03 | 0.03 | — | — | exact | 1/1 | pass |
| `presentation: 300 B/s prints as` | a non-zero measured value is not shown as zero | presentation | 0.3 KB/s | 0.3 KB/s | — | — | exact | 1/1 | pass |
| `presentation: Other row = measured 0.5 + unavailable` | a partial sum is estimated or unavailable | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: CPU total with one core reset` | total over 3 of 4 cores is estimated | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: JSON timestamp resolution` | fractional seconds present | presentation | sub-second | sub-second | — | — | exact | 1/1 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | idle | 24 | 24 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | idle | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | idle | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | idle | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | idle | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | idle | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | idle | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | idle | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | idle | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | idle | 1795852664.4 s | 1795852664.4 s | 0.0 s | 0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | idle | 191948.8 s | 191949.1 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | idle | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | idle | 212 | 212 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | idle | 22.41 pp | 22.40 pp | 0.00 pp | +0.02 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | idle | 15.19 pp | 15.16 pp | 0.00 pp | +0.09 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | idle | 7.04 pp | 7.07 pp | 0.00 pp | +0.01 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | idle | 77.59 pp | 77.60 pp | 0.00 pp | −0.02 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | idle | 17.20 pp | 17.18 pp | 0.00 pp | −0.41 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | idle | 9.79 pp | 9.87 pp | 0.00 pp | −0.12 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | idle | 36.02 pp | 36.13 pp | 0.00 pp | 0.00 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | idle | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | idle | 22.41 pp | 17.79 pp | +4.31 pp | +14.12 pp | ±5.00 pp | 19/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | idle | 15.19 pp | 14.47 pp | +1.06 pp | +7.97 pp | ±5.00 pp | 27/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | idle | 7.04 pp | 3.14 pp | +3.74 pp | +6.15 pp | ±5.00 pp | 27/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | idle | 2.504 | 2.545 | 0 | −0.039 | ±0.01 outside bracket | 29/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | idle | 2.508 | 2.510 | +0.001 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | idle | 2.583 | 2.590 | −0.002 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | idle | 14204.5 MiB | 14193.1 MiB | +8.2 MiB | +117.8 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | idle | 6048.2 MiB | 6037.6 MiB | +6.0 MiB | +21.7 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | idle | 2826.8 MiB | 2825.4 MiB | 0.0 MiB | +17.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | idle | 5290.7 MiB | 5290.2 MiB | 0.0 MiB | +2.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | idle | 3501.1 MiB | 3510.2 MiB | 0.0 MiB | −79.8 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | idle | 107.7 MiB | 121.6 MiB | −6.7 MiB | −38.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | idle | 11705.7 MiB | 11705.5 MiB | 0.0 MiB | +6.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | idle | 77.06 pp | 77.00 pp | +0.04 pp | +0.64 pp | ±0.40 pp | 29/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | idle | 5814.0 MiB | 5814.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | idle | 7168.0 MiB | 7168.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt over the whole command | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | info |
| `memory.swapGrowthBytesPerSecond` | vm.swapusage read every 10 ms, bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±1 MiB/s outside bracket | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | idle | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | idle | 16.536 | 77.418 | −77.838 | −1553.878 | ±(50% + 50/s) | 17/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | −0.291 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | idle | 0 | 0.285 | +0.194 | +32.126 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.0 KB/s | 0.1 KB/s | −0.1 KB/s | +1.9 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.0 KB/s | 0.1 KB/s | −0.1 KB/s | +1.9 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.8 KB/s | 2.3 KB/s | +1.5 KB/s | +41.4 KB/s | ±max(15%, 4 KB/s) | 22/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.3 KB/s | 1.8 KB/s | +1.2 KB/s | +597.9 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 1.8 KB/s | 2.3 KB/s | +1.5 KB/s | +41.4 KB/s | ±max(15%, 4 KB/s) | 22/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 1.3 KB/s | 1.8 KB/s | +1.2 KB/s | +597.9 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.primaryName` | route -n get default | idle | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | idle | 172.22.72.129 | 172.22.72.129 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | idle | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | idle | false | false | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.8 KB/s | 1.8 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.3 KB/s | 1.3 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.8 KB/s | 1.8 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.3 KB/s | 1.3 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 290.7 KB/s | 290.7 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 483.0 KB/s | 483.0 KB/s | +0.0 KB/s | +0.1 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | idle | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | idle | 17679.6 MiB | 17679.8 MiB | −0.1 MiB | −5.0 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | idle | 14863.2 MiB | 14863.5 MiB | +0.0 MiB | −1.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | idle | 2816.3 MiB | 2816.3 MiB | 0.0 MiB | −1.2 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | idle | 987.9 KB/s | 1630.5 KB/s | −439.1 KB/s | −3063.3 KB/s | ±max(25%, 1 MB/s) | 27/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 290.7 KB/s | 1191.6 KB/s | −668.3 KB/s | −33762.9 KB/s | ±max(25%, 1 MB/s) | 18/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 483.0 KB/s | 578.4 KB/s | −468.7 KB/s | −8310.5 KB/s | ±max(25%, 1 MB/s) | 21/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | idle | 0.00 pp | 0.00 pp | 0.00 pp | 0.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | idle | 21.2 MiB | 21.2 MiB | 0.0 MiB | +151.6 MiB | ±max(10%, 32 MiB) | 25/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | idle | 0.00 pp | 0.00 pp | 0.00 pp | 0.00 pp | ±1 pp outside range | 30/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | idle | 0.00 pp | 0.00 pp | 0.00 pp | −0.01 pp | ±5 pp | 30/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | idle | 21.2 MiB | 21.2 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | idle | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | idle | 90.00 W | 90.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | idle | 212 | 212 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | idle | 10.27 W | 10.23 W | +1.41 W | −16.80 W | ±max(35%, 1.5 W) | 23/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | idle | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | idle | 67.1 °C | 64.9 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | idle | 85.1 °C | 67.1 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | idle | 54.4 °C | 54.4 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 2/2 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | idle | 61.0 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 152/152 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | idle | 2410.4 rpm | 2410.4 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | idle | 22 | 22 | 0 | +1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | idle | 77 | 77 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | idle | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | idle | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | idle | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | idle | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | idle | 212 | 212 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | idle | 90.0 | 90.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | idle | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | idle | 14233.6 MiB | 14204.5 MiB | −29.4 MiB | −48.0 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | idle | 5836.8 MiB | 5814.0 MiB | +22.8 MiB | +22.8 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | idle | 14877.3 MiB | 14863.2 MiB | +14.1 MiB | +18.6 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | idle | 0.00 pp | 0.00 pp | 0.00 pp | +1.00 pp | ±15 pp outside range | 30/30 | info |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | idle | 3.22 % of one core | 3.33 % of one core | +0.30 % of one core | −7.64 % of one core | ±2 points (PRD §9) | 179/204 | **FAIL** |
| `process footprintBytes (3 largest)` | footprint -p (read after) | idle | 1170.0 MiB | 1170.0 MiB | +0.4 MiB | −1.2 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | idle | 4107.5 MiB | 4096.0 MiB | +11.5 MiB | +11.5 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | idle | 210.78 % of one core | 210.87 % of one core | −0.36 % of one core | −1.81 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | idle | 79.40 pp | 79.35 pp | +0.12 pp | +0.67 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | idle | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | idle | 144.75 % of one core | 210.87 % of one core | −66.63 % of one core | −86.14 % of one core | ±(15% + 10 points) | 2/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | idle | 127.19 % of one core | 210.87 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | idle | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | idle | 0.869 | 1 | −0.131 | −0.268 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | idle | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | idle | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | ±0.00 % of one core | 640/640 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | idle | 25.6 MiB | 25.6 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 640/640 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | idle | 0.00 W | 0.00 W | 0.00 W | 0.00 W | ±0.00 W | 640/640 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | idle | 1 | 1 | 0 | 0 | ±0 | 640/640 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | load | 25 | 25 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | load | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | load | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `ports: load child on 127.0.0.1 and ::1, same port` | lsof: one process, one port | load | 1 | 1 | 0 | 0 | 1 row | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | load | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | load | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | load | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | load | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | load | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | load | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | load | 1795852664.4 s | 1795852664.4 s | 0.0 s | 0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | load | 192646.0 s | 192646.3 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | load | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | load | 212 | 212 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | load | 66.07 pp | 66.07 pp | 0.00 pp | −0.07 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | load | 58.33 pp | 58.30 pp | 0.00 pp | −0.14 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | load | 7.70 pp | 7.70 pp | 0.00 pp | +0.03 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | load | 33.93 pp | 33.93 pp | 0.00 pp | +0.07 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | load | 54.44 pp | 54.37 pp | 0.00 pp | −0.51 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | load | 37.93 pp | 37.94 pp | 0.00 pp | −0.20 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | load | 99.84 pp | 99.84 pp | 0.00 pp | −0.01 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | load | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | load | 66.07 pp | 61.37 pp | +5.13 pp | −8.69 pp | ±5.00 pp | 14/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | load | 58.33 pp | 58.24 pp | +0.70 pp | −12.50 pp | ±5.00 pp | 29/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | load | 7.70 pp | 3.13 pp | +4.60 pp | +5.45 pp | ±5.00 pp | 27/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | load | 7.083 | 7.085 | +0.000 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | load | 6.028 | 6.030 | 0 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | load | 4.279 | 4.275 | +0.000 | +0.004 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | load | 14562.5 MiB | 14548.5 MiB | +5.6 MiB | +14.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | load | 5887.9 MiB | 5882.0 MiB | +0.4 MiB | +13.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | load | 2812.1 MiB | 2811.7 MiB | +0.0 MiB | +1.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | load | 5806.3 MiB | 5811.3 MiB | 0.0 MiB | +6.6 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | load | 3138.1 MiB | 3137.3 MiB | 0.0 MiB | −11.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | load | 104.3 MiB | 115.0 MiB | −1.4 MiB | −15.5 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | load | 12921.6 MiB | 12914.5 MiB | 0.0 MiB | +11.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | load | 79.01 pp | 78.93 pp | +0.03 pp | +0.08 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | load | 5806.0 MiB | 5806.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | load | 7168.0 MiB | 7168.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt over the whole command | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | info |
| `memory.swapGrowthBytesPerSecond` | vm.swapusage read every 10 ms, bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±1 MiB/s outside bracket | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | load | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | load | 16.557 | 59.241 | −36.457 | −1397.246 | ±(50% + 50/s) | 22/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | load | 0 | 0 | 0 | −0.291 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | load | 0 | 0.581 | −0.581 | +9.808 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | load | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 47252.5 KB/s | 47189.8 KB/s | −505.2 KB/s | −1720.6 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 47252.5 KB/s | 47189.8 KB/s | −505.2 KB/s | −1720.6 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 1.0 KB/s | 2.4 KB/s | −1.8 KB/s | +123.1 KB/s | ±max(15%, 4 KB/s) | 22/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 0.9 KB/s | 1.6 KB/s | +1.1 KB/s | +6.0 KB/s | ±max(15%, 4 KB/s) | 29/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 1.0 KB/s | 2.4 KB/s | −1.8 KB/s | +123.1 KB/s | ±max(15%, 4 KB/s) | 22/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 0.9 KB/s | 1.6 KB/s | +1.1 KB/s | +6.0 KB/s | ±max(15%, 4 KB/s) | 29/30 | info |
| `network.primaryName` | route -n get default | load | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | load | 172.22.72.129 | 172.22.72.129 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | load | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | load | false | false | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 47252.5 KB/s | 47432.5 KB/s | +0.3 KB/s | +0.3 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 47252.5 KB/s | 47432.5 KB/s | +0.3 KB/s | +0.3 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 1.0 KB/s | 1.0 KB/s | +0.0 KB/s | −0.3 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.9 KB/s | 0.9 KB/s | +0.0 KB/s | −2.4 KB/s | ±max(1%, 200 B/s) outside bracket | 29/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 1.0 KB/s | 1.0 KB/s | +0.0 KB/s | −0.3 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.9 KB/s | 0.9 KB/s | +0.0 KB/s | −2.4 KB/s | ±max(1%, 200 B/s) outside bracket | 29/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 212.6 KB/s | 212.6 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 39140.8 KB/s | 39054.9 KB/s | +0.2 KB/s | +0.3 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | load | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | load | 17444.8 MiB | 17465.1 MiB | −14.9 MiB | −52.3 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | load | 14647.5 MiB | 14629.0 MiB | +3.4 MiB | +15.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | load | 2794.3 MiB | 2820.4 MiB | −26.1 MiB | +38.0 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | load | 39867.8 KB/s | 39725.3 KB/s | −2349.6 KB/s | +30351.3 KB/s | ±max(25%, 1 MB/s) | 28/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 212.6 KB/s | 612.7 KB/s | −436.0 KB/s | −9019.0 KB/s | ±max(25%, 1 MB/s) | 20/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 39140.8 KB/s | 38392.6 KB/s | +1830.1 KB/s | +7134.1 KB/s | ±max(25%, 1 MB/s) | 30/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | load | 0.00 pp | 0.00 pp | 0.00 pp | 0.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | load | 21.2 MiB | 21.2 MiB | 0.0 MiB | −272.4 MiB | ±max(10%, 32 MiB) | 24/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | load | 0.00 pp | 0.00 pp | 0.00 pp | 0.00 pp | ±1 pp outside range | 30/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | load | 0.00 pp | 0.00 pp | 0.00 pp | −0.55 pp | ±5 pp | 30/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | load | 21.2 MiB | 21.2 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | load | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | load | 90.00 W | 90.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | load | 212 | 212 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | load | 18.43 W | 18.15 W | +1.14 W | −11.93 W | ±max(35%, 1.5 W) | 27/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | load | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | load | 81.3 °C | 78.9 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | load | 98.8 °C | 81.3 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | load | 74.4 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 152/152 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | load | 2408.1 rpm | 2408.1 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `cpu.performanceFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters) | load | 3576.003 | 3575.904 | +0.111 | +5.842 | ±5% (MHz) | 30/30 | pass |
| `cpu.efficiencyFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters), background-priority child | load | 2444.451 | 2390.630 | +35.990 | +72.255 | ±5% (MHz) | 30/30 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | load | 66 | 66 | 0 | −1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | load | 79 | 79 | 0 | +1 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | load | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | load | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | load | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | load | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | load | 212 | 212 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | load | 90.0 | 90.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | load | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | load | 14540.8 MiB | 14562.5 MiB | −26.4 MiB | +54.2 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | load | 5836.8 MiB | 5806.0 MiB | +30.8 MiB | +30.8 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | load | 14686.6 MiB | 14647.5 MiB | +30.9 MiB | −74.8 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | load | 0.00 pp | 0.00 pp | 0.00 pp | +1.00 pp | ±15 pp outside range | 30/30 | info |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | load | 28.81 % of one core | 28.18 % of one core | +0.32 % of one core | −8.61 % of one core | ±2 points (PRD §9) | 337/370 | pass |
| `process cpu (load child)` | proc_pid_rusage of own child every 10 ms, same window | load | 99.57 % of one core | 99.21 % of one core | +0.24 % of one core | +0.68 % of one core | ±2 points outside bracket | 120/120 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | load | 1194.4 MiB | 1194.5 MiB | +0.4 MiB | −0.5 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (memory child)` | footprint -p (read after) | load | 1026.1 MiB | 1026.0 MiB | +0.1 MiB | +0.1 MiB | ±5% (PRD §9) | 30/30 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | load | 1026.1 MiB | 1024.0 MiB | +2.1 MiB | +2.1 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | load | 694.33 % of one core | 694.48 % of one core | +0.26 % of one core | +0.83 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | load | 93.32 pp | 93.36 pp | −0.04 pp | −0.11 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | load | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | load | 505.45 % of one core | 694.48 % of one core | −189.94 % of one core | −265.89 % of one core | ±(15% + 10 points) | 0/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | load | 502.77 % of one core | 694.48 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | load | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | load | 0.825 | 1 | −0.175 | −0.277 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | load | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `owners: cpu of owner holding load children` | Σ proc_pid_rusage of the children (lower bound) | load | 502.77 % of one core | 396.43 % of one core | 0.00 % of one core | 0.00 % of one core | ≥ children − 5 points | 30/30 | pass |
| `owners: energy of owner holding load children` | Σ ri_energy_nj of the children (lower bound) | load | 7.46 W | 7.00 W | 0.00 W | 0.00 W | ≥ children − 10% | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | load | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | +0.00 % of one core | ±0.00 % of one core | 640/640 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | load | 25.6 MiB | 25.6 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 640/640 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | load | 0.00 W | 0.00 W | 0.00 W | +0.00 W | ±0.00 W | 640/640 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | load | 1 | 1 | 0 | 0 | ±0 | 640/640 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution.processes[].cpu (load child)` | proc_pid_rusage of own child every 10 ms, between the sweeps | load | 99.61 % of one core | 99.17 % of one core | +0.36 % of one core | +0.70 % of one core | ±2 points outside bracket | 40/40 | pass |
| `attribution.processes[].memoryBytes (memory child)` | footprint -p (read after) | load | 1026.1 MiB | 1026.0 MiB | +0.1 MiB | +0.1 MiB | ±5% | 10/10 | pass |
| `net apps: loopback receive rate of the app holding the load child` | lo0 interface counter over the command's span (bracket) | load | 46895.6 KB/s | 47243.3 KB/s | 0.0 KB/s | 0.0 KB/s | 90%–100% of lo0 | 30/30 | pass |
| `history: cpu.total average over a load span` | host_processor_info busy cores, same span | load | 6.796 | 6.771 | +0.025 | +0.034 | ±0.3 cores | 2/2 | pass |
| `history: load child core-seconds` | proc_pid_rusage of the child over the same span | load | 39.7 s | 39.7 s | +0.0 s | +0.0 s | ±max(10%, 0.5 s) | 8/8 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | load | 64.1 °C | 64.1 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 2/2 | pass |
| `battery.systemPowerWatts drop when the load children pause` | Σ ri_energy_nj of the children while running (same minute) | load | 8.48 W | 7.63 W | 0.00 W | 0.00 W | drop ≥ 70% of children | 1/1 | pass |
| `thermal.cpuTemperatureCelsius rises under load` | plausibility: load median − idle median ≥ 3 °C (idle is not controlled) | across phases | 14.3 °C | 3.0 °C | 0.0 °C | 0.0 °C | ≥ 3 °C | 1/1 | info |
| `thermal.cpuTemperatureCelsius idle stability` | standard deviation over idle rounds | across phases | 0.9 °C | 0.0 °C | +0.9 °C | +0.9 °C | ≤ 4 °C | 1/1 | pass |
| `battery.systemPowerWatts rise vs load children energy` | Σ ri_energy_nj of load children (per-process counter) | across phases | 8.16 W | 7.00 W | 0.00 W | 0.00 W | rise ≥ 80% of children | 1/1 | info |

</details>

## State at 1.0.0 (94248b5, 2026-11-30)

One full run of `sightglass-verify` (default rounds, 30 idle and 30 load) with the release
`sightglass` binary, 15:04–15:29, starting at a load average of 3.0, nothing else of ours
running: **271 of 272 checks pass.** One run only: there was no second run to see whether the
failure reproduces.

- `history: load child core-seconds` (load): the recorded history held **0.0 s** of the busy
  child's CPU time against 40.0 s from `proc_pid_rusage`, 0 of 8 rounds inside ±10%. In the
  two runs at 461aede it held 33.6 s (4 of 8). The cause is not yet known; the history's
  handling of process instances changed in this release (looked up on demand, pruned with
  their data), so that is the first place to look.

The cluster frequency check and swap growth, which failed at 461aede, pass after their fixes.

<details><summary>1.0.0, every check</summary>

| Number | Reference | Phase | Sightglass (median) | Reference (median) | Difference, median | Difference, worst | Tolerance | Rounds in tolerance | Result |
|---|---|---|---|---|---|---|---|---|---|
| `presentation: disk free + purgeable, numbers shown in GB` | Finder: decimal GB of volumeAvailableCapacityForImportantUsage | presentation | 24.900 | 24.868 | +0.032 | +0.032 | ±0.5 GB | 1/1 | pass |
| `presentation: disk total, number shown in GB` | Finder: decimal GB of volumeTotalCapacity | presentation | 494 | 494.385 | −0.385 | −0.385 | ±0.5 GB | 1/1 | pass |
| `presentation: memory total, number shown in GB` | Activity Monitor: binary GB of hw.memsize | presentation | 18 | 18 | 0 | 0 | ±0.05 GB | 1/1 | pass |
| `presentation: 0.03 W prints as` | a non-zero measured value is not shown as zero | presentation | 0.03 | 0.03 | — | — | exact | 1/1 | pass |
| `presentation: 300 B/s prints as` | a non-zero measured value is not shown as zero | presentation | 0.3 KB/s | 0.3 KB/s | — | — | exact | 1/1 | pass |
| `presentation: Other row = measured 0.5 + unavailable` | a partial sum is estimated or unavailable | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: CPU total with one core reset` | total over 3 of 4 cores is estimated | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: JSON timestamp resolution` | fractional seconds present | presentation | sub-second | sub-second | — | — | exact | 1/1 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | idle | 24 | 24 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | idle | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | idle | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | idle | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | idle | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | idle | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | idle | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | idle | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | idle | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | idle | 1795852664.4 s | 1795852664.4 s | 0.0 s | 0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | idle | 185803.4 s | 185803.7 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | idle | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | idle | 212 | 212 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | idle | 12.67 pp | 12.67 pp | 0.00 pp | −0.05 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | idle | 5.19 pp | 5.14 pp | 0.00 pp | −0.05 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | idle | 7.63 pp | 7.64 pp | 0.00 pp | +0.01 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | idle | 87.33 pp | 87.33 pp | 0.00 pp | +0.05 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | idle | 9.39 pp | 9.41 pp | 0.00 pp | −0.33 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | idle | 8.39 pp | 8.33 pp | 0.00 pp | +0.11 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | idle | 17.69 pp | 17.70 pp | 0.00 pp | 0.00 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | idle | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | idle | 12.67 pp | 8.40 pp | +3.63 pp | +9.77 pp | ±5.00 pp | 19/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | idle | 5.19 pp | 4.04 pp | +1.26 pp | +5.51 pp | ±5.00 pp | 28/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | idle | 7.63 pp | 3.88 pp | +3.13 pp | +4.84 pp | ±5.00 pp | 30/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | idle | 1.679 | 1.680 | +0.000 | +0.034 | ±0.01 outside bracket | 29/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | idle | 2.009 | 1.990 | +0.001 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | idle | 2.495 | 2.490 | +0.000 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | idle | 14208.4 MiB | 14193.7 MiB | +9.5 MiB | −44.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | idle | 6377.1 MiB | 6372.0 MiB | +4.7 MiB | +14.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | idle | 2856.7 MiB | 2856.0 MiB | 0.0 MiB | +1.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | idle | 4958.0 MiB | 4956.4 MiB | 0.0 MiB | +1.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | idle | 3509.6 MiB | 3509.2 MiB | 0.0 MiB | +12.7 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | idle | 132.9 MiB | 141.2 MiB | −7.2 MiB | +36.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | idle | 10675.6 MiB | 10671.2 MiB | 0.0 MiB | +6.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | idle | 77.09 pp | 77.01 pp | +0.05 pp | −0.24 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | idle | 6334.1 MiB | 6334.1 MiB | +0.0 MiB | +0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | idle | 7168.0 MiB | 7168.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt over the whole command | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | −5627.9 KB/s | ±2097.2 KB/s | 29/30 | info |
| `memory.swapGrowthBytesPerSecond` | vm.swapusage read every 10 ms, bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | −0.1 KB/s | ±1 MiB/s outside bracket | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | idle | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | idle | 57.208 | 103.431 | −47.312 | +6871.544 | ±(50% + 50/s) | 22/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | −0.286 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | idle | 3.235 | 2.800 | −1.928 | +52.132 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.1 KB/s | 0.1 KB/s | −0.1 KB/s | +0.8 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.1 KB/s | 0.1 KB/s | −0.1 KB/s | +0.8 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.6 KB/s | 2.8 KB/s | −1.3 KB/s | +133.0 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.2 KB/s | 2.7 KB/s | −2.1 KB/s | +1197.2 KB/s | ±max(15%, 4 KB/s) | 18/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 1.6 KB/s | 2.8 KB/s | −1.3 KB/s | +133.0 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 1.2 KB/s | 2.7 KB/s | −2.1 KB/s | +1197.2 KB/s | ±max(15%, 4 KB/s) | 18/30 | info |
| `network.primaryName` | route -n get default | idle | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | idle | 172.22.72.129 | 172.22.72.129 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | idle | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | idle | false | false | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.1 KB/s | 0.1 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.1 KB/s | 0.1 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.6 KB/s | 1.6 KB/s | +0.0 KB/s | −3.4 KB/s | ±max(1%, 200 B/s) outside bracket | 29/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.2 KB/s | 1.2 KB/s | +0.0 KB/s | −0.2 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.6 KB/s | 1.6 KB/s | +0.0 KB/s | −3.4 KB/s | ±max(1%, 200 B/s) outside bracket | 29/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.2 KB/s | 1.2 KB/s | +0.0 KB/s | −0.2 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 1505.7 KB/s | 1505.7 KB/s | +0.0 KB/s | +1.1 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 497.9 KB/s | 497.9 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | idle | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | idle | 23710.2 MiB | 23709.2 MiB | −0.1 MiB | +2.1 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | idle | 20935.7 MiB | 20934.7 MiB | +0.0 MiB | +0.4 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | idle | 2774.6 MiB | 2774.6 MiB | 0.0 MiB | −1.1 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | idle | 3396.5 KB/s | 3266.3 KB/s | −1025.3 KB/s | −24694.1 KB/s | ±max(25%, 1 MB/s) | 21/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 1505.7 KB/s | 1940.7 KB/s | +1685.5 KB/s | +112670.5 KB/s | ±max(25%, 1 MB/s) | 10/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 497.9 KB/s | 695.7 KB/s | −513.0 KB/s | −11486.3 KB/s | ±max(25%, 1 MB/s) | 19/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | idle | 0.00 pp | 0.00 pp | 0.00 pp | 0.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | idle | 21.3 MiB | 21.3 MiB | 0.0 MiB | +151.6 MiB | ±max(10%, 32 MiB) | 27/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | idle | 0.00 pp | 0.00 pp | 0.00 pp | 0.00 pp | ±1 pp outside range | 30/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | idle | 0.00 pp | 0.00 pp | 0.00 pp | −1.22 pp | ±5 pp | 30/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | idle | 21.3 MiB | 21.3 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | idle | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | idle | 90.00 W | 90.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | idle | 212 | 212 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | idle | 2.50 W | 4.82 W | −1.74 W | −20.53 W | ±max(35%, 1.5 W) | 15/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | idle | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | idle | 54.1 °C | 52.5 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | idle | 73.6 °C | 54.1 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | idle | 49.1 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 153/153 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | idle | 0.0 rpm | 0.0 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | idle | 13 | 13 | 0 | −1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | idle | 77 | 77 | 0 | −1 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | idle | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | idle | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | idle | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | idle | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | idle | 212 | 212 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | idle | 90.0 | 90.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | idle | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | idle | 14233.6 MiB | 14208.4 MiB | +24.2 MiB | −50.7 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | idle | 6348.8 MiB | 6334.1 MiB | +21.3 MiB | −47.7 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | idle | 20980.8 MiB | 20935.7 MiB | +43.8 MiB | −47.1 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | idle | 0.00 pp | 0.00 pp | 0.00 pp | +50.00 pp | ±15 pp outside range | 29/30 | info |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | idle | 3.94 % of one core | 3.78 % of one core | +0.31 % of one core | −7.71 % of one core | ±2 points (PRD §9) | 205/222 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | idle | 1182.7 MiB | 1184.0 MiB | +0.4 MiB | −2.5 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | idle | 4107.4 MiB | 4096.0 MiB | +11.4 MiB | +11.4 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | idle | 96.55 % of one core | 96.47 % of one core | −0.25 % of one core | −1.28 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | idle | 50.96 pp | 50.28 pp | +0.11 pp | +0.78 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | idle | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | idle | 56.05 % of one core | 96.47 % of one core | −40.69 % of one core | −76.61 % of one core | ±(15% + 10 points) | 0/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | idle | 24.27 % of one core | 96.47 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | idle | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | idle | 0.892 | 1 | −0.108 | −0.194 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | idle | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | idle | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | +0.00 % of one core | ±0.00 % of one core | 650/650 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | idle | 24.1 MiB | 24.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 650/650 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | idle | 0.00 W | 0.00 W | 0.00 W | 0.00 W | ±0.00 W | 650/650 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | idle | 1 | 1 | 0 | 0 | ±0 | 650/650 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | idle | 43.3 °C | 43.3 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 3/3 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | load | 25 | 25 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | load | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | load | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `ports: load child on 127.0.0.1 and ::1, same port` | lsof: one process, one port | load | 1 | 1 | 0 | 0 | 1 row | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | load | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | load | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | load | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | load | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | load | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | load | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | load | 1795852664.4 s | 1795852664.4 s | 0.0 s | 0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | load | 186507.3 s | 186507.6 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | load | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | load | 212 | 212 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | load | 56.64 pp | 56.63 pp | 0.00 pp | −0.14 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | load | 48.89 pp | 48.87 pp | 0.00 pp | −0.14 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | load | 7.42 pp | 7.41 pp | 0.00 pp | +0.02 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | load | 43.36 pp | 43.37 pp | 0.00 pp | +0.14 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | load | 43.70 pp | 43.73 pp | 0.00 pp | +0.61 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | load | 27.04 pp | 27.00 pp | 0.00 pp | −0.14 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | load | 91.48 pp | 91.49 pp | 0.00 pp | −0.04 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | load | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | load | 56.64 pp | 52.36 pp | +4.79 pp | +9.94 pp | ±5.00 pp | 18/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | load | 48.89 pp | 48.50 pp | +0.66 pp | +4.10 pp | ±5.00 pp | 30/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | load | 7.42 pp | 3.15 pp | +4.18 pp | +6.51 pp | ±5.00 pp | 25/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | load | 5.810 | 5.815 | +0.000 | +0.036 | ±0.01 outside bracket | 28/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | load | 4.716 | 4.715 | 0 | +0.009 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | load | 3.548 | 3.550 | 0 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | load | 14364.4 MiB | 14339.1 MiB | +7.5 MiB | +28.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | load | 6048.6 MiB | 6034.4 MiB | +12.5 MiB | +94.1 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | load | 2851.4 MiB | 2852.4 MiB | +0.3 MiB | +0.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | load | 5477.5 MiB | 5481.5 MiB | 0.0 MiB | −31.5 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | load | 3322.8 MiB | 3322.1 MiB | 0.0 MiB | +1.1 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | load | 120.3 MiB | 140.6 MiB | −7.8 MiB | −69.3 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | load | 11901.9 MiB | 11921.0 MiB | 0.0 MiB | −38.6 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | load | 77.93 pp | 77.79 pp | +0.04 pp | +0.15 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | load | 6262.1 MiB | 6262.1 MiB | +0.0 MiB | +0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | load | 7168.0 MiB | 7168.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt over the whole command | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | −5193.4 KB/s | ±2097.2 KB/s | 29/30 | info |
| `memory.swapGrowthBytesPerSecond` | vm.swapusage read every 10 ms, bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±1 MiB/s outside bracket | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | load | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | load | 26.037 | 52.580 | −57.257 | +688.137 | ±(50% + 50/s) | 23/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | load | 0 | 0 | 0 | −1.309 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | load | 0 | 1.164 | +2.068 | +95.429 | ±(50% + 50/s) | 29/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | load | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 46283.1 KB/s | 46740.9 KB/s | −514.8 KB/s | −2599.6 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 46283.1 KB/s | 46740.9 KB/s | −514.8 KB/s | −2599.6 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 0.7 KB/s | 1.7 KB/s | −1.1 KB/s | −29.7 KB/s | ±max(15%, 4 KB/s) | 26/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 0.7 KB/s | 1.3 KB/s | −0.9 KB/s | −2.8 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 0.7 KB/s | 1.7 KB/s | −1.1 KB/s | −29.7 KB/s | ±max(15%, 4 KB/s) | 26/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 0.7 KB/s | 1.3 KB/s | −0.9 KB/s | −2.8 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.primaryName` | route -n get default | load | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | load | 172.22.72.129 | 172.22.72.129 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | load | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | load | false | false | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 46283.1 KB/s | 46456.3 KB/s | +0.3 KB/s | −2074.1 KB/s | ±max(1%, 200 B/s) outside bracket | 29/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 46283.1 KB/s | 46456.3 KB/s | +0.3 KB/s | −2074.1 KB/s | ±max(1%, 200 B/s) outside bracket | 29/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.7 KB/s | 0.7 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.7 KB/s | 0.7 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.7 KB/s | 0.7 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.7 KB/s | 0.7 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 350.1 KB/s | 350.1 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 39043.6 KB/s | 38723.6 KB/s | +0.2 KB/s | +0.3 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | load | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | load | 23462.4 MiB | 23473.3 MiB | −2.1 MiB | −43.8 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | load | 20702.8 MiB | 20707.0 MiB | +2.1 MiB | −52.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | load | 2749.1 MiB | 2775.1 MiB | −26.0 MiB | +36.1 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | load | 39811.6 KB/s | 39589.0 KB/s | +1533.3 KB/s | −48259.0 KB/s | ±max(25%, 1 MB/s) | 29/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 350.1 KB/s | 1378.3 KB/s | −1164.9 KB/s | −17474.3 KB/s | ±max(25%, 1 MB/s) | 14/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 39043.6 KB/s | 39613.5 KB/s | −1914.6 KB/s | −9444.4 KB/s | ±max(25%, 1 MB/s) | 30/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | load | 0.00 pp | 0.00 pp | 0.00 pp | 0.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | load | 21.3 MiB | 21.3 MiB | 0.0 MiB | −270.7 MiB | ±max(10%, 32 MiB) | 21/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | load | 0.00 pp | 0.00 pp | 0.00 pp | 0.00 pp | ±1 pp outside range | 30/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | load | 0.00 pp | 0.00 pp | 0.00 pp | −1.09 pp | ±5 pp | 30/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | load | 21.3 MiB | 21.3 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | load | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | load | 90.00 W | 90.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | load | 212 | 212 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | load | 11.30 W | 12.26 W | −2.20 W | −15.10 W | ±max(35%, 1.5 W) | 26/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | load | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | load | 68.1 °C | 66.1 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | load | 85.2 °C | 68.1 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | load | 62.4 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 154/154 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | load | 2320.7 rpm | 2320.7 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `cpu.performanceFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters) | load | 3595.456 | 3589.892 | +5.005 | +11.540 | ±5% (MHz) | 30/30 | pass |
| `cpu.efficiencyFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters), background-priority child | load | 1685.965 | 1715.393 | −43.702 | −121.820 | ±5% (MHz) | 27/30 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | load | 57 | 57 | 0 | +1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | load | 78 | 78 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | load | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | load | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | load | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | load | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | load | 212 | 212 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | load | 90.0 | 90.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | load | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | load | 14336.0 MiB | 14364.4 MiB | −27.3 MiB | −51.2 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | load | 6246.4 MiB | 6262.1 MiB | −15.7 MiB | −39.7 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | load | 20694.7 MiB | 20702.8 MiB | −18.2 MiB | −41.0 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | load | 0.00 pp | 0.00 pp | 0.00 pp | +1.00 pp | ±15 pp outside range | 30/30 | info |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | load | 17.70 % of one core | 16.08 % of one core | +0.30 % of one core | −5.24 % of one core | ±2 points (PRD §9) | 323/341 | pass |
| `process cpu (load child)` | proc_pid_rusage of own child every 10 ms, same window | load | 100.27 % of one core | 99.96 % of one core | +0.24 % of one core | +1.69 % of one core | ±2 points outside bracket | 120/120 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | load | 1179.5 MiB | 1179.5 MiB | +0.4 MiB | −6.3 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (memory child)` | footprint -p (read after) | load | 1026.2 MiB | 1026.0 MiB | +0.2 MiB | +0.2 MiB | ±5% (PRD §9) | 30/30 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | load | 1026.2 MiB | 1024.0 MiB | +2.2 MiB | +2.2 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | load | 583.90 % of one core | 583.67 % of one core | +0.27 % of one core | −0.98 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | load | 92.29 pp | 92.29 pp | −0.04 pp | +0.15 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | load | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | load | 428.15 % of one core | 583.67 % of one core | −157.34 % of one core | −233.21 % of one core | ±(15% + 10 points) | 0/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | load | 505.99 % of one core | 583.67 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | load | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | load | 0.831 | 1 | −0.169 | −0.274 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | load | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `owners: cpu of owner holding load children` | Σ proc_pid_rusage of the children (lower bound) | load | 505.99 % of one core | 399.71 % of one core | 0.00 % of one core | 0.00 % of one core | ≥ children − 5 points | 30/30 | pass |
| `owners: energy of owner holding load children` | Σ ri_energy_nj of the children (lower bound) | load | 7.66 W | 7.34 W | 0.00 W | 0.00 W | ≥ children − 10% | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | load | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | ±0.00 % of one core | 651/651 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | load | 23.9 MiB | 23.9 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 651/651 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | load | 0.00 W | 0.00 W | 0.00 W | +0.00 W | ±0.00 W | 651/651 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | load | 1 | 1 | 0 | 0 | ±0 | 651/651 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution.processes[].cpu (load child)` | proc_pid_rusage of own child every 10 ms, between the sweeps | load | 100.30 % of one core | 99.96 % of one core | +0.30 % of one core | +0.57 % of one core | ±2 points outside bracket | 40/40 | pass |
| `attribution.processes[].memoryBytes (memory child)` | footprint -p (read after) | load | 1026.2 MiB | 1026.0 MiB | +0.2 MiB | +0.2 MiB | ±5% | 10/10 | pass |
| `net apps: loopback receive rate of the app holding the load child` | lo0 interface counter over the command's span (bracket) | load | 46510.2 KB/s | 46595.7 KB/s | 0.0 KB/s | 0.0 KB/s | 90%–100% of lo0 | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | load | 54.8 °C | 54.8 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 4/4 | pass |
| `history: cpu.total average over a load span` | host_processor_info busy cores, same span | load | 6.012 | 6.050 | −0.038 | −0.075 | ±0.3 cores | 2/2 | pass |
| `history: load child core-seconds` | proc_pid_rusage of the child over the same span | load | 0.0 s | 40.0 s | −40.0 s | −40.0 s | ±max(10%, 0.5 s) | 0/8 | **FAIL** |
| `battery.systemPowerWatts drop when the load children pause` | Σ ri_energy_nj of the children while running (same minute) | load | 7.54 W | 7.42 W | 0.00 W | 0.00 W | drop ≥ 70% of children | 1/1 | pass |
| `thermal.cpuTemperatureCelsius rises under load` | plausibility: load median − idle median ≥ 3 °C (idle is not controlled) | across phases | 14.0 °C | 3.0 °C | 0.0 °C | 0.0 °C | ≥ 3 °C | 1/1 | info |
| `thermal.cpuTemperatureCelsius idle stability` | standard deviation over idle rounds | across phases | 1.6 °C | 0.0 °C | +1.6 °C | +1.6 °C | ≤ 4 °C | 1/1 | pass |
| `battery.systemPowerWatts rise vs load children energy` | Σ ri_energy_nj of load children (per-process counter) | across phases | 8.79 W | 7.34 W | 0.00 W | 0.00 W | rise ≥ 80% of children | 1/1 | info |

</details>

## Pre-release measurements at 461aede (2026-11-30)

Two full runs of `sightglass-verify` (default rounds: 30 idle and 30 load) with the release
`sightglass` binary, nothing else of ours building, rendering or measuring. Each run started
with the 1-minute load average under 3 (2.58 and 2.84); the verifier's own load raised it to
about 7 by the end.

- **Run 1 (10:01–10:16): 262 of 270 checks pass.** Six of the eight failures were the verifier,
  not the app: it still parsed the old Disk line ("X free of Y"), which became
  "494 GB, free 12.8 GB · ≈ 3.3 GB more can be purged" in this pre-release. The verifier now
  reads the new line, compares the text's free figure with `freeBytes`, and compares free plus
  purgeable with Finder's figure.
- **Run 2 (10:19–10:34), with the updated verifier: 267 of 270 checks pass.** The full table
  is below.

| Failing check | Run 1 | Run 2 | Reproduces |
|---|---|---|---|
| `cpu.performanceFrequencyHz` (load): 3,825 MHz against 3,590 MHz from the busy children's cycle counters, +6.6% against ±5% | 0/30 | 0/30 | **yes** |
| `history: load child core-seconds` (load): 33.6 s recorded against 39.9 s from `proc_pid_rusage`, −16% against ±10% | 4/8 | 4/8 | **yes** |
| `memory.swapGrowthBytesPerSecond` (load): median 0, worst round +3.7 MB/s against ±2.1 MB/s | pass | 26/30 | no (once, one round short) |
| `text: disk.free`, `text: disk.total`, `presentation: disk free/total` (idle and load, 6 checks) | fail | pass | no: verifier parser, fixed |

The two that reproduce are open: the performance-cluster frequency reads about 6.6% above the
cycles the load's own threads ran (the cluster's residency-weighted figure includes idle
states the threads never see, or the counter window differs), and the history recorder keeps
about 84% of a busy child's CPU time over the load window (the child's last interval before it
exits is probably not recorded).

<details><summary>Run 2, every check</summary>

| Number | Reference | Phase | Sightglass (median) | Reference (median) | Difference, median | Difference, worst | Tolerance | Rounds in tolerance | Result |
|---|---|---|---|---|---|---|---|---|---|
| `presentation: disk free + purgeable, numbers shown in GB` | Finder: decimal GB of volumeAvailableCapacityForImportantUsage | presentation | 16 | 15.940 | +0.060 | +0.060 | ±0.5 GB | 1/1 | pass |
| `presentation: disk total, number shown in GB` | Finder: decimal GB of volumeTotalCapacity | presentation | 494 | 494.385 | −0.385 | −0.385 | ±0.5 GB | 1/1 | pass |
| `presentation: memory total, number shown in GB` | Activity Monitor: binary GB of hw.memsize | presentation | 18 | 18 | 0 | 0 | ±0.05 GB | 1/1 | pass |
| `presentation: 0.03 W prints as` | a non-zero measured value is not shown as zero | presentation | 0.03 | 0.03 | — | — | exact | 1/1 | pass |
| `presentation: 300 B/s prints as` | a non-zero measured value is not shown as zero | presentation | 0.3 KB/s | 0.3 KB/s | — | — | exact | 1/1 | pass |
| `presentation: Other row = measured 0.5 + unavailable` | a partial sum is estimated or unavailable | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: CPU total with one core reset` | total over 3 of 4 cores is estimated | presentation | estimated | estimated | — | — | exact | 1/1 | pass |
| `presentation: JSON timestamp resolution` | fractional seconds present | presentation | sub-second | sub-second | — | — | exact | 1/1 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | idle | 23 | 23 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | idle | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | idle | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | idle | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | idle | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | idle | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | idle | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | idle | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | idle | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | idle | 1795852664.4 s | 1795852664.4 s | 0.0 s | 0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | idle | 168711.8 s | 168712.2 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | idle | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | idle | 212 | 212 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | idle | 14.91 pp | 14.91 pp | 0.00 pp | +0.05 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | idle | 6.20 pp | 6.23 pp | 0.00 pp | +0.06 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | idle | 8.49 pp | 8.53 pp | 0.00 pp | +0.02 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | idle | 85.09 pp | 85.09 pp | 0.00 pp | −0.05 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | idle | 10.24 pp | 10.20 pp | 0.00 pp | +0.51 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | idle | 13.26 pp | 13.28 pp | 0.00 pp | −0.06 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | idle | 15.02 pp | 14.99 pp | 0.00 pp | 0.00 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | idle | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | idle | 14.91 pp | 11.40 pp | +3.31 pp | −8.01 pp | ±5.00 pp | 25/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | idle | 6.20 pp | 5.77 pp | +1.60 pp | −9.06 pp | ±5.00 pp | 29/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | idle | 8.49 pp | 5.65 pp | +2.85 pp | +4.19 pp | ±5.00 pp | 30/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | idle | 3.245 | 3.245 | +0.002 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | idle | 4.691 | 4.690 | +0.002 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | idle | 5.235 | 5.240 | −0.003 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | idle | 14421.2 MiB | 14406.6 MiB | +13.9 MiB | +22.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | idle | 6440.4 MiB | 6430.1 MiB | +13.9 MiB | +22.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | idle | 3563.7 MiB | 3563.0 MiB | +0.4 MiB | +0.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | idle | 4362.2 MiB | 4362.2 MiB | 0.0 MiB | −1.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | idle | 3225.2 MiB | 3224.7 MiB | 0.0 MiB | +24.6 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | idle | 166.0 MiB | 181.1 MiB | −13.5 MiB | −23.1 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | idle | 9442.2 MiB | 9442.1 MiB | 0.0 MiB | −5.6 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | idle | 78.24 pp | 78.16 pp | +0.08 pp | +0.12 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | idle | 6659.5 MiB | 6659.5 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | idle | 8192.0 MiB | 8192.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | idle | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | idle | 18.332 | 54.799 | −27.046 | −335.234 | ±(50% + 50/s) | 28/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | −2.004 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | idle | 0 | 0 | 0 | +2.184 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.0 KB/s | 0.1 KB/s | −0.1 KB/s | −0.8 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.0 KB/s | 0.1 KB/s | −0.1 KB/s | −0.8 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 1.2 KB/s | 1.7 KB/s | +0.4 KB/s | +6.4 KB/s | ±max(15%, 4 KB/s) | 29/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 0.9 KB/s | 1.1 KB/s | +0.2 KB/s | −4.2 KB/s | ±max(15%, 4 KB/s) | 29/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 1.2 KB/s | 1.7 KB/s | +0.4 KB/s | +6.4 KB/s | ±max(15%, 4 KB/s) | 29/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 0.9 KB/s | 1.1 KB/s | +0.2 KB/s | −4.2 KB/s | ±max(15%, 4 KB/s) | 29/30 | info |
| `network.primaryName` | route -n get default | idle | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | idle | 192.168.50.1 | 192.168.50.1 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | idle | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | idle | false | false | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.2 KB/s | 1.2 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.9 KB/s | 1.0 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 1.2 KB/s | 1.2 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | idle | 0.9 KB/s | 1.0 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 1757.1 KB/s | 1769.5 KB/s | +0.0 KB/s | +0.1 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | idle | 283.4 KB/s | 283.4 KB/s | +0.0 KB/s | +0.2 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | idle | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | idle | 15203.5 MiB | 15203.6 MiB | +0.0 MiB | −10.8 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | idle | 12072.1 MiB | 12072.1 MiB | 0.0 MiB | +0.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | idle | 3131.5 MiB | 3131.5 MiB | 0.0 MiB | −9.8 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | idle | 2108.9 KB/s | 2065.7 KB/s | −684.8 KB/s | +10919.9 KB/s | ±max(25%, 1 MB/s) | 22/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 1757.1 KB/s | 1935.0 KB/s | −813.8 KB/s | −6157.9 KB/s | ±max(25%, 1 MB/s) | 18/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 283.4 KB/s | 428.0 KB/s | +119.2 KB/s | +8080.6 KB/s | ±max(25%, 1 MB/s) | 26/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | idle | 0.00 pp | 0.00 pp | 0.00 pp | −13.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | idle | 716.9 MiB | 716.9 MiB | 0.0 MiB | −150.3 MiB | ±max(10%, 32 MiB) | 27/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | idle | 0.00 pp | 0.00 pp | 0.00 pp | +10.00 pp | ±1 pp outside range | 29/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | idle | 0.00 pp | 1.41 pp | −1.41 pp | +8.30 pp | ±5 pp | 29/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | idle | 716.9 MiB | 716.9 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | idle | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | idle | 68.00 W | 68.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | idle | 212 | 212 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | idle | 6.86 W | 7.22 W | +2.04 W | +4.84 W | ±max(35%, 1.5 W) | 21/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | idle | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | idle | 55.2 °C | 53.5 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | idle | 74.5 °C | 55.2 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | idle | 45.0 °C | 45.0 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | idle | 47.7 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | idle | 0.0 rpm | 0.0 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | idle | 15 | 15 | 0 | −1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | idle | 78 | 78 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | idle | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | idle | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | idle | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | idle | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | idle | 212 | 212 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | idle | 68.0 | 68.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | idle | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | idle | 14438.4 MiB | 14421.2 MiB | +23.7 MiB | +51.1 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | idle | 6656.0 MiB | 6659.5 MiB | −3.5 MiB | −3.5 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | idle | 12111.7 MiB | 12072.1 MiB | +39.5 MiB | +44.3 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | idle | 10.00 pp | 10.00 pp | 0.00 pp | −10.00 pp | ±15 pp outside range | 30/30 | info |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | idle | 4.66 % of one core | 4.23 % of one core | +0.25 % of one core | +17.73 % of one core | ±2 points (PRD §9) | 244/264 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | idle | 1107.1 MiB | 1107.0 MiB | +0.3 MiB | −0.5 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | idle | 4107.3 MiB | 4096.0 MiB | +11.3 MiB | +11.3 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | idle | 132.08 % of one core | 132.01 % of one core | +0.21 % of one core | +0.95 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | idle | 45.74 pp | 45.77 pp | −0.07 pp | −0.37 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | idle | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | idle | 94.60 % of one core | 132.01 % of one core | −37.15 % of one core | −52.78 % of one core | ±(15% + 10 points) | 3/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | idle | 24.41 % of one core | 132.01 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | idle | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | idle | 0.906 | 1 | −0.094 | −0.256 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | idle | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | idle | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | ±0.00 % of one core | 612/612 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | idle | 24.0 MiB | 24.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 612/612 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | idle | 0.00 W | 0.00 W | 0.00 W | +0.00 W | ±0.00 W | 612/612 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | idle | 1 | 1 | 0 | 0 | ±0 | 612/612 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | idle | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | load | 24 | 24 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: addresses of each listener` | lsof -nP -iTCP -sTCP:LISTEN, same (pid, port) | load | 0 | 0 | 0 | 0 | none differ | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | load | 0 | 0 | 0 | 0 | no repeats | 1/1 | pass |
| `ports: load child on 127.0.0.1 and ::1, same port` | lsof: one process, one port | load | 1 | 1 | 0 | 0 | 1 row | 1/1 | pass |
| `owners: apps shown that are not running` | ps: the app's own executable is running | load | 0 | 0 | 0 | 0 | none, or labelled as extensions | 1/1 | pass |
| `machine.modelIdentifier` | sysctl hw.model | load | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | load | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | load | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | load | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | load | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | load | 1795852664.4 s | 1795852664.4 s | 0.0 s | 0.0 s | ±1 ms | 1/1 | pass |
| `uptime (timestamp − bootTime)` | now − kern.boottime | load | 169113.9 s | 169114.2 s | −0.3 s | −0.3 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | load | 93.00 pp | 93.00 pp | 0.00 pp | 0.00 pp | ±1.00 pp | 1/1 | pass |
| `battery.cycleCount` | system_profiler Cycle Count | load | 212 | 212 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | load | 62.00 pp | 62.03 pp | 0.00 pp | −0.04 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | load | 52.02 pp | 51.98 pp | 0.00 pp | +0.11 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | load | 10.10 pp | 10.03 pp | 0.00 pp | −0.02 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | load | 38.00 pp | 37.97 pp | 0.00 pp | +0.04 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | load | 73.23 pp | 73.22 pp | 0.00 pp | −0.77 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | load | 36.84 pp | 36.94 pp | 0.00 pp | −0.06 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | load | 91.47 pp | 91.56 pp | 0.00 pp | −0.10 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | load | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | load | 62.00 pp | 57.53 pp | +4.35 pp | +13.83 pp | ±5.00 pp | 18/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | load | 52.02 pp | 52.19 pp | −0.90 pp | +5.59 pp | ±5.00 pp | 29/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | load | 10.10 pp | 5.73 pp | +4.06 pp | +8.24 pp | ±5.00 pp | 24/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | load | 7.296 | 7.245 | +0.002 | +0.004 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | load | 6.298 | 6.300 | +0.002 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | load | 5.514 | 5.515 | +0.002 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | load | 14580.1 MiB | 14567.0 MiB | +0.8 MiB | +41.7 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | load | 5670.2 MiB | 5657.3 MiB | 0.0 MiB | +25.4 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | load | 3567.9 MiB | 3567.1 MiB | +0.3 MiB | +52.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | load | 5282.6 MiB | 5283.6 MiB | +0.2 MiB | +8.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | load | 3134.2 MiB | 3134.5 MiB | 0.0 MiB | +36.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | load | 105.7 MiB | 121.7 MiB | +0.1 MiB | −33.1 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | load | 11200.4 MiB | 11204.1 MiB | +0.6 MiB | −9.7 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | load | 79.10 pp | 79.03 pp | +0.00 pp | +0.23 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | load | 6611.5 MiB | 6611.5 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | load | 8192.0 MiB | 8192.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | +3702.9 KB/s | ±2097.2 KB/s | 26/30 | **FAIL** |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | load | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | load | 36.246 | 176.937 | −49.426 | +2055.762 | ±(50% + 50/s) | 22/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | load | 0 | 0 | 0 | +2.870 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | load | 0 | 0 | 0 | −77.691 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | load | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 660/660 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 46394.0 KB/s | 46359.7 KB/s | +638.7 KB/s | +2821.1 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 46394.0 KB/s | 46359.7 KB/s | +638.7 KB/s | +2821.1 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 2.4 KB/s | 2.2 KB/s | +0.7 KB/s | −52.6 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 1.9 KB/s | 2.5 KB/s | +1.1 KB/s | +1804.5 KB/s | ±max(15%, 4 KB/s) | 25/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 2.4 KB/s | 2.2 KB/s | +0.7 KB/s | −52.6 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 1.9 KB/s | 2.5 KB/s | +1.1 KB/s | +1804.5 KB/s | ±max(15%, 4 KB/s) | 25/30 | info |
| `network.primaryName` | route -n get default | load | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | load | 192.168.50.1 | 192.168.50.1 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | load | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | load | false | false | — | — | exact | 30/30 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 46394.0 KB/s | 46896.6 KB/s | 0.0 KB/s | +0.4 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 46394.0 KB/s | 46896.6 KB/s | 0.0 KB/s | +0.4 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 2.4 KB/s | 2.4 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 1.9 KB/s | 1.9 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 2.4 KB/s | 2.4 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, read every 10 ms, exact bracket over the stated window | load | 1.9 KB/s | 1.9 KB/s | +0.0 KB/s | +0.0 KB/s | ±max(1%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 2645.1 KB/s | 2641.0 KB/s | +0.0 KB/s | +0.1 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, read every 10 ms, exact bracket over the stated window | load | 40486.0 KB/s | 40695.2 KB/s | +0.2 KB/s | +0.4 KB/s | ±max(2%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | load | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | load | 14959.2 MiB | 14972.8 MiB | −24.0 MiB | −54.1 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | load | 11849.2 MiB | 11846.3 MiB | +13.0 MiB | −50.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | load | 3105.8 MiB | 3131.8 MiB | −25.9 MiB | −28.1 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | load | 43073.5 KB/s | 43300.9 KB/s | +2273.8 KB/s | +31942.2 KB/s | ±max(25%, 1 MB/s) | 29/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 2645.1 KB/s | 4055.5 KB/s | −1641.6 KB/s | +35828.8 KB/s | ±max(25%, 1 MB/s) | 11/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 40486.0 KB/s | 40741.6 KB/s | −1249.0 KB/s | −7927.5 KB/s | ±max(25%, 1 MB/s) | 30/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | load | 0.00 pp | 0.00 pp | 0.00 pp | −13.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | load | 716.9 MiB | 716.9 MiB | 0.0 MiB | −287.4 MiB | ±max(10%, 32 MiB) | 28/30 | info |
| `gpu.utilization (instant at the read)` | same counter every 10 ms, range within ±20 ms of the stated read | load | 0.00 pp | 0.00 pp | 0.00 pp | +6.00 pp | ±1 pp outside range | 29/30 | pass |
| `gpu.utilization (over the stated window)` | mean of the counter read every 10 ms across the window the output states | load | 0.00 pp | 1.26 pp | −1.26 pp | +5.03 pp | ±5 pp | 29/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | load | 716.9 MiB | 716.9 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state (charging or finishing charge) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isCharging` | ioreg AppleSmartBattery IsCharging (read after) | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | load | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | load | 68.00 W | 68.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | load | 212 | 212 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | load | 16.41 W | 14.82 W | +3.25 W | +13.36 W | ±max(35%, 1.5 W) | 23/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | load | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | load | 70.8 °C | 68.8 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | load | 88.2 °C | 70.8 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | load | 56.7 °C | 56.7 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | load | 58.2 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | load | 0.0 rpm | 0.0 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `cpu.performanceFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters) | load | 3825.493 | 3590.093 | +235.161 | +281.606 | ±5% (MHz) | 0/30 | **FAIL** |
| `cpu.efficiencyFrequencyHz` | Δ cycles ÷ Δ time on that core type of this tool's busy children (kernel counters), background-priority child | load | 1850.230 | 1817.366 | −37.302 | +264.577 | ±5% (MHz) | 28/30 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | load | 61.500 | 62 | 0 | −1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | load | 79 | 79 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | load | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | load | 93 | 93 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | load | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | load | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | load | 212 | 212 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | load | 68.0 | 68.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | load | 494 GB | 494 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | load | 14540.8 MiB | 14580.1 MiB | +31.3 MiB | +53.3 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | load | 6604.8 MiB | 6611.5 MiB | −8.5 MiB | −49.9 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | load | 11825.6 MiB | 11849.2 MiB | −23.7 MiB | +45.4 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `gpu.utilization` | same counter, alone, read once before and once after (two instants) | load | 10.00 pp | 10.00 pp | 0.00 pp | −9.00 pp | ±15 pp outside range | 30/30 | info |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | load | 4.65 % of one core | 4.70 % of one core | +0.23 % of one core | −32.60 % of one core | ±2 points (PRD §9) | 449/477 | pass |
| `process cpu (load child)` | proc_pid_rusage of own child every 10 ms, same window | load | 100.22 % of one core | 99.92 % of one core | +0.23 % of one core | +0.55 % of one core | ±2 points outside bracket | 120/120 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | load | 2642.4 MiB | 2651.5 MiB | +0.3 MiB | −18.5 MiB | ±5% (PRD §9) | 60/60 | pass |
| `process footprintBytes (memory child)` | footprint -p (read after) | load | 1026.1 MiB | 1026.0 MiB | +0.1 MiB | +0.1 MiB | ±5% (PRD §9) | 60/60 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | load | 1026.1 MiB | 1024.0 MiB | +2.1 MiB | +2.1 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows + remainder` | host_processor_info busy cores, same window | load | 629.84 % of one core | 629.47 % of one core | +0.32 % of one core | −0.90 % of one core | ±10 points | 30/30 | pass |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | load | 87.82 pp | 87.87 pp | −0.04 pp | +0.13 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | load | present | present | — | — | exact | 30/30 | pass |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | load | 475.40 % of one core | 629.47 % of one core | −157.83 % of one core | −221.49 % of one core | ±(15% + 10 points) | 0/30 | info |
| `presentation: largest owner CPU vs busy cores, same base` | an owner never shows more than the whole Mac | load | 506.01 % of one core | 629.47 % of one core | 0.00 % of one core | 0.00 % of one core | owner ≤ busy cores + 10 points | 30/30 | pass |
| `presentation: owner CPU base stated with the busy total` | cpuConvention, busyCores and coreCount in the JSON | load | stated | stated | — | — | exact | 30/30 | pass |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | load | 0.846 | 1 | −0.154 | −0.245 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | load | 0 | 0 | 0 | 0 | none | 30/30 | pass |
| `owners: cpu of owner holding load children` | Σ proc_pid_rusage of the children (lower bound) | load | 506.01 % of one core | 399.50 % of one core | 0.00 % of one core | 0.00 % of one core | ≥ children − 5 points | 30/30 | pass |
| `owners: energy of owner holding load children` | Σ ri_energy_nj of the children (lower bound) | load | 7.62 W | 7.31 W | 0.00 W | 0.00 W | ≥ children − 10% | 30/30 | pass |
| `attribution.processesOmitted` | every readable process listed when the limit allows | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution: Σ processes cpu = owner cpu (each owner)` | the same window's process rows | load | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | 0.00 % of one core | ±0.00 % of one core | 616/616 | pass |
| `attribution: Σ processes memory = owner memory (each owner)` | the same window's process rows | load | 24.0 MiB | 24.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 616/616 | pass |
| `attribution: Σ processes energy = owner energy (each owner)` | the same window's process rows | load | 0.00 W | 0.00 W | 0.00 W | +0.00 W | ±0.00 W | 616/616 | pass |
| `attribution: process count = owner processCount (each owner)` | the same window's process rows | load | 1 | 1 | 0 | 0 | ±0 | 616/616 | pass |
| `attribution: process rows whose owner is not listed` | every row belongs to one listed owner | load | 0 | 0 | 0 | 0 | ±0 | 10/10 | pass |
| `attribution.processes[].cpu (load child)` | proc_pid_rusage of own child every 10 ms, between the sweeps | load | 100.28 % of one core | 99.96 % of one core | +0.29 % of one core | +0.46 % of one core | ±2 points outside bracket | 40/40 | pass |
| `attribution.processes[].memoryBytes (memory child)` | footprint -p (read after) | load | 1026.1 MiB | 1026.0 MiB | +0.1 MiB | +0.1 MiB | ±5% | 10/10 | pass |
| `net apps: loopback receive rate of the app holding the load child` | lo0 interface counter over the command's span (bracket) | load | 46955.5 KB/s | 46993.9 KB/s | 0.0 KB/s | +602.5 KB/s | 90%–100% of lo0 | 27/30 | pass |
| `history: cpu.total average over a load span` | host_processor_info busy cores, same span | load | 6.496 | 6.523 | −0.040 | −0.067 | ±0.3 cores | 2/2 | pass |
| `history: load child core-seconds` | proc_pid_rusage of the child over the same span | load | 33.6 s | 39.9 s | −6.3 s | −10.6 s | ±max(10%, 0.5 s) | 4/8 | **FAIL** |
| `battery.systemPowerWatts drop when the load children pause` | Σ ri_energy_nj of the children while running (same minute) | load | 10.01 W | 7.39 W | 0.00 W | 0.00 W | drop ≥ 70% of children | 1/1 | pass |
| `thermal.cpuTemperatureCelsius rises under load` | plausibility: load median − idle median ≥ 3 °C (idle is not controlled) | across phases | 15.6 °C | 3.0 °C | 0.0 °C | 0.0 °C | ≥ 3 °C | 1/1 | info |
| `thermal.cpuTemperatureCelsius idle stability` | standard deviation over idle rounds | across phases | 1.0 °C | 0.0 °C | +1.0 °C | +1.0 °C | ≤ 4 °C | 1/1 | pass |
| `battery.systemPowerWatts rise vs load children energy` | Σ ri_energy_nj of load children (per-process counter) | across phases | 9.54 W | 7.31 W | 0.00 W | 0.00 W | rise ≥ 80% of children | 1/1 | info |

</details>

## State at 0.1.0-beta.2 (6ab6552, 2026-11-29)

A full run of `sightglass-verify` (default rounds, 30 idle and 30 load) at the release commit
gives **240 of 243 checks passing**, on my Mac with my usual apps running. All three
failures are in the load phase, each 25 of 30 rounds inside tolerance (the rule needs 27):

- `network.interfaces[lo0].downBytesPerSecond` and `upBytesPerSecond`: loopback at about
  48 MB/s from the load generator; the median difference from the 10 ms reads was 0.2 KB/s,
  the worst round 1.9 MB/s.
- `gpu.utilization`, under the new check that reads the counter alone in adjacent windows
  before and after Sightglass's window (the driver's figure covers the time since any
  process's previous read): median difference 3 points, worst 25 points, against ±15 points outside the range.

Two earlier runs the same evening, before the verifier's last changes reached this commit:
the first reported 51 of 170, because `vitals` and `top` had begun reading the app's recorded
history while the app records (8752000) and the verifier did not pass `--sample` (fixed in
0d3db90); the second, with `--sample` and the old GPU check, gave 242 of 243 (the failure was
CPU temperature stability over the idle rounds, 7.4 °C against a limit of 4 °C).

## State on `main` (163c69e, 2026-11-29)

A full run of `sightglass-verify` (30 idle and 30 load rounds) on a quiet Mac gives **242 of
243 checks passing**. The one failure is `gpu.utilization` against the same driver counter
read every 10 ms, 26 of 30 rounds inside tolerance (the rule needs 27): the driver's figure
is an instant value that can jump between two reads a few milliseconds apart, and the
output now states the exact read time. Every defect in section 3 below was fixed in M2
(see `docs/ARCHITECTURE.md`, "Definitions of every number") except part 2 of D8: listeners of
other users' processes are still not listed (the tool still says they need elevated access,
while `netstat` run from Terminal shows them). "Status on 2026-11-30" below rechecks this and adds new findings; the sections after it are the
audit as it was done, at `07a46eb` and `112fc73`.

## The three failures of the full run at 461aede (resolved 2026-11-30)

| Check | Who was wrong | Cause | Proof |
|---|---|---|---|
| `cpu.performanceFrequencyHz` under load | **The app** | IOReport has two channels per cluster, `PCPU`/`ECPU` and `PCPM`/`ECPM`; the source summed both. `PCPU` stays in its top state (4,056 MHz) whatever the load; only `PCPM` follows the clock the cores run at. The figure was their mean, +6.7% | Under 1, 3, 4 and 5 busy P cores the kernel's cycle counters of the busy processes read 3,575–3,576 MHz, `PCPM` 3,576, `PCPU` 4,056. The source now uses the `…CPM` channels (`ClusterFrequencyCalculator.residency`); a fixture test with the real states gives 3,576 and 2,640 MHz. After the fix the command reported 3,576 MHz in four of four rounds against 3,576 from the counters |
| `history: load child core-seconds` | **The app** | Two causes. (1) Every copy of the app with its own bundle identifier (release, development and measurement builds) passes its own single-instance lock and records into the same database: during the check, three copies were recording, and 5-second buckets held 8–11 samples covering 30–56 s of windows, so a 40-second range showed 53.9 core-seconds for a process that used 39.7 (`ps`). (2) A sample's whole window was put in the bucket of its end, so a range that is not a whole number of sweeps was charged for up to one sweep before its start | (1) The database's own process list shows `SightglassApp` and `SightglassPerf` running beside the owner's copy in exactly the minutes where buckets hold several samples; with one recorder, buckets hold one sample of about 10 s. Fixed with a lock per database file (`RecorderLock`, taken before recording; a second copy only reads); test `aSecondRecorderOfTheSameDatabaseIsRefused`, and `twoRecordersOfOneDatabaseDoubleTheUsage` keeps the cause as a fixture. (2) The recorder cuts samples at bucket boundaries (`UsageSample.split`); tests show 45 core-seconds in a 45-second range at one core (50 before), exact conservation, memory kept whole. The verifier's span is now whole buckets |
| `memory.swapGrowthBytesPerSecond` (once) | **The check** | Its reference was the change in `vm.swapusage` over the whole command (about 1.5 s) while Sightglass's figure covers its stated 1-second window; swap moves in bursts | The reference is now `vm.swapusage` read every 10 ms, bracketed by the reads around each edge of the stated window (unit tests `LevelChangeBracket`); the longer-window rate stays as an info row |

Background per-app network recording (off by default since pull request 79) is not used by any check: `net apps` samples in the command itself.

## Status on 2026-11-30 (`df6fc92`): defects, newer numbers, the three load failures

Checked with short smoke rounds only (1 idle and 1 load round), on a Mac saturated by other
builds (load average 37, 10 of 11 cores busy), so every figure below is a pass or fail of one
round, not a measured accuracy. The quiet 30 + 30 run that gives the numbers is still owed.

### The defects of section 3 on `df6fc92`

| Defect | Status | Evidence in the smoke rounds |
|---|---|---|
| D1 owners do not add up | Fixed | `top --json` has `remainder`, `busyCores`, `coreCount` and `cpuConvention`; rows + remainder = busy cores |
| D2 VPN read from traffic | **Not re-tested** | No tunnel was up during the smoke (`scutil --nwi` listed none), so both sides read `false` |
| D3 disk units | Fixed | 494 GB total and 31.2 GB free, as Finder |
| D4 non-zero shown as zero | Fixed in `Format` | 0.03 W prints "0.03", 300 B/s prints "0.3 KB/s"; no owner printed 0.0 W |
| D5 battery health | Fixed | 93%, as `system_profiler` |
| D6 apps not running | Fixed | 0 such owners |
| D7 memory free | Fixed | 96.6 MiB against 96.2 MiB from `vm_stat` |
| D8 part 1, one row per address | Fixed | Rows carry `addresses`; the new check compares each row's addresses with `lsof` (0 differ) |
| D8 part 2, other users' listeners | Fixed when the helper is installed | The helper (protocol 2) lists other accounts' and root's listening sockets with their owners; without it they are still not visible to an app, and the tool says so. Unit-tested; not checked against an installed helper |
| Other accounts' network bytes | Counted when the helper is installed | The helper (protocol 3) runs the network statistics source as root and answers per-process byte counters for processes this account cannot read; the app charges them to their owners, so the remainder shrinks by that much. Unit-tested; not checked against an installed helper |
| D9 partial sums | Fixed | Both deterministic checks report `estimated` |
| D13 JSON dates | Fixed | Sub-second; `bootTime` within 1 ms of `kern.boottime` |
| D10–D12, D14 | Not re-checked | Code reading needed; not done in this pass |

### New findings

- **G1. The GPU utilisation figure is one instant labelled as a 1.5-second window (app).** The driver's
  `Device Utilization %` changes about every 12 ms on its own (median of 60 changes in 2 s, read every
  1 ms); reading it does not restart it, since 1 ms reads would otherwise jump on every read, and they
  change only 9 times in 100 reads 2 ms apart. Sightglass reads it once and states the GPU window as the
  whole vitals window (`windows.gpu`). Measured against the counter at the read instant it agrees (new
  check `gpu.utilization (instant at the read)`). It is expected to differ from the counter's average
  over the stated window under a changing GPU load (new check `gpu.utilization (over the stated window)`).
  This explains the failing quiet-run check: that check assumed a read restarts the driver's window, and
  compared Sightglass's instant with two other instants. **Fix (app):** average the counter over the
  window (read it at 10–20 Hz while a GPU view is open, or use a cumulative GPU active-residency
  counter from IOReport), or state the GPU figure's window as the read instant.
- **G2. Loopback rate under load (check).** The 10 ms reference was interpolated linearly, while the load
  generator sends in 50 ms bursts and the reference thread is late under load; a burst at a window edge
  landed on the wrong side, which is the 1.9 MB/s worst case at 48 MB/s. The reference for every counter
  that only grows (interface bytes, disk bytes) is now the exact bracket between the reads on either
  side of each stated edge, with no interpolation; the tolerance was tightened from 2% to 1%. In the
  smoke, loopback at 18.4 MB/s fell inside the bracket. Sightglass's own figure was not at fault.
- **G3. `battery.isCharging` (check).** No record of the two failing rows exists in the repository or the
  session notes, and the battery was full ("charged") during this pass, so the failure was not
  reproduced. The check took only pmset's word "charging" as charging; macOS also reports
  `IsCharging = true` during "finishing charge", the slow top-up near full, which is the likely cause.
  The check now accepts both words, adds the gauge's own `IsCharging` (read at the same moment) as a
  second reference, and keeps pmset's words in the note of every row, so a future failure names the state.
- **G4. P-cluster frequency (suspected, app).** In both smoke rounds Sightglass reported 3,816–3,834 MHz
  for the performance cluster where the kernel's cycle counters of the busy load children gave
  3,562–3,576 MHz (+7%); the efficiency cluster agreed (1,901 against 1,832 MHz, within 5%). One cause
  that would fit is an off-by-one between the residency bins and the DVFS table
  (`ClusterFrequencyCalculator.averageActiveHz` takes the last `table.count` bins as the active states).
  Two rounds on a saturated Mac are not enough; the quiet run decides.
- **G5. `sightglass history --from/--to` rejects the fractional seconds its own JSON prints**
  ("--from takes an ISO 8601 time such as 2027-01-15T08:00:00Z, got 2026-11-29T22:29:27.831Z"). A
  usability defect only; the verifier passes whole seconds.

### Checks added in this pass

| Number | Reference |
|---|---|
| `cpu.performanceFrequencyHz`, `cpu.efficiencyFrequencyHz` | Δ cycles ÷ Δ time per core type (`ri_pcycles`, `ri_user_ptime`, …) of the tool's busy children, one of them at background priority so it runs on the efficiency cores; load phase only |
| `Attribution.processes` | The engine's own aggregator with every process listed: per owner, Σ processes CPU, memory, energy and count equal the owner; no process row without a listed owner; load children's rows against their own counters between the sweeps; the memory child against `footprint` |
| Per-app network | `sightglass net apps --scope loopback`: the app holding the loopback child carries 90–100% of the `lo0` counter over the same span |
| Recorded history | `sightglass history` over a 40 s span inside the load: system CPU average against busy cores from `host_processor_info`, and each load child's core-seconds against its own counters |
| Listening ports | Each row's address list against `lsof` for the same (pid, port) |
| GPU | The counter at the stated read instant; the counter's mean over the stated window |
| Battery | `isCharging` against pmset's words (charging or finishing charge) and the gauge's flag |
| Disk free and purgeable | Unchanged checks against `df` and Foundation; purgeable is now cached for five minutes in the app, which the command-line run (always fresh) cannot show |

### What remains unverifiable on this Mac without privileges or other hardware

Temperatures, fan speeds and system power (no unprivileged reference; `powermetrics` needs `sudo`);
per-process energy as watts (only relative); the GPU figure beyond the driver's own counter; other users'
sockets from inside the verifier (its children see none in `netstat`); sleep and wake; battery discharge;
memory pressure "critical" and thermal states above nominal; chips other than M3 Pro.

## Method

### Who did this and what was audited

This audit was done separately from the people who write Sightglass. It audits `origin/main` at `07a46eb` (2026-11-28, "Add accuracy and overhead scripts, per-process CLI output, screenshots"). It does not audit the menu bar app's live behaviour on screen; it audits the engine and the `sightglass` command-line tool by measurement, and the app's formatters by reading the code. No product code was changed.

Machine: MacBook Pro `Mac15,6`, Apple M3 Pro (6 efficiency cores `cpu0`–`cpu5`, 5 performance cores `cpu6`–`cpu10`), 18 GB, macOS 27.2.1 (26B131), on AC power with a full battery, a packet-tunnel VPN up (`utun7`, routes for nearly all of IPv4), Docker Desktop running, and other sessions building software on the same Mac. "Idle" below means the Mac as it was, not a quiet Mac.

### Part 1: the product's own tests, run separately

A fresh clone of `origin/main` in a temporary folder: `swift build`, `swift test`, and `swift test --enable-code-coverage` with `xcrun llvm-cov report` over both test bundles, ignoring `.build/` and `Tests/`. This was repeated on the newest `origin/main` before the pull request was opened.

### Part 2: `sightglass-verify`

`Verification/` is a separate Swift package that depends on the root package by path (so the product's `Package.swift` is untouched). The tool runs the release `sightglass` binary with `--json`, and in the same seconds reads the reference for each number. One round is:

1. **Vitals.** `vm_stat`, `sysctl`, `netstat -ib`, `ioreg IOBlockStorageDriver` and `df -k` are read just before. Then `sightglass vitals --sample --json --interval 1`, `sightglass vitals --sample --interval 1` (text), `top -l 2 -s 1` and `iostat -w 1 -c 2` start together. As soon as the JSON command exits, the same tools are read again, followed by `ioreg` (GPU, battery), `pmset`, `route`, `scutil` and `netstat -rn`.
2. **Per process.** `ps -A -o pid,time,rss`, then `sightglass top --sample --processes --json --interval 2`, then `ps` again, `footprint -p` for the three largest processes (and the memory load child), and `vmmap --summary` once per phase.
3. **Per owner.** `sightglass top --sample --json --interval 2` beside `top -l 2 -s 2 -stats pid,cpu,power`.

Throughout, a thread in the tool reads `host_processor_info` every 10 ms and keeps the readings with their wall-clock time, so the CPU reference can be interpolated to the edges of Sightglass's window.

**Placing Sightglass's window.** Its JSON `timestamp` has whole seconds (D13), so it cannot place the window. What is known for each round is when the command started and when it exited, and that the window (the interval plus the first sample's own duration, taken as 30 ms) lies inside that span; on an idle Mac the span is 110–130 ms longer than the interval, under load more. Every same-window reference is therefore computed at five placements spread across that span and the comparison is against the **bracket** of the five: a Sightglass value inside it has a difference of 0. The middle placement is reported as "the" reference value. Alongside the CPU ticks, the tool reads the same counters Sightglass reads (interface MIB, `IOBlockStorageDriver`, `IOAccelerator`, its own load children's rusage) every 10 ms with its own code, so rates are compared over the same window; these check Sightglass's window and arithmetic, and the independent tools (`netstat`, `iostat`, `ioreg`, `ps`) are shown beside them.

**Brackets.** Values that move slowly (memory composition, swap, load average, interface totals, free disk space) are compared with a bracket: the reference read before and after the command. A value inside the bracket has a difference of 0; outside it, the distance to the nearer edge.

**Rates from other tools.** `netstat -ib`, `ioreg` and `ps` deltas cover a longer window than Sightglass's (they bracket the whole command), so they agree only when the rate is steady. The load the tool makes is paced in 50 ms slices so that it is.

**Load.** 30 rounds idle, then 30 rounds while the tool's own children run: 4 busy processes, 512 MiB of random (incompressible) memory held resident, 40 MiB/s of uncached writes to files in a temporary folder, and 50 MiB/s over a loopback TCP connection. Everything was stopped and the folder deleted at the end; the tool checks that.

**Pass rule.** A check passes when at least 90% of its rounds are inside the tolerance and the median difference is too. Rows whose reference covers a different window (`top`'s own samples, `iostat`, deltas of `netstat`/`ioreg`/`vm_stat` read before and after the command, the battery gauge's 60-second power average, the uncontrolled idle-versus-load temperature) are marked **info**: they are shown for context and never decide pass or fail. Each table row gives the median of the Sightglass values, the median of the reference values, the median and worst difference, the tolerance, and how many rounds were inside it.

**Tolerances**, and why:

| Kind of number | Tolerance | Reason |
|---|---|---|
| CPU against ticks interpolated to the same window | ±2 points (total, user, system), ±5 points (each core), ±3 points (clusters), outside the placement bracket | One core's ticks are 1/100 s |
| Rates against the same counters read every 10 ms | ±max(2%, 200 B/s) network, ±max(5%, 50 KB/s) disk, outside the placement bracket | Counter granularity between 10 ms reads |
| CPU against `top` (info) | ±5 points | `top` measures its own window |
| Per-process CPU, footprint | ±2 points, ±5% | PRD §9 |
| Memory composition | ±64 MiB outside the before/after bracket | Memory moves between reads; `vm_stat` counts 16 KiB pages exactly |
| Swap, load average | ±1 MiB, ±0.01 outside the bracket | `sysctl` prints 0.01 MiB and two decimals |
| Interface totals | inside the bracket, no slack | Counters only grow |
| Rates from deltas of other tools (info) | ±max(15%, 4 KB/s) network; ±max(25%, 1 MB/s) disk | Longer reference window |
| Counts, versions, identifiers | exact | |
| Battery health | ±1 point | System Settings prints whole percent |
| Text against JSON | 0 for fixed values; ±1–5 printed points or ±80–160 MiB for moving ones | Two processes sampled the same seconds a few ms apart |

### Part 3: definitions and presentation

Every figure was traced from source to display in the engine (`Sources/SightglassEngine`), the CLI (`Sources/SightglassCLI`) and the app (`Sources/SightglassApp`). The app was read, not run: the text and units it would show were derived from its formatters and checked against the CLI's. A separate reviewer (a sub-agent with no access to the measurements) read the app's formatters; each of its findings used here was then checked against the code by hand.


## 1. The product's own tests, from a clean clone

### `07a46eb` (the commit audited)

Fresh `git clone` of `origin/main` into a temporary folder, Swift 6.4.2 (`swiftlang-6.4.2.1.9`), target `arm64-apple-macosx27.2.0`.

| Step | Result |
|---|---|
| `swift build` | Exit 0, 13.1 s wall. **1 warning**: `Sources/SightglassApp/Panel/PanelParts.swift:235:25: '+' was deprecated in macOS 26.0: Use string interpolation on Text instead` |
| `swift test` | Exit 0 on the first attempt (the `TestingMacros` plugin flake that `scripts/test.sh` retries did not occur). **91 tests, all pass**: 81 in 18 suites (`SightglassEngineTests`), 10 in 4 suites (`SightglassCLITests`). No failures, no skips, no issues recorded |
| `swift test --enable-code-coverage` | Exit 0, same 91 tests |

Line coverage from `xcrun llvm-cov report` over both test bundles (`.build/` and `Tests/` excluded). The app target has no tests and is not in these figures.

| File | Lines | Missed | Cover |
|---|---:|---:|---:|
| `CSightglassPrivate/include/SightglassPrivate.h` | 1 | 1 | 0.00% |
| `SightglassCLI/Arguments.swift` | 69 | 1 | 98.55% |
| `SightglassCLI/Command.swift` | 264 | 264 | 0.00% |
| `SightglassCLI/TextTable.swift` | 75 | 5 | 93.33% |
| `SightglassEngine/Attribution/OwnerAggregator.swift` | 228 | 19 | 91.67% |
| `SightglassEngine/Attribution/OwnerClassifier.swift` | 275 | 12 | 95.64% |
| `SightglassEngine/Attribution/StableRanking.swift` | 29 | 0 | 100.00% |
| `SightglassEngine/Attribution/TopN.swift` | 37 | 0 | 100.00% |
| `SightglassEngine/Attribution/WorktreeResolver.swift` | 104 | 23 | 77.88% |
| `SightglassEngine/Core/CounterRate.swift` | 11 | 0 | 100.00% |
| `SightglassEngine/Core/Format.swift` | 49 | 13 | 73.47% |
| `SightglassEngine/Core/MonotonicClock.swift` | 17 | 0 | 100.00% |
| `SightglassEngine/Core/Reading.swift` | 53 | 6 | 88.68% |
| `SightglassEngine/Core/RingBuffer.swift` | 33 | 6 | 81.82% |
| `SightglassEngine/Engine/Sampler.swift` | 300 | 46 | 84.67% |
| `SightglassEngine/Engine/SamplingPlan.swift` | 37 | 0 | 100.00% |
| `SightglassEngine/Model/Owners.swift` | 47 | 33 | 29.79% |
| `SightglassEngine/Model/Snapshot.swift` | 32 | 4 | 87.50% |
| `SightglassEngine/Model/Vitals.swift` | 77 | 24 | 68.83% |
| `SightglassEngine/Samplers/Calculators.swift` | 164 | 3 | 98.17% |
| `SightglassEngine/Samplers/Ports.swift` | 95 | 4 | 95.79% |
| `SightglassEngine/Samplers/Processes.swift` | 18 | 0 | 100.00% |
| `SightglassEngine/Samplers/Sources.swift` | 23 | 2 | 91.30% |
| `SightglassEngine/Samplers/System/SMCReader.swift` | 134 | 134 | 0.00% |
| `SightglassEngine/Samplers/System/Support.swift` | 41 | 10 | 75.61% |
| `SightglassEngine/Samplers/System/SystemBatterySource.swift` | 91 | 91 | 0.00% |
| `SightglassEngine/Samplers/System/SystemCPUSource.swift` | 60 | 7 | 88.33% |
| `SightglassEngine/Samplers/System/SystemDiskSource.swift` | 59 | 59 | 0.00% |
| `SightglassEngine/Samplers/System/SystemGPUSource.swift` | 26 | 26 | 0.00% |
| `SightglassEngine/Samplers/System/SystemMachineInfo.swift` | 46 | 11 | 76.09% |
| `SightglassEngine/Samplers/System/SystemMemorySource.swift` | 47 | 4 | 91.49% |
| `SightglassEngine/Samplers/System/SystemNetworkSource.swift` | 105 | 8 | 92.38% |
| `SightglassEngine/Samplers/System/SystemProcessSource.swift` | 245 | 5 | 97.96% |
| `SightglassEngine/Samplers/System/SystemThermalSource.swift` | 149 | 149 | 0.00% |
| **Total** | 3041 | 970 | **68.10%** |

### Behaviours with no test at all

- **Every system source except CPU, memory, network, processes and ports**: `SystemBatterySource`, `SystemDiskSource` (space and I/O), `SystemGPUSource`, `SystemThermalSource` and `SMCReader` are at 0%. Nothing checks charge, health, cycles, adapter, system power, temperatures, fans, disk space, purgeable space, disk rates or GPU figures, even for plausibility.
- **The command-line output**: `Command.swift` is at 0%. `VitalsText`, `TopText`, the `ports` and `top --processes` tables, and the JSON shapes they print are untested.
- **The VPN indicator** (`NetworkVitals.tunnelActive`): no test.
- **Battery health** (`healthFraction`): no test.
- **Any comparison with an outside reference.** No test compares a number with `top`, `vm_stat`, `netstat`, `df`, `pmset` or `ioreg`. PRD §9 asks for "recorded fixtures per chip family"; none exist. `scripts/accuracy-check.sh` compares per-process CPU and memory with `top` by hand and is not part of `swift test`.
- **Formatting of small values**: no test of `Format.watts`, and none that a measured non-zero value never prints as zero.
- **Counter wrap and reset** at the source level (32-bit CPU ticks): only the calculators' "went backwards" branch is tested, with synthetic numbers.
- **The app's formatters** (status bar, panels, window): the app target has no tests.
- **`Owners.swift`** presentation helpers (`kindDescription`, `mark`): 30% covered.

### Newest `origin/main`

### Sanitizers and coverage on `112fc73`

Added at the request of the supervising session once Xcode 27.2 was installed (`xcodebuild -version`: Xcode 27.2, build 27B52).

| Step | Result |
|---|---|
| `swift build` | Exit 0 in 22 s, **0 warnings** (the `PanelParts.swift` deprecation is gone) |
| `swift test` | Exit 0. **101 tests, all pass**: 81 in 18 suites (engine), 10 in 4 suites (CLI), 10 in 2 suites (`SightglassUITests`: `MenuBarItemTests`, `GlyphLevelTests`, new since `07a46eb`) |
| `swift test --sanitize=thread` | Exit 0, 101 tests pass, **no ThreadSanitizer report**. A separate `--sanitize=thread --filter SamplerTests` build was checked with `otool -L`: the test bundle links `libclang_rt.tsan_osx_dynamic`, so the instrumentation was in place |
| `swift test --sanitize=address` | Exit 0, 101 tests pass, **no AddressSanitizer report**; the bundle links `libclang_rt.asan_osx_dynamic` |
| `swift test --enable-code-coverage` + Xcode's `llvm-cov` (`/Applications/Xcode.app/…/XcodeDefault.xctoolchain/usr/bin/llvm-cov`) | Engine and CLI: 3,174 lines, 67.99% covered; engine alone 73.06%. With the new `SightglassUITests` bundle added: 8,920 lines, **28.20%**; the `SightglassUI` library itself 6.21% (menu bar item renderer 80.9%, metrics 96.8%, content builder 57.0%; every panel and window view 0%) |

No sanitizer finding means none in the code the tests run. The tests do not run the app, the panels, or `SMCReader`, the battery, disk, GPU or thermal sources (0% coverage), so those were not exercised under either sanitizer.

Line coverage per file at `112fc73` (engine and CLI bundles):

| File | Lines | Missed | Cover |
|---|---:|---:|---:|
| `CSightglassPrivate/include/SightglassPrivate.h` | 1 | 1 | 0.00% |
| `SightglassCLI/Arguments.swift` | 69 | 1 | 98.55% |
| `SightglassCLI/Command.swift` | 264 | 264 | 0.00% |
| `SightglassCLI/TextTable.swift` | 75 | 5 | 93.33% |
| `SightglassEngine/Attribution/OwnerAggregator.swift` | 228 | 19 | 91.67% |
| `SightglassEngine/Attribution/OwnerClassifier.swift` | 287 | 16 | 94.43% |
| `SightglassEngine/Attribution/StableRanking.swift` | 29 | 0 | 100.00% |
| `SightglassEngine/Attribution/TopN.swift` | 37 | 0 | 100.00% |
| `SightglassEngine/Attribution/WorktreeResolver.swift` | 104 | 23 | 77.88% |
| `SightglassEngine/Core/CounterRate.swift` | 11 | 0 | 100.00% |
| `SightglassEngine/Core/Format.swift` | 49 | 9 | 81.63% |
| `SightglassEngine/Core/MonotonicClock.swift` | 17 | 0 | 100.00% |
| `SightglassEngine/Core/Reading.swift` | 53 | 3 | 94.34% |
| `SightglassEngine/Core/RingBuffer.swift` | 33 | 6 | 81.82% |
| `SightglassEngine/Engine/Sampler.swift` | 310 | 46 | 85.16% |
| `SightglassEngine/Engine/SamplingPlan.swift` | 41 | 0 | 100.00% |
| `SightglassEngine/Model/Owners.swift` | 47 | 33 | 29.79% |
| `SightglassEngine/Model/Snapshot.swift` | 33 | 4 | 87.88% |
| `SightglassEngine/Model/Vitals.swift` | 77 | 18 | 76.62% |
| `SightglassEngine/Samplers/Calculators.swift` | 164 | 3 | 98.17% |
| `SightglassEngine/Samplers/Ports.swift` | 95 | 4 | 95.79% |
| `SightglassEngine/Samplers/Processes.swift` | 19 | 0 | 100.00% |
| `SightglassEngine/Samplers/Sources.swift` | 23 | 2 | 91.30% |
| `SightglassEngine/Samplers/System/SMCReader.swift` | 134 | 134 | 0.00% |
| `SightglassEngine/Samplers/System/Support.swift` | 41 | 10 | 75.61% |
| `SightglassEngine/Samplers/System/SystemBatterySource.swift` | 91 | 91 | 0.00% |
| `SightglassEngine/Samplers/System/SystemCPUSource.swift` | 60 | 7 | 88.33% |
| `SightglassEngine/Samplers/System/SystemDiskSource.swift` | 104 | 104 | 0.00% |
| `SightglassEngine/Samplers/System/SystemGPUSource.swift` | 26 | 26 | 0.00% |
| `SightglassEngine/Samplers/System/SystemMachineInfo.swift` | 46 | 11 | 76.09% |
| `SightglassEngine/Samplers/System/SystemMemorySource.swift` | 47 | 4 | 91.49% |
| `SightglassEngine/Samplers/System/SystemNetworkSource.swift` | 107 | 8 | 92.52% |
| `SightglassEngine/Samplers/System/SystemProcessSource.swift` | 300 | 12 | 96.00% |
| `SightglassEngine/Samplers/System/SystemThermalSource.swift` | 152 | 152 | 0.00% |
| **Total** | 3174 | 1016 | **67.99%** |

### The app's own cost, measured independently

The release app of `112fc73` (`CONFIG=release scripts/make-app.sh` in the clean clone, ad-hoc signed), default settings (a fresh preferences domain), on AC power with the other sessions' work running. Each run started 20 s after launch and lasted 300 s. Two independent references were read at the same time:

- `xcrun xctrace record --template 'Activity Monitor' --attach <pid> --time-limit 300s`, table `sysmon-process`: CPU = Δ(user + system time) ÷ Δ timestamp; footprint per row (about one row a second).
- `sightglass-verify measure --pid <pid> --seconds 300`: `proc_pid_rusage` every 10 s, the same counters the PRD's budget is stated in (CPU time, `ri_phys_footprint`, `ri_energy_nj`, wakeups).

"Panel open" is `--open cpu --pin`: the CPU panel pinned as a floating window. The window list confirms it was on screen for the whole run (`layer 3 onscreen 1 bounds 400x811`); in the menu-bar-only run the process had no window.

**Why a renamed copy.** The first attempt ended after 100 s: another session's measurement script on the same Mac ran `pkill -x Sightglass` between its own runs, which killed this one too (`xctrace`: "Target app exited, ending recording"). The measured app is therefore a copy of the same build whose executable is named `SightglassAudit` (bundle re-signed ad hoc, so it differs from the original only in its signature).

| Situation | CPU, share of one core (xctrace) | CPU (proc_pid_rusage) | Footprint median / peak (xctrace) | Footprint median / peak (rusage) | Energy | Wakeups | PRD §9 budget | Verdict |
|---|---|---|---|---|---|---|---|---|
| Menu bar only | **1.305%** | 1.309% | 17.2 / 17.7 MiB | 17.2 / 17.6 MiB | 0.0021 W | 6.9 /s | 0.5% and 80 MB | **CPU over budget (2.6×)**; memory within |
| CPU panel open (pinned) | **2.883%** | 2.884% | **132.0 / 200.8 MiB** | 132.0 / 200.3 MiB | 0.0093 W | 21.9 /s | 2% and 120 MB | **CPU over (1.4×); memory over (median +10%, peak +67%)** |

The two references agree to 0.004 points of CPU and 0.5 MiB of footprint.

**Against the builders' figures** (`docs/overhead.md`, which exists only uncommitted in the main checkout, not on `origin/main`; its results table is still a placeholder):

| Figure | Builders | This audit | Difference |
|---|---|---|---|
| Menu bar only, CPU | Not in a table. The text gives 2.10% for a five-minute run *before* the optimisations, an engine-only 0.50% with the menu bar frozen, and a 1.17% floor for a minimal app that changes a status item once a second | 1.31% (xctrace and rusage agree) | Consistent with their analysis: about the 1.17% AppKit floor plus a small engine cost. Both say the menu-bar budget of 0.5% is not met at the default 1 s refresh |
| Menu bar only, memory | 16 to 17 MB | 17.2 MiB median, 17.7 MiB peak | Agrees (within 1 MiB) |
| Panel open, CPU | Not given | 2.88% | No builder figure to compare; over the 2% budget |
| Panel open, memory | "Opening a panel loads SwiftUI", no figure | 132 MiB median, 201 MiB peak | No builder figure; over the 120 MB budget. The footprint was 188–200 MiB for the first minute of the run (20–80 s after launch), then 128–132 MiB for the remaining four minutes |
| Energy | Not recorded | 2.1 mW (menu bar), 9.3 mW (panel) | No builder figure |

The builders measure CPU with `ps` TIME deltas and memory with `footprint(1)`; both measure the same kernel counters as the two references here, so the methods are comparable.



## 2. Results table

Final run (run 4): `sightglass` built from `112fc73`, 30 idle and 30 load rounds, 8 min 46 s, **244 checks: 213 pass, 31 fail** (every failure is a defect in section 3 except `thermal … idle stability`, 4.2 °C against a 4 °C bound with an uncontrolled idle phase, and 4 of 30 load rounds of the loopback rate, where the 50 MiB/s transfer stalls briefly at a window edge). Rows marked info compare with a tool that measures a different window.

| Number | Reference | Phase | Sightglass (median) | Reference (median) | Difference, median | Difference, worst | Tolerance | Rounds in tolerance | Result |
|---|---|---|---|---|---|---|---|---|---|
| `presentation: disk free, number shown in GB` | Finder: decimal GB of volumeAvailableCapacityForImportantUsage | presentation | 63.800 | 68.454 | −4.654 | −4.654 | ±0.5 GB | 0/1 | **FAIL** |
| `presentation: disk total, number shown in GB` | Finder: decimal GB of volumeTotalCapacity | presentation | 460 | 494.385 | −34.385 | −34.385 | ±0.5 GB | 0/1 | **FAIL** |
| `presentation: memory total, number shown in GB` | Activity Monitor: binary GB of hw.memsize | presentation | 18 | 18 | 0 | 0 | ±0.05 GB | 1/1 | pass |
| `presentation: 0.03 W prints as` | a non-zero measured value is not shown as zero | presentation | 0.0 | a non-zero figure (e.g. 0.03 or <0.1) | — | — | exact | 0/1 | **FAIL** |
| `presentation: 300 B/s prints as` | a non-zero measured value is not shown as zero | presentation | 0 KB/s | a non-zero figure (e.g. 0.3 KB/s) | — | — | exact | 0/1 | **FAIL** |
| `presentation: Other row = measured 0.5 + unavailable` | a partial sum is estimated or unavailable | presentation | measured | estimated | — | — | exact | 0/1 | **FAIL** |
| `presentation: CPU total with one core reset` | total over 3 of 4 cores is estimated | presentation | measured | estimated | — | — | exact | 0/1 | **FAIL** |
| `presentation: JSON timestamp resolution` | fractional seconds present | presentation | whole seconds (2026-11-28T22:17:58Z) | sub-second | — | — | exact | 0/1 | **FAIL** |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | idle | 23 | 23 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | idle | 2 | 0 | +2 | +2 | no repeats | 0/1 | **FAIL** |
| `owners: apps shown that are not running` | ps: the app's own executable is running | idle | 15 | 0 | +15 | +15 | none, or labelled as extensions | 0/1 | **FAIL** |
| `machine.modelIdentifier` | sysctl hw.model | idle | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | idle | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | idle | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | idle | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | idle | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | idle | 1795852664.0 s | 1795852664.5 s | −0.5 s | −0.5 s | ±1 ms | 0/1 | **FAIL** |
| `uptime (timestamp − bootTime)` | now − kern.boottime | idle | 51615.0 s | 51615.6 s | −0.6 s | −0.6 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | idle | 89.87 pp | 93.00 pp | −3.13 pp | −3.13 pp | ±1.00 pp | 0/1 | **FAIL** |
| `battery.cycleCount` | system_profiler Cycle Count | idle | 211 | 211 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | idle | 41.72 pp | 41.28 pp | 0.00 pp | 0.00 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | idle | 26.48 pp | 26.55 pp | 0.00 pp | −0.03 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | idle | 15.77 pp | 15.40 pp | 0.00 pp | 0.00 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | idle | 58.28 pp | 58.72 pp | 0.00 pp | 0.00 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | idle | 44.91 pp | 44.54 pp | 0.00 pp | −0.95 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | idle | 33.08 pp | 33.58 pp | 0.00 pp | −0.39 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | idle | 54.16 pp | 52.21 pp | 0.00 pp | +0.30 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | idle | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | idle | 41.72 pp | 38.94 pp | +2.91 pp | +24.71 pp | ±5.00 pp | 21/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | idle | 26.48 pp | 25.42 pp | −1.39 pp | −23.53 pp | ±5.00 pp | 23/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | idle | 15.77 pp | 12.71 pp | +3.24 pp | +6.64 pp | ±5.00 pp | 27/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | idle | 8.948 | 8.950 | −0.002 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | idle | 12.185 | 12.185 | +0.002 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | idle | 13.114 | 13.115 | +0.002 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | idle | 14521.6 MiB | 14503.4 MiB | +6.2 MiB | +126.4 MiB | ±64 MiB outside bracket | 28/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | idle | 5130.4 MiB | 5130.5 MiB | +6.6 MiB | +30.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | idle | 3622.8 MiB | 3622.3 MiB | +0.3 MiB | +148.7 MiB | ±64 MiB outside bracket | 28/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | idle | 5601.7 MiB | 5599.9 MiB | 0.0 MiB | −49.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | idle | 2922.5 MiB | 2896.4 MiB | +0.1 MiB | +142.4 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | idle | 886.4 MiB | 342.0 MiB | +488.9 MiB | +609.1 MiB | ±64 MiB outside bracket | 1/30 | **FAIL** |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | idle | 11086.9 MiB | 11084.6 MiB | 0.0 MiB | −10.1 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | idle | 78.78 pp | 78.69 pp | +0.03 pp | +0.69 pp | ±0.40 pp | 28/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | idle | 3311.1 MiB | 3311.1 MiB | +0.0 MiB | +0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | idle | 4096.0 MiB | 4096.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | idle | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | idle | 172.129 | 265.606 | −125.686 | +987.368 | ±(50% + 50/s) | 27/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | +1.655 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | idle | 0 | 0 | 0 | −4.922 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 690/690 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 690/690 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 12.4 KB/s | 17.8 KB/s | −4.9 KB/s | +12110.8 KB/s | ±max(15%, 4 KB/s) | 16/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 12.4 KB/s | 17.8 KB/s | −4.9 KB/s | +12110.8 KB/s | ±max(15%, 4 KB/s) | 16/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 5.8 KB/s | 8.0 KB/s | −0.8 KB/s | −8.3 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 6.2 KB/s | 15.6 KB/s | −1.6 KB/s | −40.2 KB/s | ±max(15%, 4 KB/s) | 16/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 5.8 KB/s | 8.0 KB/s | −0.8 KB/s | −8.3 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 6.2 KB/s | 15.6 KB/s | −1.6 KB/s | −40.2 KB/s | ±max(15%, 4 KB/s) | 16/30 | info |
| `network.primaryName` | route -n get default | idle | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | idle | 192.168.1.1 | 192.168.1.1 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | idle | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | idle | false | true | — | — | exact | 6/30 | **FAIL** |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 12.4 KB/s | 14.0 KB/s | 0.0 KB/s | −185.3 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 12.4 KB/s | 14.0 KB/s | 0.0 KB/s | −185.3 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 5.8 KB/s | 6.5 KB/s | 0.0 KB/s | +0.5 KB/s | ±max(2%, 200 B/s) outside bracket | 28/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 6.2 KB/s | 8.2 KB/s | 0.0 KB/s | −1.2 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[utun7].downBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 0.1 KB/s | 0.1 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[utun7].upBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 0.1 KB/s | 0.1 KB/s | 0.0 KB/s | +0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 5.8 KB/s | 6.5 KB/s | 0.0 KB/s | +0.5 KB/s | ±max(2%, 200 B/s) outside bracket | 28/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, every 10 ms, same window | idle | 6.2 KB/s | 8.2 KB/s | 0.0 KB/s | −1.2 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, every 10 ms, same window | idle | 10620.7 KB/s | 10545.6 KB/s | 0.0 KB/s | +422.7 KB/s | ±max(5%, 50 KB/s) outside bracket | 29/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, every 10 ms, same window | idle | 816.2 KB/s | 379.6 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(5%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | idle | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | idle | 65182.7 MiB | 65182.5 MiB | +0.1 MiB | +16.7 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | idle | 59543.7 MiB | 59543.5 MiB | +0.0 MiB | −0.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | idle | 5639.0 MiB | 5639.0 MiB | 0.0 MiB | +9.8 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | idle | 14110.7 KB/s | 14669.6 KB/s | −1208.1 KB/s | +25325.1 KB/s | ±max(25%, 1 MB/s) | 29/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 10620.7 KB/s | 11612.3 KB/s | −2189.8 KB/s | −22411.3 KB/s | ±max(25%, 1 MB/s) | 21/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 816.2 KB/s | 1136.8 KB/s | −238.3 KB/s | −17436.9 KB/s | ±max(25%, 1 MB/s) | 21/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | idle | 0.00 pp | 0.00 pp | 0.00 pp | −13.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | idle | 825.9 MiB | 815.6 MiB | +24.9 MiB | +230.9 MiB | ±max(10%, 32 MiB) | 23/30 | info |
| `gpu.utilization` | same counter, every 10 ms, range while the sample can be taken | idle | 0.00 pp | 6.50 pp | 0.00 pp | 0.00 pp | ±1 pp outside range | 30/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | idle | 825.9 MiB | 830.8 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | idle | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | idle | 68.00 W | 68.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | idle | 211 | 211 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | idle | 19.79 W | 20.81 W | −4.19 W | +16.16 W | ±max(35%, 1.5 W) | 25/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | idle | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | idle | 75.0 °C | 72.9 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | idle | 93.0 °C | 75.0 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | idle | 60.7 °C | 60.7 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | idle | 64.4 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | idle | 4136.5 rpm | 4136.5 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | idle | 41.500 | 41.500 | 0 | 0 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | idle | 79 | 79 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | idle | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | idle | 90 | 90 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | idle | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | idle | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | idle | 211 | 211 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | idle | 68.0 | 68.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | idle | 460 GB | 460 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | idle | 14540.8 MiB | 14521.6 MiB | −28.5 MiB | −101.7 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | idle | 3276.8 MiB | 3311.1 MiB | −34.3 MiB | −42.3 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | idle | 65228.8 MiB | 65182.7 MiB | +46.3 MiB | +50.2 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | idle | 3.57 % of one core | 3.52 % of one core | +0.25 % of one core | −18.54 % of one core | ±2 points (PRD §9) | 405/443 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | idle | 1151.0 MiB | 1151.0 MiB | −0.3 MiB | +0.5 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | idle | 4146.7 MiB | 4096.0 MiB | +50.7 MiB | +50.7 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows` | host_processor_info busy cores, same window | idle | 352.31 % of one core | 443.00 % of one core | −83.33 % of one core | −640.18 % of one core | ±10 points | 0/30 | **FAIL** |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | idle | 77.67 pp | 77.78 pp | −0.69 pp | +3.15 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | idle | absent | present | — | — | exact | 0/30 | **FAIL** |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | idle | 308.80 % of one core | 443.00 % of one core | −83.32 % of one core | −845.44 % of one core | ±(15% + 10 points) | 11/30 | info |
| `presentation: largest owner CPU vs system CPU as printed` | an owner never shows more than the whole Mac | idle | 139.60 pp | 41.72 pp | +89.64 pp | +380.31 pp | owner ≤ system | 0/30 | **FAIL** |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | idle | 0.936 | 1 | −0.064 | −0.155 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | idle | 2 | 0 | +2 | +4 | none | 2/30 | **FAIL** |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | load | 24 | 24 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | load | 3 | 0 | +3 | +3 | no repeats | 0/1 | **FAIL** |
| `ports: load child on 127.0.0.1 and ::1, same port` | lsof: one process, one port | load | 2 | 1 | +1 | +1 | 1 row | 0/1 | **FAIL** |
| `owners: apps shown that are not running` | ps: the app's own executable is running | load | 15 | 0 | +15 | +15 | none, or labelled as extensions | 0/1 | **FAIL** |
| `machine.modelIdentifier` | sysctl hw.model | load | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | load | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | load | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | load | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | load | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | load | 1795852664.0 s | 1795852664.5 s | −0.5 s | −0.5 s | ±1 ms | 0/1 | **FAIL** |
| `uptime (timestamp − bootTime)` | now − kern.boottime | load | 51875.0 s | 51875.0 s | 0.0 s | 0.0 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | load | 89.87 pp | 93.00 pp | −3.13 pp | −3.13 pp | ±1.00 pp | 0/1 | **FAIL** |
| `battery.cycleCount` | system_profiler Cycle Count | load | 211 | 211 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | load | 85.83 pp | 85.34 pp | 0.00 pp | +0.07 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.user` | host_processor_info, same window | load | 56.27 pp | 56.31 pp | 0.00 pp | 0.00 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | load | 18.16 pp | 17.70 pp | 0.00 pp | +0.09 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | load | 14.17 pp | 14.66 pp | 0.00 pp | −0.07 pp | ±2 pp outside bracket | 30/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | load | 98.35 pp | 98.28 pp | 0.00 pp | +1.12 pp | ±5 pp outside bracket | 330/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | load | 74.41 pp | 73.61 pp | 0.00 pp | +0.04 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | load | 99.51 pp | 99.48 pp | 0.00 pp | +0.01 pp | ±3 pp outside bracket | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | load | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | load | 85.83 pp | 81.39 pp | +3.13 pp | +10.97 pp | ±5.00 pp | 21/30 | info |
| `cpu.user` | top -l 2, second sample (own window) | load | 56.27 pp | 57.18 pp | −1.06 pp | −11.98 pp | ±5.00 pp | 26/30 | info |
| `cpu.system` | top -l 2, second sample (own window) | load | 18.16 pp | 14.99 pp | +3.41 pp | +17.23 pp | ±5.00 pp | 25/30 | info |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | load | 12.035 | 12.110 | +0.002 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | load | 11.644 | 11.705 | −0.001 | +0.004 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | load | 12.566 | 12.575 | −0.001 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | load | 14902.5 MiB | 14908.6 MiB | +6.9 MiB | +44.1 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | load | 5085.7 MiB | 5077.6 MiB | +6.4 MiB | +15.0 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | load | 3618.1 MiB | 3623.7 MiB | +0.6 MiB | −20.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | load | 5928.6 MiB | 5931.2 MiB | 0.0 MiB | +13.9 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | load | 2773.8 MiB | 2793.8 MiB | +0.4 MiB | −39.5 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | load | 715.0 MiB | 178.1 MiB | +528.5 MiB | +597.5 MiB | ±64 MiB outside bracket | 0/30 | **FAIL** |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | load | 11738.6 MiB | 11770.0 MiB | 0.0 MiB | +36.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | load | 80.85 pp | 80.88 pp | +0.04 pp | +0.24 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | load | 3311.1 MiB | 3311.1 MiB | +0.0 MiB | +0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | load | 4096.0 MiB | 4096.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | load | normal | normal | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | load | 197.670 | 226.470 | −71.467 | −2485.804 | ±(50% + 50/s) | 28/30 | info |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | load | 0 | 0 | 0 | +39.995 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | load | 0 | 0 | 0 | −2.426 | ±(50% + 50/s) | 30/30 | info |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | load | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | info |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 690/690 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 690/690 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 46607.7 KB/s | 47151.1 KB/s | −932.9 KB/s | −3551.9 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 46607.7 KB/s | 47151.1 KB/s | −932.9 KB/s | −3551.9 KB/s | ±max(15%, 4 KB/s) | 30/30 | info |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 2.4 KB/s | 3.2 KB/s | −0.6 KB/s | −16.6 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 1.3 KB/s | 1.6 KB/s | −0.2 KB/s | −166.6 KB/s | ±max(15%, 4 KB/s) | 22/30 | info |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 2.4 KB/s | 3.2 KB/s | −0.6 KB/s | −16.6 KB/s | ±max(15%, 4 KB/s) | 24/30 | info |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 1.3 KB/s | 1.6 KB/s | −0.2 KB/s | −166.6 KB/s | ±max(15%, 4 KB/s) | 22/30 | info |
| `network.primaryName` | route -n get default | load | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | load | 192.168.1.1 | 192.168.1.1 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | load | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | load | false | true | — | — | exact | 10/30 | **FAIL** |
| `network.interfaces[lo0].downBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | load | 46607.7 KB/s | 46721.0 KB/s | 0.0 KB/s | −2465.5 KB/s | ±max(2%, 200 B/s) outside bracket | 26/30 | **FAIL** |
| `network.interfaces[lo0].upBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | load | 46607.7 KB/s | 46721.0 KB/s | 0.0 KB/s | −2465.5 KB/s | ±max(2%, 200 B/s) outside bracket | 26/30 | **FAIL** |
| `network.interfaces[].downBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, every 10 ms, same window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[].upBytesPerSecond (each other)` | IFMIB_IFDATA, same counter, every 10 ms, same window | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 690/690 | pass |
| `network.interfaces[en0].downBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | load | 2.4 KB/s | 2.2 KB/s | 0.0 KB/s | −0.2 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[en0].upBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | load | 1.3 KB/s | 1.2 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[utun7].downBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | load | 0.2 KB/s | 0.2 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.interfaces[utun7].upBytesPerSecond` | IFMIB_IFDATA, same counter, every 10 ms, same window | load | 0.2 KB/s | 0.2 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.downBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, every 10 ms, same window | load | 2.4 KB/s | 2.2 KB/s | 0.0 KB/s | −0.2 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `network.upBytesPerSecond` | Σ en* IFMIB_IFDATA, same counter, every 10 ms, same window | load | 1.3 KB/s | 1.2 KB/s | 0.0 KB/s | 0.0 KB/s | ±max(2%, 200 B/s) outside bracket | 30/30 | pass |
| `disk.readBytesPerSecond` | IOBlockStorageDriver, same counter, every 10 ms, same window | load | 28517.7 KB/s | 29391.9 KB/s | 0.0 KB/s | −387.6 KB/s | ±max(5%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.writeBytesPerSecond` | IOBlockStorageDriver, same counter, every 10 ms, same window | load | 36740.0 KB/s | 37931.5 KB/s | 0.0 KB/s | −1814.7 KB/s | ±max(5%, 50 KB/s) outside bracket | 30/30 | pass |
| `disk.volumes[boot].totalBytes` | df -k / | load | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | load | 64939.5 MiB | 64926.4 MiB | +36.6 MiB | +56.9 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | load | 59302.4 MiB | 59290.5 MiB | +14.1 MiB | −46.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | load | 5637.0 MiB | 5639.0 MiB | −2.0 MiB | −66.0 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | load | 69149.4 KB/s | 69001.5 KB/s | +1668.0 KB/s | −44921.6 KB/s | ±max(25%, 1 MB/s) | 28/30 | info |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 28517.7 KB/s | 26619.1 KB/s | −2176.7 KB/s | +67227.3 KB/s | ±max(25%, 1 MB/s) | 25/30 | info |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 36740.0 KB/s | 37184.1 KB/s | −809.1 KB/s | +3110.3 KB/s | ±max(25%, 1 MB/s) | 30/30 | info |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (read after) | load | 0.00 pp | 0.00 pp | 0.00 pp | −13.00 pp | ±15.00 pp | 30/30 | info |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | load | 815.6 MiB | 830.8 MiB | +0.0 MiB | −209.4 MiB | ±max(10%, 32 MiB) | 24/30 | info |
| `gpu.utilization` | same counter, every 10 ms, range while the sample can be taken | load | 0.00 pp | 6.50 pp | 0.00 pp | 0.00 pp | ±1 pp outside range | 30/30 | pass |
| `gpu.memoryInUseBytes` | same counter, every 10 ms, range while the sample can be taken | load | 815.6 MiB | 830.8 MiB | 0.0 MiB | 0.0 MiB | ±1 MiB outside range | 30/30 | pass |
| `battery.chargeFraction` | pmset -g batt | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | load | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | load | 68.00 W | 68.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | load | 211 | 211 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | load | 28.75 W | 28.12 W | +1.30 W | +12.09 W | ±max(35%, 1.5 W) | 27/30 | info |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | load | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | load | 87.3 °C | 85.6 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | load | 104.8 °C | 87.3 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | load | 70.3 °C | 70.3 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–115 °C (no reference exists) | load | 73.0 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–115 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | load | 2928.3 rpm | 2928.3 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | load | 86 | 86 | 0 | −1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | load | 81 | 81 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | load | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | load | 90 | 90 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | load | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | load | normal | normal | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | load | 211 | 211 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | load | 68.0 | 68.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | load | 460 GB | 460 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | load | 14899.2 MiB | 14902.5 MiB | +27.4 MiB | +50.8 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | load | 3276.8 MiB | 3311.1 MiB | −34.3 MiB | −34.3 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | load | 64921.6 MiB | 64939.5 MiB | −19.6 MiB | −67.6 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | load | 5.79 % of one core | 5.99 % of one core | +0.26 % of one core | +8.87 % of one core | ±2 points (PRD §9) | 517/558 | pass |
| `process cpu (load child)` | proc_pid_rusage of own child every 10 ms, same window | load | 96.98 % of one core | 96.82 % of one core | +0.11 % of one core | +0.54 % of one core | ±2 points outside bracket | 120/120 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | load | 1156.8 MiB | 1157.0 MiB | −0.3 MiB | +6.0 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (memory child)` | footprint -p (read after) | load | 513.8 MiB | 514.0 MiB | −0.2 MiB | −0.2 MiB | ±5% (PRD §9) | 30/30 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | load | 513.8 MiB | 513.8 MiB | +0.0 MiB | +0.0 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows` | host_processor_info busy cores, same window | load | 682.41 % of one core | 892.63 % of one core | −130.85 % of one core | −420.53 % of one core | ±10 points | 0/30 | **FAIL** |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | load | 85.74 pp | 85.62 pp | −0.30 pp | +1.95 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | load | absent | present | — | — | exact | 0/30 | **FAIL** |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | load | 612.50 % of one core | 892.63 % of one core | −209.37 % of one core | −725.90 % of one core | ±(15% + 10 points) | 2/30 | info |
| `presentation: largest owner CPU vs system CPU as printed` | an owner never shows more than the whole Mac | load | 457.93 pp | 85.83 pp | +385.58 pp | +477.53 pp | owner ≤ system | 0/30 | **FAIL** |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | load | 0.928 | 1 | −0.072 | −0.158 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | load | 2 | 0 | +2 | +3 | none | 0/30 | **FAIL** |
| `owners: cpu of owner holding load children` | Σ proc_pid_rusage of the children (lower bound) | load | 457.93 % of one core | 387.51 % of one core | 0.00 % of one core | 0.00 % of one core | ≥ children − 5 points | 30/30 | pass |
| `owners: energy of owner holding load children` | Σ ri_energy_nj of the children (lower bound) | load | 7.29 W | 6.48 W | 0.00 W | 0.00 W | ≥ children − 10% | 30/30 | pass |
| `thermal.cpuTemperatureCelsius rises under load` | plausibility: load median − idle median ≥ 3 °C (idle is not controlled) | across phases | 12.3 °C | 3.0 °C | 0.0 °C | 0.0 °C | ≥ 3 °C | 1/1 | info |
| `thermal.cpuTemperatureCelsius idle stability` | standard deviation over idle rounds | across phases | 4.2 °C | 0.0 °C | +4.2 °C | +4.2 °C | ≤ 4 °C | 0/1 | **FAIL** |
| `battery.systemPowerWatts rise vs load children energy` | Σ ri_energy_nj of load children (per-process counter) | across phases | 8.97 W | 6.48 W | 0.00 W | 0.00 W | rise ≥ 80% of children | 1/1 | pass |


<details><summary>Run 1 on <code>07a46eb</code> (earlier verifier: fixed ±0 window placement, no info rows): 216 checks, 158 pass, 58 fail</summary>

| Number | Reference | Phase | Sightglass (median) | Reference (median) | Difference, median | Difference, worst | Tolerance | Rounds in tolerance | Result |
|---|---|---|---|---|---|---|---|---|---|
| `presentation: disk free, number shown in GB` | Finder: decimal GB of volumeAvailableCapacityForImportantUsage | presentation | 73.400 | 78.809 | −5.409 | −5.409 | ±0.5 GB | 0/1 | **FAIL** |
| `presentation: disk total, number shown in GB` | Finder: decimal GB of volumeTotalCapacity | presentation | 460 | 494.385 | −34.385 | −34.385 | ±0.5 GB | 0/1 | **FAIL** |
| `presentation: memory total, number shown in GB` | Activity Monitor: binary GB of hw.memsize | presentation | 18 | 18 | 0 | 0 | ±0.05 GB | 1/1 | pass |
| `presentation: 0.03 W prints as` | a non-zero measured value is not shown as zero | presentation | 0.0 | a non-zero figure (e.g. 0.03 or <0.1) | — | — | exact | 0/1 | **FAIL** |
| `presentation: 300 B/s prints as` | a non-zero measured value is not shown as zero | presentation | 0 KB/s | a non-zero figure (e.g. 0.3 KB/s) | — | — | exact | 0/1 | **FAIL** |
| `presentation: Other row = measured 0.5 + unavailable` | a partial sum is estimated or unavailable | presentation | measured | estimated | — | — | exact | 0/1 | **FAIL** |
| `presentation: CPU total with one core reset` | total over 3 of 4 cores is estimated | presentation | measured | estimated | — | — | exact | 0/1 | **FAIL** |
| `presentation: JSON timestamp resolution` | fractional seconds present | presentation | whole seconds (2026-11-28T21:24:06Z) | sub-second | — | — | exact | 0/1 | **FAIL** |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | idle | 21 | 21 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | idle | 2 | 0 | +2 | +2 | no repeats | 0/1 | **FAIL** |
| `owners: apps shown that are not running` | ps: the app's own executable is running | idle | 15 | 0 | +15 | +15 | none, or labelled as extensions | 0/1 | **FAIL** |
| `machine.modelIdentifier` | sysctl hw.model | idle | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | idle | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | idle | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | idle | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | idle | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | idle | 1795852664.0 s | 1795852664.5 s | −0.5 s | −0.5 s | ±1 ms | 0/1 | **FAIL** |
| `uptime (timestamp − bootTime)` | now − kern.boottime | idle | 48383.0 s | 48383.5 s | −0.5 s | −0.5 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | idle | 89.87 pp | 93.00 pp | −3.13 pp | −3.13 pp | ±1.00 pp | 0/1 | **FAIL** |
| `battery.cycleCount` | system_profiler Cycle Count | idle | 211 | 211 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | idle | 36.58 pp | 35.72 pp | +1.21 pp | +2.88 pp | ±2.00 pp | 24/30 | **FAIL** |
| `cpu.user` | host_processor_info, same window | idle | 17.46 pp | 17.66 pp | +0.36 pp | −2.78 pp | ±2.00 pp | 29/30 | pass |
| `cpu.system` | host_processor_info, same window | idle | 18.41 pp | 17.31 pp | +1.02 pp | +1.83 pp | ±2.00 pp | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | idle | 63.42 pp | 64.28 pp | −1.21 pp | −2.88 pp | ±2.00 pp | 24/30 | **FAIL** |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | idle | 36.36 pp | 35.48 pp | +1.13 pp | +6.30 pp | ±5.00 pp | 321/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | idle | 29.68 pp | 28.44 pp | +0.30 pp | −4.12 pp | ±3.00 pp | 27/30 | pass |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | idle | 42.34 pp | 40.68 pp | +2.29 pp | +5.27 pp | ±3.00 pp | 24/30 | **FAIL** |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | idle | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | idle | 36.58 pp | 31.00 pp | +4.58 pp | −24.61 pp | ±5.00 pp | 17/30 | **FAIL** |
| `cpu.user` | top -l 2, second sample (own window) | idle | 17.46 pp | 16.26 pp | +2.58 pp | −25.91 pp | ±5.00 pp | 22/30 | **FAIL** |
| `cpu.system` | top -l 2, second sample (own window) | idle | 18.41 pp | 15.62 pp | +2.78 pp | +8.47 pp | ±5.00 pp | 25/30 | **FAIL** |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | idle | 5.114 | 5.110 | +0.002 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | idle | 5.317 | 5.315 | −0.002 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | idle | 4.651 | 4.650 | −0.003 | −0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | idle | 15208.3 MiB | 15193.3 MiB | +5.4 MiB | +28.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | idle | 5090.5 MiB | 5084.3 MiB | +4.7 MiB | +31.1 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | idle | 3894.1 MiB | 3893.5 MiB | +0.0 MiB | −3.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | idle | 6175.6 MiB | 6170.0 MiB | 0.0 MiB | +11.3 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | idle | 2455.6 MiB | 2455.0 MiB | 0.0 MiB | +34.4 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | idle | 710.4 MiB | 167.4 MiB | +535.0 MiB | +608.8 MiB | ±64 MiB outside bracket | 0/30 | **FAIL** |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | idle | 12633.5 MiB | 12633.2 MiB | 0.0 MiB | −27.8 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | idle | 82.51 pp | 82.43 pp | +0.03 pp | +0.15 pp | ±0.40 pp | 30/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | idle | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | idle | 2783.9 MiB | 2783.9 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | idle | 4096.0 MiB | 4096.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt | idle | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | idle | warning | warning | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | idle | 375.093 | 435.713 | −67.788 | +1555.632 | ±(50% + 50/s) | 29/30 | pass |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | +3.334 | ±(50% + 50/s) | 30/30 | pass |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | idle | 0 | 0 | 0 | +3.621 | ±(50% + 50/s) | 30/30 | pass |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | idle | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | pass |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 690/690 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | idle | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 690/690 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 28.4 KB/s | 48.1 KB/s | −12.7 KB/s | −2102.2 KB/s | ±max(15%, 4 KB/s) | 11/30 | **FAIL** |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 28.4 KB/s | 48.1 KB/s | −12.7 KB/s | −2102.2 KB/s | ±max(15%, 4 KB/s) | 11/30 | **FAIL** |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 15.8 KB/s | 16.4 KB/s | −3.2 KB/s | +29.7 KB/s | ±max(15%, 4 KB/s) | 21/30 | **FAIL** |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | idle | 22.7 KB/s | 42.8 KB/s | +12.5 KB/s | −1938.7 KB/s | ±max(15%, 4 KB/s) | 13/30 | **FAIL** |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 15.8 KB/s | 16.4 KB/s | −3.2 KB/s | +29.7 KB/s | ±max(15%, 4 KB/s) | 21/30 | **FAIL** |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | idle | 22.7 KB/s | 42.8 KB/s | +12.5 KB/s | −1938.7 KB/s | ±max(15%, 4 KB/s) | 13/30 | **FAIL** |
| `network.primaryName` | route -n get default | idle | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | idle | 192.168.1.1 | 192.168.1.1 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | idle | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | idle | false | true | — | — | exact | 9/30 | **FAIL** |
| `disk.volumes[boot].totalBytes` | df -k / | idle | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | idle | 75061.8 MiB | 75062.1 MiB | +1.6 MiB | +42.8 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | idle | 69459.5 MiB | 69460.5 MiB | 0.0 MiB | +3.4 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | idle | 5601.3 MiB | 5601.3 MiB | +0.0 MiB | −12.4 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | idle | 103031.3 KB/s | 93554.0 KB/s | −1895.8 KB/s | +25158.2 KB/s | ±max(25%, 1 MB/s) | 29/30 | pass |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 11861.6 KB/s | 11940.5 KB/s | +1178.9 KB/s | +27108.9 KB/s | ±max(25%, 1 MB/s) | 26/30 | **FAIL** |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | idle | 32598.7 KB/s | 22561.3 KB/s | +1696.9 KB/s | −115504.5 KB/s | ±max(25%, 1 MB/s) | 25/30 | **FAIL** |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (same counter, read after) | idle | 0.00 pp | 12.00 pp | −7.00 pp | −32.00 pp | ±15.00 pp | 26/30 | **FAIL** |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | idle | 1196.9 MiB | 1195.4 MiB | +0.6 MiB | +209.4 MiB | ±max(10%, 32 MiB) | 24/30 | **FAIL** |
| `battery.chargeFraction` | pmset -g batt | idle | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state | idle | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | idle | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | idle | 68.00 W | 68.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | idle | 211 | 211 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | idle | 16.08 W | 17.02 W | −6.20 W | −19.39 W | ±max(35%, 1.5 W) | 13/30 | **FAIL** |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | idle | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | idle | 71.5 °C | 69.7 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | idle | 89.2 °C | 71.5 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | idle | 58.6 °C | 58.6 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–105 °C | idle | 62.3 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–105 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | idle | 2408.9 rpm | 2408.9 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | idle | 37 | 37 | 0 | 0 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | idle | 82.500 | 82.500 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | idle | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | idle | 90 | 90 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | idle | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | idle | warning | warning | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | idle | 211 | 211 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | idle | 68.0 | 68.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | idle | 460 GB | 460 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | idle | 15206.4 MiB | 15208.3 MiB | +35.0 MiB | −50.1 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | idle | 2764.8 MiB | 2783.9 MiB | −19.1 MiB | −19.1 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | idle | 75059.2 MiB | 75061.8 MiB | −17.4 MiB | +50.3 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | idle | 3.12 % of one core | 3.10 % of one core | +0.25 % of one core | +10.39 % of one core | ±2 points (PRD §9) | 470/495 | pass |
| `process footprintBytes (3 largest)` | footprint -p (read after) | idle | 1182.7 MiB | 1182.5 MiB | −0.3 MiB | +5.1 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | idle | 4146.7 MiB | 4096.0 MiB | +50.7 MiB | +50.7 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows` | host_processor_info busy cores, same window | idle | 226.16 % of one core | 368.31 % of one core | −141.34 % of one core | −680.41 % of one core | ±10 points | 0/30 | **FAIL** |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | idle | 58.32 pp | 58.91 pp | −0.68 pp | −2.27 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | idle | absent | present | — | — | exact | 0/30 | **FAIL** |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | idle | 264.45 % of one core | 368.31 % of one core | −89.03 % of one core | −830.20 % of one core | ±(15% + 10 points) | 6/30 | **FAIL** |
| `presentation: largest owner CPU vs system CPU as printed` | an owner never shows more than the whole Mac | idle | 106.23 pp | 36.58 pp | +74.55 pp | +536.00 pp | owner ≤ system | 1/30 | **FAIL** |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | idle | 0.938 | 1 | −0.062 | −0.289 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | idle | 1 | 0 | +1 | +3 | none | 5/30 | **FAIL** |
| `ports: this user's listeners (pid, port)` | lsof -nP -iTCP -sTCP:LISTEN | load | 22 | 22 | 0 | 0 | ±0 | 1/1 | pass |
| `ports: rows per listening (pid, port)` | one row per listener; addresses listed in it | load | 3 | 0 | +3 | +3 | no repeats | 0/1 | **FAIL** |
| `ports: load child on 127.0.0.1 and ::1, same port` | lsof: one process, one port | load | 2 | 1 | +1 | +1 | 1 row | 0/1 | **FAIL** |
| `owners: apps shown that are not running` | ps: the app's own executable is running | load | 15 | 0 | +15 | +15 | none, or labelled as extensions | 0/1 | **FAIL** |
| `machine.modelIdentifier` | sysctl hw.model | load | Mac15,6 | Mac15,6 | — | — | exact | 1/1 | pass |
| `machine.chip` | sysctl machdep.cpu.brand_string | load | Apple M3 Pro | Apple M3 Pro | — | — | exact | 1/1 | pass |
| `machine.performanceCores` | sysctl hw.perflevel0.logicalcpu | load | 5 | 5 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.efficiencyCores` | sysctl hw.perflevel1.logicalcpu | load | 6 | 6 | 0 | 0 | ±0 | 1/1 | pass |
| `machine.memoryBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 1/1 | pass |
| `machine.osVersion` | sw_vers ProductVersion | load | 27.2.1 | 27.2.1 | — | — | exact | 1/1 | pass |
| `machine.bootTime` | sysctl kern.boottime (µs) | load | 1795852664.0 s | 1795852664.5 s | −0.5 s | −0.5 s | ±1 ms | 0/1 | **FAIL** |
| `uptime (timestamp − bootTime)` | now − kern.boottime | load | 48640.0 s | 48640.4 s | −0.4 s | −0.4 s | ±2 s | 1/1 | pass |
| `battery.healthFraction` | system_profiler Maximum Capacity (System Settings) | load | 89.87 pp | 93.00 pp | −3.13 pp | −3.13 pp | ±1.00 pp | 0/1 | **FAIL** |
| `battery.cycleCount` | system_profiler Cycle Count | load | 211 | 211 | 0 | 0 | ±0 | 1/1 | pass |
| `battery.chargeFraction` | system_profiler State of Charge (%) | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 1/1 | pass |
| `cpu.total` | host_processor_info, same window | load | 74.06 pp | 72.73 pp | +1.18 pp | +3.69 pp | ±2.00 pp | 27/30 | pass |
| `cpu.user` | host_processor_info, same window | load | 51.90 pp | 51.84 pp | +0.56 pp | +1.81 pp | ±2.00 pp | 30/30 | pass |
| `cpu.system` | host_processor_info, same window | load | 20.14 pp | 19.18 pp | +1.12 pp | +1.88 pp | ±2.00 pp | 30/30 | pass |
| `cpu.idle (1 − total)` | host_processor_info, same window | load | 25.94 pp | 27.27 pp | −1.18 pp | −3.69 pp | ±2.00 pp | 27/30 | pass |
| `cpu.cores[].usage (each core)` | host_processor_info, same window | load | 93.75 pp | 93.16 pp | +0.56 pp | +7.57 pp | ±5.00 pp | 317/330 | pass |
| `cpu.efficiencyAverage` | host_processor_info, same window, cores 0–5 | load | 53.36 pp | 50.83 pp | +1.90 pp | +6.02 pp | ±3.00 pp | 22/30 | **FAIL** |
| `cpu.performanceAverage` | host_processor_info, same window, cores 6–10 | load | 98.76 pp | 98.54 pp | +0.14 pp | +0.98 pp | ±3.00 pp | 30/30 | pass |
| `cpu.cores[].kind (layout)` | sysctl hw.perflevel1.logicalcpu | load | efficiency ×6, performance ×5 | efficiency ×6, performance ×5 | — | — | exact | 30/30 | pass |
| `cpu.total` | top -l 2, second sample (own window) | load | 74.06 pp | 71.02 pp | +4.21 pp | +15.26 pp | ±5.00 pp | 17/30 | **FAIL** |
| `cpu.user` | top -l 2, second sample (own window) | load | 51.90 pp | 55.12 pp | +1.89 pp | +9.81 pp | ±5.00 pp | 25/30 | **FAIL** |
| `cpu.system` | top -l 2, second sample (own window) | load | 20.14 pp | 16.33 pp | +3.15 pp | +9.31 pp | ±5.00 pp | 26/30 | **FAIL** |
| `cpu.loadAverage[1 min]` | sysctl vm.loadavg, before and after | load | 9.844 | 9.845 | −0.002 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[5 min]` | sysctl vm.loadavg, before and after | load | 7.317 | 7.320 | +0.002 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `cpu.loadAverage[15 min]` | sysctl vm.loadavg, before and after | load | 5.673 | 5.670 | +0.001 | +0.005 | ±0.01 outside bracket | 30/30 | pass |
| `memory.usedBytes` | vm_stat before and after, Activity Monitor definition | load | 15235.0 MiB | 15233.5 MiB | +6.0 MiB | +123.5 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.appBytes` | vm_stat before and after, Activity Monitor definition | load | 4820.5 MiB | 4822.4 MiB | 0.0 MiB | −98.1 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.wiredBytes` | vm_stat before and after, Activity Monitor definition | load | 3733.2 MiB | 3735.3 MiB | 0.0 MiB | +37.2 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.compressedBytes` | vm_stat before and after, Activity Monitor definition | load | 6487.9 MiB | 6521.6 MiB | 0.0 MiB | +82.5 MiB | ±64 MiB outside bracket | 29/30 | pass |
| `memory.cachedBytes` | vm_stat before and after, Activity Monitor definition | load | 2408.7 MiB | 2413.2 MiB | +0.1 MiB | +20.6 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `memory.freeBytes` | vm_stat free + speculative pages | load | 710.7 MiB | 174.7 MiB | +529.0 MiB | +593.5 MiB | ±64 MiB outside bracket | 0/30 | **FAIL** |
| `memory.compressedOriginalBytes` | vm_stat pages stored in compressor | load | 13179.9 MiB | 13167.5 MiB | 0.0 MiB | +128.3 MiB | ±64 MiB outside bracket | 28/30 | pass |
| `memory.usedFraction` | vm_stat used ÷ hw.memsize | load | 82.66 pp | 82.65 pp | +0.03 pp | +0.67 pp | ±0.40 pp | 29/30 | pass |
| `memory.totalBytes` | sysctl hw.memsize | load | 18432.0 MiB | 18432.0 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `memory.swapUsedBytes` | sysctl vm.swapusage, before and after | load | 2787.5 MiB | 2787.5 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapTotalBytes` | sysctl vm.swapusage | load | 4096.0 MiB | 4096.0 MiB | 0.0 MiB | 0.0 MiB | ±1.0 MiB | 30/30 | pass |
| `memory.swapGrowthBytesPerSecond` | Δ vm.swapusage ÷ Δt | load | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | 0.0 KB/s | ±2097.2 KB/s | 30/30 | pass |
| `memory.pressure` | sysctl kern.memorystatus_vm_pressure_level, before or after | load | warning | warning | — | — | exact | 30/30 | pass |
| `memory.pageinsPerSecond` | Δ vm_stat Pageins ÷ Δt (longer window) | load | 1026.169 | 1124.736 | −245.277 | +5683.853 | ±(50% + 50/s) | 26/30 | **FAIL** |
| `memory.pageoutsPerSecond` | Δ vm_stat Pageouts ÷ Δt (longer window) | load | 0 | 0 | 0 | +7.550 | ±(50% + 50/s) | 30/30 | pass |
| `memory.swapinsPerSecond` | Δ vm_stat Swapins ÷ Δt (longer window) | load | 0 | 0 | 0 | +3.394 | ±(50% + 50/s) | 30/30 | pass |
| `memory.swapoutsPerSecond` | Δ vm_stat Swapouts ÷ Δt (longer window) | load | 0 | 0 | 0 | 0 | ±(50% + 50/s) | 30/30 | pass |
| `network.interfaces[].totalReceivedBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 690/690 | pass |
| `network.interfaces[].totalSentBytes (each)` | netstat -ib before and after | load | 0.0 MiB | 0.0 MiB | 0.0 MiB | 0.0 MiB | inside bracket | 690/690 | pass |
| `network.interfaces[lo0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 47439.0 KB/s | 47658.7 KB/s | −810.4 KB/s | −3679.5 KB/s | ±max(15%, 4 KB/s) | 30/30 | pass |
| `network.interfaces[lo0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 47439.0 KB/s | 47658.7 KB/s | −810.4 KB/s | −3679.5 KB/s | ±max(15%, 4 KB/s) | 30/30 | pass |
| `network.interfaces[en0].downBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 16.2 KB/s | 13.8 KB/s | +3.1 KB/s | +14.0 KB/s | ±max(15%, 4 KB/s) | 21/30 | **FAIL** |
| `network.interfaces[en0].upBytesPerSecond` | Δ netstat -ib ÷ Δt (longer window) | load | 23.8 KB/s | 27.5 KB/s | +7.4 KB/s | −91.3 KB/s | ±max(15%, 4 KB/s) | 12/30 | **FAIL** |
| `network.downBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 16.2 KB/s | 13.8 KB/s | +3.1 KB/s | +14.0 KB/s | ±max(15%, 4 KB/s) | 21/30 | **FAIL** |
| `network.upBytesPerSecond` | Δ netstat -ib en* ÷ Δt | load | 23.8 KB/s | 27.5 KB/s | +7.4 KB/s | −91.3 KB/s | ±max(15%, 4 KB/s) | 12/30 | **FAIL** |
| `network.primaryName` | route -n get default | load | en0 | en0 | — | — | exact | 30/30 | pass |
| `network.router` | route -n get default | load | 192.168.1.1 | 192.168.1.1 | — | — | exact | 30/30 | pass |
| `network.dnsServers` | scutil --dns, default resolver | load | 127.0.0.1 | 127.0.0.1 | — | — | exact | 30/30 | pass |
| `network.tunnelActive` | scutil --nwi tunnel interface or tunnel routes ≥ half of IPv4 | load | false | true | — | — | exact | 8/30 | **FAIL** |
| `disk.volumes[boot].totalBytes` | df -k / | load | 471482.1 MiB | 471482.1 MiB | 0.0 MiB | 0.0 MiB | ±0.0 MiB | 30/30 | pass |
| `disk.volumes[boot].availableBytes` | Foundation volumeAvailableCapacityForImportantUsage (Finder) | load | 74613.9 MiB | 74620.9 MiB | −25.0 MiB | +72.4 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.volumes[boot].available − purgeable` | df -k / Available, before and after | load | 69013.5 MiB | 69007.0 MiB | +15.8 MiB | −47.6 MiB | ±64 MiB outside bracket | 30/30 | pass |
| `disk.volumes[boot].purgeableBytes` | Foundation important − available (same API) | load | 5601.4 MiB | 5601.5 MiB | +0.0 MiB | +61.6 MiB | ±512.0 MiB | 30/30 | pass |
| `disk.read + write BytesPerSecond` | iostat -d -K, second report (own window) | load | 93408.2 KB/s | 93921.0 KB/s | −6100.3 KB/s | −42938.0 KB/s | ±max(25%, 1 MB/s) | 30/30 | pass |
| `disk.readBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 23594.8 KB/s | 26583.8 KB/s | +4503.1 KB/s | +81836.2 KB/s | ±max(25%, 1 MB/s) | 22/30 | **FAIL** |
| `disk.writeBytesPerSecond` | Δ ioreg IOBlockStorageDriver ÷ Δt (longer window) | load | 52846.9 KB/s | 50609.4 KB/s | −3427.5 KB/s | +104478.9 KB/s | ±max(25%, 1 MB/s) | 29/30 | pass |
| `gpu.utilization` | ioreg IOAccelerator Device Utilization % (same counter, read after) | load | 3.00 pp | 6.00 pp | −6.00 pp | −11.00 pp | ±15.00 pp | 30/30 | pass |
| `gpu.memoryInUseBytes` | ioreg IOAccelerator In use system memory (read after) | load | 1075.8 MiB | 1075.8 MiB | 0.0 MiB | −208.1 MiB | ±max(10%, 32 MiB) | 28/30 | pass |
| `battery.chargeFraction` | pmset -g batt | load | 100.00 pp | 100.00 pp | 0.00 pp | 0.00 pp | ±0.50 pp | 30/30 | pass |
| `battery.isCharging` | pmset -g batt state | load | false | false | — | — | exact | 30/30 | pass |
| `battery.isOnACPower` | pmset -g batt source | load | true | true | — | — | exact | 30/30 | pass |
| `battery.adapterWatts` | pmset -g ac Wattage | load | 68.00 W | 68.00 W | 0.00 W | 0.00 W | ±0.00 W | 30/30 | pass |
| `battery.cycleCount` | ioreg AppleSmartBattery CycleCount | load | 211 | 211 | 0 | 0 | ±0 | 30/30 | pass |
| `battery.systemPowerWatts` | ioreg SystemPowerIn (battery gauge, ~60 s average; not independent) | load | 23.73 W | 23.25 W | +1.23 W | +10.36 W | ±max(35%, 1.5 W) | 28/30 | pass |
| `battery.timeRemainingSeconds state on AC` | pmset: on AC, no discharge | load | unavailable | unavailable | — | — | exact | 30/30 | pass |
| `thermal.cpuTemperatureCelsius` | internal: between its P and E cluster averages | load | 80.8 °C | 78.9 °C | 0.0 °C | 0.0 °C | inside bracket | 30/30 | pass |
| `thermal.sensors[Hottest core sensor]` | internal: ≥ CPU average | load | 97.1 °C | 80.8 °C | 0.0 °C | 0.0 °C | ≥ CPU figure | 30/30 | pass |
| `thermal.gpuTemperatureCelsius` | internal: equals its GPU sensor row | load | 66.0 °C | 66.0 °C | 0.0 °C | 0.0 °C | ±0.0 °C | 30/30 | pass |
| `thermal.sensors[].celsius (plausible)` | plausibility: 15–105 °C | load | 70.8 °C | 60.0 °C | 0.0 °C | 0.0 °C | 15–105 °C | 180/180 | pass |
| `thermal.fans[].rpm (inside its range)` | internal: 0 (stopped) or SMC min −10% … max +2% | load | 2405.4 rpm | 2405.4 rpm | 0.0 rpm | 0.0 rpm | inside range | 60/60 | pass |
| `text: cpu.total` | same value in --json, formatted with the engine's Format | load | 74 | 74 | 0 | −1 | ±5 printed point(s) | 30/30 | pass |
| `text: memory.percent` | same value in --json, formatted with the engine's Format | load | 83 | 83 | 0 | 0 | ±1 printed point(s) | 30/30 | pass |
| `text: battery.percent` | same value in --json, formatted with the engine's Format | load | 100 | 100 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: battery.health` | same value in --json, formatted with the engine's Format | load | 90 | 90 | 0 | 0 | ±0 printed point(s) | 30/30 | pass |
| `text: memory.total` | same value in --json, formatted with the engine's Format | load | 18 GB | 18 GB | — | — | exact | 30/30 | pass |
| `text: memory.pressure` | same value in --json, formatted with the engine's Format | load | warning | warning | — | — | exact | 30/30 | pass |
| `text: battery.cycles` | same value in --json, formatted with the engine's Format | load | 211 | 211 | — | — | exact | 30/30 | pass |
| `text: battery.adapter` | same value in --json, formatted with the engine's Format | load | 68.0 | 68.0 | — | — | exact | 30/30 | pass |
| `text: disk.total` | same value in --json, formatted with the engine's Format | load | 460 GB | 460 GB | — | — | exact | 30/30 | pass |
| `text: memory.used` | same value in --json, formatted with the engine's Format | load | 15257.6 MiB | 15235.0 MiB | +29.3 MiB | +91.0 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `text: memory.swap` | same value in --json, formatted with the engine's Format | load | 2764.8 MiB | 2787.5 MiB | −22.7 MiB | +26.0 MiB | ±80 MiB (rounding + window) | 30/30 | pass |
| `text: disk.free` | same value in --json, formatted with the engine's Format | load | 74649.6 MiB | 74613.9 MiB | −33.1 MiB | +48.7 MiB | ±160 MiB (rounding + window) | 30/30 | pass |
| `process cpu (each process ≥ 1%)` | ps TIME before and after (longer window) | load | 3.10 % of one core | 3.03 % of one core | +0.25 % of one core | −19.92 % of one core | ±2 points (PRD §9) | 649/706 | pass |
| `process cpu (load child)` | proc_pid_rusage of own child (same window ± start-up) | load | 98.38 % of one core | 98.00 % of one core | +0.32 % of one core | +5.52 % of one core | ±2.00 % of one core | 106/120 | **FAIL** |
| `process footprintBytes (3 largest)` | footprint -p (read after) | load | 1174.2 MiB | 1174.0 MiB | −0.3 MiB | −1.5 MiB | ±5% (PRD §9) | 90/90 | pass |
| `process footprintBytes (memory child)` | footprint -p (read after) | load | 513.9 MiB | 514.0 MiB | −0.1 MiB | −0.1 MiB | ±5% (PRD §9) | 30/30 | pass |
| `process footprintBytes (vmmap)` | vmmap --summary Physical footprint | load | 513.9 MiB | 513.9 MiB | 0.0 MiB | 0.0 MiB | ±5% (PRD §9) | 1/1 | pass |
| `owners: Σ cpu of all rows` | host_processor_info busy cores, same window | load | 648.63 % of one core | 810.60 % of one core | −165.54 % of one core | −487.00 % of one core | ±10 points | 0/30 | **FAIL** |
| `owners: attributedCPUFraction` | Σ rows ÷ host busy cores (same window) | load | 80.78 pp | 80.81 pp | −0.33 pp | −1.63 pp | ±5.00 pp | 30/30 | pass |
| `owners: rows + remainder = total` | a remainder row or field for unreadable processes | load | absent | present | — | — | exact | 0/30 | **FAIL** |
| `reference sanity: Σ top per-process %CPU` | host busy cores (top is privileged and sees every process) | load | 574.65 % of one core | 810.60 % of one core | −192.30 % of one core | −487.73 % of one core | ±(15% + 10 points) | 2/30 | **FAIL** |
| `presentation: largest owner CPU vs system CPU as printed` | an owner never shows more than the whole Mac | load | 531.54 pp | 74.06 pp | +444.07 pp | +553.19 pp | owner ≤ system | 0/30 | **FAIL** |
| `owners: energy rank vs top POWER` | top -stats power summed per owner (relative) | load | 0.918 | 1 | −0.082 | −0.192 | Spearman ρ ≥ 0.7 | 30/30 | pass |
| `owners: printed 0.0 W while top POWER ≥ 5` | a consumer top ranks is not shown as zero | load | 1 | 0 | +1 | +2 | none | 3/30 | **FAIL** |
| `owners: cpu of owner holding load children` | Σ proc_pid_rusage of the children (lower bound) | load | 531.54 % of one core | 392.11 % of one core | 0.00 % of one core | +45.13 % of one core | ≥ children − 5 points | 27/30 | pass |
| `owners: energy of owner holding load children` | Σ ri_energy_nj of the children (lower bound) | load | 8.69 W | 6.68 W | 0.00 W | 0.00 W | ≥ children − 10% | 30/30 | pass |
| `thermal.cpuTemperatureCelsius rises under load` | plausibility: load median − idle median ≥ 3 °C | across phases | 9.3 °C | 3.0 °C | 0.0 °C | 0.0 °C | ≥ 3 °C | 1/1 | pass |
| `thermal.cpuTemperatureCelsius idle stability` | standard deviation over idle rounds | across phases | 3.9 °C | 0.0 °C | +3.9 °C | +3.9 °C | ≤ 4 °C | 1/1 | pass |
| `battery.systemPowerWatts rise vs load children energy` | Σ ri_energy_nj of load children (per-process counter) | across phases | 7.65 W | 6.68 W | 0.00 W | 0.00 W | rise ≥ 80% of children | 1/1 | pass |


</details>


## 3. Defects, most misleading first

Each defect gives what is wrong, the evidence (commands and real output from this Mac), the size of the error, where in the code it comes from, and a fix in words. "Check" names the `sightglass-verify` row that fails now and will pass once it is fixed. Unless stated, the code references are to `112fc73`; every defect below was present at `07a46eb` too.

### D1. The CPU owner list does not add up to the CPU figure above it, uses a different base, and the gap is explained wrongly

**What is wrong.** Three things together:

1. The headline CPU figure (menu bar, CPU panel, `sightglass vitals`) is a share of **all 11 cores**. The owner rows directly under it (CPU panel, Overview, `sightglass top`) are a share of **one core**. An owner can therefore read several times the whole Mac's figure.
2. The rows cover only processes Sightglass could read in both sweeps. Nothing in the list, the JSON or the app carries the rest; the main window even says "One owner per process, so the rows add up to the total" (`Sources/SightglassUI/Window/OverviewView.swift:73`), which is false.
3. The only hint, "N% of CPU activity attributed … System and other users' processes need the optional helper", blames the whole gap on unreadable processes. Part of it is processes that **exited inside the window**, which no helper would recover: `top`, which is privileged and sees every process, also misses them.

**Evidence.**

From run 4 (`112fc73`): `owners: Σ cpu of all rows` median 352% of one core against 443% busy cores from `host_processor_info` over the same window (idle), 682% against 893% (load); `presentation: largest owner CPU vs system CPU as printed` median owner 140% beside a system figure of 42% (idle), 458% beside 86% (load), 0 of 30 rounds in tolerance. `top` (privileged) summed to 72–89% of busy cores in the same windows, so part of the gap is processes that exited, not unreadable ones.

Across the runs (median of 30 rounds, busy cores from `host_processor_info` over the same window):

| Run | Commit | Attributed, idle | Attributed, load | Not in any row, idle | Not in any row, load |
|---|---|---|---|---|---|
| 1 | `07a46eb` | 58.9% | 80.8% | 141% of one core | 166% |
| 4 | `112fc73` | 77.8% | 85.6% | 83% | 131% |

**Size.** In the idle phase 41% of the CPU the Mac did was in no row at all (about 1.4 cores); under load 19%. The largest owner was printed at up to 15× the system figure in the same window.

**Where.** `CPUVitals.total` (`Model/Vitals.swift`, "Share of all cores") against `OwnerUsage.cpu` ("Share of ONE core"); `OwnerAggregator.aggregate` keeps only readable processes present in a sweep and computes `attributedCPUFraction` but no remainder; `TopText.footer` and `CPUPanel.coverage` word the gap; `OverviewView.swift:73` makes the false claim.

**Fix.** Show owners on the same base as the figure they sit under (share of all cores, or show the headline in cores), or at least label both with their base in the same place. Add a remainder row, computed as busy cores minus the sum of the rows, so the list always sums to the total, and name it for what it is ("Other users, system and processes that ended"). Delete or correct the "rows add up" sentence. In JSON, add the remainder as a field.

**Checks:** `owners: Σ cpu of all rows`, `owners: rows + remainder = total`, `presentation: largest owner CPU vs system CPU as printed`.

### D2. "VPN" reads false most of the time while a packet tunnel carries all traffic

**What is wrong.** `tunnelActive` is true only when a `utun`/`ipsec`/`ppp` interface moved more than 1,000 B/s in the last window. With the VPN up but quiet, Sightglass says there is no tunnel.

**Evidence.**

```
$ scutil --nwi | grep 'Network interfaces'
Network interfaces: en0 utun7
$ netstat -rn -f inet | grep utun7 | head -3
default            link#26            UCSIg               utun7
1                  link#26            UCS                 utun7
128.0/1            link#26            UCS                 utun7
```
`sightglass vitals --json`: `"tunnelActive" : false` while utun7 moved < 1 KB/s.

**Size.** In run 1 it read `false` in 21 of 30 idle rounds and 22 of 30 load rounds (run 4: 24 and 20), while `scutil --nwi` listed `utun7` and the tunnel's routes covered 99.6% of IPv4 in every round.

**Where.** `NetworkCalculator.vitals` (`Samplers/Calculators.swift`), the `tunnelActive` expression. No test covers it.

**Fix.** Decide from configuration, not traffic: a tunnel interface that is up with an address and appears in the network service order (`State:/Network/Global/IPv4` and `State:/Network/Interface/<if>/IPv4` in the same `SCDynamicStore` the source already reads, or `scutil --nwi`'s interface list), or unscoped routes through a tunnel that cover the default route or most of the address space. Traffic can be shown beside it, not decide it.

**Check:** `network.tunnelActive`.

### D3. Disk sizes are binary but labelled GB, so they disagree with Finder by 7%

**What is wrong.** `Format.bytes` is used for both memory and storage and divides by 1024³. Activity Monitor uses binary units for memory, so memory matches; Finder, Disk Utility and `diskutil` use decimal units for storage, so every disk figure is about 7% smaller than the one Finder shows, under the same "GB" label.

**Evidence.**

```
sightglass vitals:  Disk      75.1 GB free of 460 GB
diskutil info /:    Container Total Space: 494.4 GB (494384795648 Bytes)
Foundation volumeAvailableCapacityForImportantUsage: 80685238355 bytes (80.7 GB)
```

**Size.** Total 460 GB against Finder's 494.4 GB (−7.0%); free 73.4 GB against 78.8 GB (−6.9%). The menu bar's disk item (`StatusContentBuilder.diskCell`) does the same with a "G" suffix and whole numbers.

**Where.** `Format.bytes` (`Core/Format.swift`), called for volumes in `VitalsText.render`, `DiskPanel`, `StatusContentBuilder.diskCell`.

**Fix.** A storage formatter with decimal units for volumes (and disk I/O totals), keeping binary for memory, as Apple's own apps do.

**Checks:** `presentation: disk free, number shown in GB`, `presentation: disk total, number shown in GB`.

### D4. Measured, non-zero values are printed as zero

**What is wrong.** Several formatters round small measured values down to a zero that looks like a measurement:

- Energy: `Format.watts` prints one decimal, so any owner below 0.05 W shows "0.0 W". Owners using 5–20% of a core on efficiency cores draw a few tens of milliwatts and read "0.0 W" in `sightglass top`, the Power panel and the Overview.
- Network and disk rates: `Format.rate` prints whole KB/s below 1 MB/s, so under 500 B/s reads "0 KB/s".
- Menu bar power: whole watts (`StatusContentBuilder`, `"\(Int(w.rounded()))"`), so under 0.5 W reads "0 W" and 14.3 W reads "14 W" where the panel says "14.3 W".
- Menu bar disk: `"\(Int(gb.rounded())) G"`, so under 0.5 GiB free reads "0 G", the one moment the number matters most.
- Overview panel owners: `"%.0f"`, so 0.4% reads "0%".

**Evidence.**

```
$ sightglass top
Pingoo   app   20.0%  142 MB   0.0 W ...
Format.watts(0.03) == "0.0";  Format.rate(bytesPerSecond: 300).text == "0 KB/s"
```

**Size.** In run 1, an owner that `top` ranked at ≥ 5 (its `POWER` column, which on this macOS equals %CPU) was printed "0.0 W" in 25 of 30 idle rounds and 27 of 30 load rounds. Absolute error is small (tens of milliwatts), but a monitor whose point is attribution tells the user that a busy process costs nothing.

**Where.** `Format.watts`, `Format.rate` (`Core/Format.swift`); `StatusContentBuilder` (power and disk cells); `OverviewPanel` owner rows.

**Fix.** Never round a measured non-zero value to zero: show two significant figures below 1 W ("0.03 W") or "< 0.1 W"; show bytes per second below 1 KB/s or "< 1 KB/s"; one decimal for watts in the menu bar below 10 W; "< 1 G" for disk.

**Checks:** `owners: printed 0.0 W while top POWER ≥ 5`, `presentation: 0.03 W prints as`, `presentation: 300 B/s prints as`.

### D5. Battery health disagrees with System Settings by 3 points

**What is wrong.** `healthFraction` is `AppleRawMaxCapacity ÷ DesignCapacity`. System Settings and System Information report "Maximum Capacity" from a different figure.

**Evidence.**

```
sightglass vitals:            health 90% · 211 cycles
system_profiler SPPowerDataType: Maximum Capacity: 93%   Cycle Count: 211
ioreg AppleSmartBattery:       AppleRawMaxCapacity 5616, NominalChargeCapacity 5768, DesignCapacity 6249
```

**Size.** 90% shown against 93% in System Settings (−3.1 points), on a battery the user will compare with System Settings first.

**Where.** `SystemBatterySource.readBattery` (`Samplers/System/SystemBatterySource.swift`). No test.

**Fix.** Use `NominalChargeCapacity ÷ DesignCapacity` (92.3% here, the closest of the gauge's capacities to Apple's 93%; Apple's exact rounding is not public), or read the same "Maximum Capacity" figure System Information shows; label the source in the help text, and test it against `system_profiler` on a fixture.

**Check:** `battery.healthFraction` (against `system_profiler`).

### D6. Apps that are not running are listed as consumers

**What is wrong.** A widget or extension process (`.appex` inside an app bundle) is charged to its app and shown as that app ("Weather", "ExpressVPN", "CleanMyMac_5") with the app's name and icon, although the app itself is not running.

**Evidence.** `sightglass-verify` compares each owner of kind app with `ps`: in both runs, 15 owners had no process running from their app's `Contents/MacOS/` (only extensions):

Stocks, News, Happ, Weather, Photos, FindMy, Clock, ExpressVPN, Batteries, Calendar, Gemini, Reminders, Stats, PressAndHold, CleanMyMac_5 (each only a `.appex` process running).

**Size.** 15 rows that name apps the user has not opened. Their CPU and memory are small, but each row is a false statement about what is running.

**Where.** `OwnerClassifier.appOwner` (`Attribution/OwnerClassifier.swift`), which folds by bundle path and responsible process without checking whether the app's own executable runs.

**Fix.** When the app's main executable is not running, name the row after the extension ("Weather widget") or group such processes under "Widgets and extensions"; keep folding into the app while the app runs.

**Check:** `owners: apps shown that are not running`.

### D7. "Free" memory is a remainder that is several times the kernel's free memory

**What is wrong.** `freeBytes` is `hw.memsize − used − cached`. About 0.6 GB of physical memory is in no page queue the kernel reports (39,000 pages here), and it all lands in "free". The memory panel's composition bar and legend show it as free.

**Evidence.**

Run 4 idle: Sightglass `freeBytes` median 886 MiB, `vm_stat` free + speculative 342 MiB; load 715 against 178 MiB. `vm_stat` page queues sum to about 1,140,000 of the 1,179,648 pages in `hw.memsize`.

**Size.** Median 710 MiB shown against 167 MiB free + speculative in `vm_stat` (+535 MiB, 4.2×) in the idle phase; the same under load.

**Where.** `MemoryCalculator.vitals` (`Samplers/Calculators.swift`), `let free = c.totalBytes > used + cached ? …`. The unit test (`CalculatorTests`) asserts this formula, so it passes.

**Fix.** Free = (`free_count` + `speculative_count`) × page size, as `vm_stat` and `memory_pressure` count it; show the unaccounted remainder as its own segment ("Other, not reported by macOS") so the bar still adds up, or leave "free" out as Activity Monitor does.

**Check:** `memory.freeBytes`.

### D8. Ports: one listener is shown once per address, and other users' listeners are hidden for the wrong reason

**What is wrong.**

1. A process listening on one port on several addresses gets one row per address (the dual-stack merge only covers the wildcard address).
2. Listeners of other users' processes are missing, and the footnote says they "need elevated access to see". `netstat -anv`, run unprivileged from Terminal, lists them with their process name and pid.

**Evidence.**

```
$ sightglass ports
 1082  tcp  127.0.0.1 (local only)  73124  MacPacketTunnel ...
 1082  tcp  192.168.1.20            73124  MacPacketTunnel ...
 1082  tcp  ::1 (local only)        73124  MacPacketTunnel ...
 5432  tcp  127.0.0.1 (local only)   1108  postgres ...
 5432  tcp  ::1 (local only)         1108  postgres ...
$ netstat -anv | grep LISTEN   (Terminal, unprivileged; listed, not in sightglass ports)
tcp4  127.0.0.1.53     ... ir.pingoo.helper:21939
tcp4  127.0.0.1.29754  ... vpnagentd:789
tcp4  127.0.0.1.8021   ... launchd:1
```

**Size.** At the time of the evidence, 24 rows for 21 listeners; 3 listeners of other users not shown (a DNS proxy on 127.0.0.1:53, `vpnagentd` and `launchd`).

**Where.** `SystemPortSource.listeningPorts` (`Samplers/Ports.swift`) merges only `0.0.0.0`/`::`; it walks file descriptors of readable processes only. The wording is in `Commands.ports`.

**Fix.** One row per (protocol, port, pid) with the addresses listed in it ("127.0.0.1, ::1, 192.168.1.20"). For other users' listeners, read the TCP control-block list (`net.inet.tcp.pcblist_n`, what `netstat` uses), which carries the owning pid, or reword the footnote. Note: on this Mac a process started from an unsigned command-line tool saw no sockets at all in that list, so check what the app sees before relying on it.

**Checks:** `ports: rows per listening (pid, port)`, `ports: load child on 127.0.0.1 and ::1, same port`.

### D9. Partial sums are labelled as measured

**What is wrong.** Three places add up readings and call the result measured even when part of it is missing:

- `TopN.sum` (the "Other" row): sums the available readings and returns `.measured` if any was available.
- `CPUCalculator.vitals`: a core whose counter went backwards is dropped from that sample's total, and the total stays `.measured`.
- `DiskPanel` owner rows: `(read ?? 0) + (write ?? 0)` shown as `.measured`.

**Evidence.** Deterministic checks in `sightglass-verify` against the engine's public functions:

```
presentation: Other row = measured 0.5 + unavailable   → measured   (expected estimated)
presentation: CPU total with one core reset             → measured   (expected estimated)
```

`Sources/SightglassUI/Panel/DiskPanel.swift` adds read and write with `?? 0` before `Shown.rate(.measured(...))`.

**Size.** Rare in practice (it needs an unavailable part), but it breaks the product's own rule that a number is measured, estimated or unavailable.

**Fix.** Return `.estimated` when any part is unavailable, and `.unavailable` when all are; in the disk panel use `Reading.combined`.

**Checks:** `presentation: Other row = measured 0.5 + unavailable`, `presentation: CPU total with one core reset`.

### D10. App figures that differ from the CLI for the same value

Checked by reading the code against the CLI's formatters (a second reader did the same independently; only findings confirmed by hand are listed):

- Owner CPU in the CPU panel and Overview window: one decimal below 10%, none above (`"%.1f"` / `"%.0f"`), against the CLI's one decimal always; 23.4% shows "23%" in the app and "23.4%" in the CLI.
- Adapter: "68 W" in the Power panel against "68.0 W" in the CLI; and when the reading is unavailable the panel says "Not connected" (`PowerPanel.swift:134`), which is a claim, not a dash.
- Estimated marks: fan speeds and the SSD temperature lose their "≈" in the panels.
- Fixed at `112fc73`: at `07a46eb` the network menu bar item dropped its unit (`cell.unit = ""`), so "↓ 340" (KB/s) and "↓ 4.2" (MB/s) looked alike; the newest commit draws units always.

**Fix.** Route every figure through the shared `Format` functions; show a dash for an unavailable adapter reading.

### D11. Code documentation that says something else than the code

- `NetworkVitals.downBytesPerSecond`: "Sum over physical and tunnel interfaces"; the code sums `en*` physical interfaces only (correctly, as tunnel bytes also cross a physical interface).
- `ThermalVitals.cpuTemperatureCelsius`: "Hottest CPU die sensor"; the code averages every core sensor and lists the hottest separately.
- `docs/capabilities.md`: "Only 'normal' was seen" for memory pressure; it was "warning" through most of this audit, and Sightglass reported it correctly.

These matter because the JSON is documented by these comments.

### D12. The process window loses processes that exit, and one command uses a different clock

- A process that exits between two sweeps is dropped: its CPU time in the window is lost. This is part of D1's gap and is not stated anywhere.
- `sightglass top --processes` measures elapsed time with `ContinuousClock`, which keeps counting through sleep; the engine uses `CLOCK_UPTIME_RAW`, which does not. A window that spans a sleep would dilute that command's figures and no others.

**Fix.** Keep the last counters of processes seen in the previous sweep and, when one is gone, account its last known time (or report it in the remainder); use the engine's clock in the command.

### D13. JSON dates have whole seconds

`JSONEncoder.dateEncodingStrategy = .iso8601` drops fractional seconds. A 1 Hz series cannot be placed from its own timestamps, and `machine.bootTime` is truncated (−0.46 s here against `kern.boottime`). The history export the PRD plans will inherit this.

**Fix.** A formatter with `.withFractionalSeconds`, or epoch seconds as a number.

**Checks:** `presentation: JSON timestamp resolution`, `machine.bootTime`.

### D14. (Newest code only, not measured) Disk "available" can double-count purged space for up to five minutes

At `112fc73`, `SystemDiskSpaceSource` reads free space every time but the purgeable part only every five minutes, and computes available = current free + cached purgeable. When macOS purges caches, free rises at once while the cached purgeable figure stays, so available is overstated by the purged amount until the next refresh. The CLI reads fresh each run and cannot show it; only the long-running app can. This was found by reading the code; it was not reproduced, because purging on demand needs the system to be short of space.

**Fix.** Store the important-usage figure itself, not the purgeable difference, or cap available at the last important-usage reading plus any decrease in used space.


## 4. Definitions

How each figure is defined in the code at `07a46eb`, and whether that definition is right. "Right" means it matches the reference tool or the system app a user would compare with, and the code computes it from raw counters, not from rounded values. **Wrong** means a user comparing with the system's own app or tool sees a different number, or the code's own documentation says something else. **Undocumented** means the behaviour is defensible but not written down anywhere a user or JSON consumer would find it.

Common to every rate: the window is the time between two samples (1 s for vitals by default, 2 s for `sightglass top`), divided by elapsed time measured on `CLOCK_UPTIME_RAW` (`SystemClock`), never the nominal interval. That clock stops while the Mac sleeps, as the counters do. The first sample of every rate is unavailable ("Waiting for a second sample"), never zero. A counter that goes backwards makes that rate unavailable for one sample. A gap of more than 5 intervals starts a new window. Text rounding happens only at display time (`Format`, `Text`); no stored value is derived from a rounded one (checked: `Calculators.swift`, `OwnerAggregator.swift`, `TopN.swift`).

| Figure | Unit and base | Window and clock | Rounding shown | First sample · wrap · sleep | Verdict |
|---|---|---|---|---|---|
| CPU total, user, system, idle | Fraction of **all** cores' ticks (nice counted as user). 100% = all 11 cores busy | Vitals window; ratio of `host_processor_info` ticks (1/100 s), so the clock does not matter | Whole percent (`Format.percent`, rounds half up) | Unavailable · a core whose 32-bit tick counter goes backwards is dropped from that sample, but the total stays "measured" · ticks stop in sleep, ratio unaffected | **Right** as a number; the base differs from the owner rows beside it (D1) |
| Per-core use | Fraction of that core | Same | Bars; whole percent | Same | Right |
| P / E cluster average | Unweighted mean of the cluster's cores | Same | Whole percent | Same | Right (cores have equal tick counts, so this equals the tick-weighted mean) |
| Cluster frequency | Hz | — | — | Always unavailable ("Not read yet") | Right: shown as a dash |
| Load average | Run-queue average, 1/5/15 min | Kernel's own exponential averages (`getloadavg`) | 2 decimals | — | Right |
| Memory used, app, wired, compressed, cached | Bytes, **binary** (GiB printed as "GB"), as Activity Monitor | Instant (`host_statistics64`) | 1 decimal below 100 GB; whole MB below 1 GB | — | Right: app = internal − purgeable, cached = external + purgeable, used = app + wired + compressor, matching Activity Monitor |
| Memory free | `hw.memsize` − used − cached | Instant | as above | — | **Wrong / undocumented**: includes ~0.6 GB that is in no page queue; the kernel's free + speculative pages are 5–10× smaller (D7) |
| Memory used % | used ÷ `hw.memsize` | Instant | Whole percent | — | Right |
| Memory pressure | `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical | Instant | Word | — | Right (it was "warning" for much of this audit; capabilities.md had only seen "normal") |
| Swap used, total | `vm.swapusage`, binary | Instant | 1 decimal | — | Right |
| Swap growth | Δ swap used ÷ Δt | Vitals window (1 s) | — | Unavailable first | Undocumented: a 1-second difference of a value that moves in 1 MiB steps; the PRD's "growth rate" implies a longer window |
| Compressed original size, ratio | `total_uncompressed_pages_in_compressor` × page | Instant | — | — | Right |
| Page-ins, page-outs, swap-ins, swap-outs per second | Δ 64-bit counters ÷ Δt | Vitals window | — | Unavailable first | Right |
| Network rates, per interface and total | Bytes/s, **decimal** (KB/s = 1000 B/s), from 64-bit `IFMIB_IFDATA` | Vitals window, `CLOCK_UPTIME_RAW` | Whole KB/s below 1 MB/s (so < 500 B/s prints "0 KB/s"); 1 decimal MB/s | Unavailable first · a decreasing counter makes that interface unavailable and the total "estimated" | Right as numbers. The total counts only `en*` interfaces; the doc comment on `NetworkVitals.downBytesPerSecond` says "physical and tunnel interfaces" (**wrong documentation**) |
| Interface totals | Bytes since boot | Instant | — | — | Right (exactly bracketed by `netstat -ib`) |
| Primary interface, router, DNS | Strings from `SCDynamicStore` `State:/Network/Global/IPv4` and `/DNS` | Cached 3 s | — | — | Right |
| VPN indicator (`tunnelActive`) | Any `utun`/`ipsec`/`ppp` interface moving > 1,000 B/s in the window | Vitals window | — | — | **Wrong**: traffic-based, so it reads "no VPN" whenever the tunnel is quiet (D2) |
| Disk total, available, purgeable | Bytes; available = `volumeAvailableCapacityForImportantUsage` (what Finder calls available), purgeable = that − `volumeAvailableCapacity`. Printed in **binary** units labelled "GB" | 30 s tier in the app; once per CLI run | 1 decimal below 100 GB | — | **Wrong unit**: Finder and `diskutil` use decimal GB, so "460 GB" is Finder's "494.38 GB" (D3) |
| Disk read, write rates | Bytes/s, decimal, summed over every `IOBlockStorageDriver` | Vitals window | As network | Unavailable first | Right; `iostat` prints MiB/s, so its numbers are 4.9% smaller for the same rate |
| GPU utilisation | `Device Utilization %` from the driver | The driver's own averaging, not documented | Whole percent | — | Undocumented window (the value is the driver's; Sightglass does not average it) |
| GPU memory in use | `In use system memory`, binary | Instant | 1 decimal | — | Right |
| Battery charge | `IOPSCopyPowerSourcesInfo` current ÷ max | Instant | Whole percent | — | Right (matches `pmset`) |
| Battery health | `AppleRawMaxCapacity` ÷ `DesignCapacity` | Instant | Whole percent | — | **Wrong**: System Settings' "Maximum Capacity" is 93% where this prints 90% (D5) |
| Cycle count, adapter watts | `CycleCount`; `AdapterDetails.Watts` | Instant | Integer; 1 decimal | — | Right |
| Time remaining, time to full | IOPS minutes × 60 | macOS's estimate | Duration | Unavailable on AC / while estimating | Right: unavailable, not 0, on AC |
| System power | SMC `PSTR`, watts; falls back to the gauge's 60-s `SystemLoad` as an estimate | Instant | 1 decimal (CLI, panels); whole watts (menu bar) | — | Not independently checkable. Menu bar rounding hides < 0.5 W as "0 W" (D4) |
| CPU temperature | Mean of every plausible `Tp*` and `Te*` SMC key | Sensor tier (5 s) | Whole °C | — | Value is as the code intends; the doc comment on `ThermalVitals.cpuTemperatureCelsius` says "Hottest CPU die sensor" (**wrong documentation**) |
| GPU temperature, sensor rows, fans | SMC `Tg*` mean; `F<n>Ac` rpm with `Mn`/`Mx` | Sensor tier | Whole °C; thousands-grouped rpm | — | No reference; internally consistent |
| Thermal state | `ProcessInfo.thermalState` | Instant | Word | — | Right |
| Per-process CPU | Δ (`ri_user_time` + `ri_system_time`), mach units converted, ÷ elapsed. Share of **one** core | Process window (2 s CLI; 2 or 5 s app). `top --processes` measures elapsed with `ContinuousClock`, which keeps counting through sleep; the engine uses `CLOCK_UPTIME_RAW` | CLI 1 decimal; panels 1 decimal below 10%, none above | A process that starts inside the window is counted from zero; one that exits inside it is lost | Right within ±2 points; clock inconsistency and lost exits are **undocumented** |
| Per-process footprint | `ri_phys_footprint`, binary | Instant | Whole MB / 1 decimal GB | — | Right (matches `footprint` and `vmmap`) |
| Per-owner CPU, memory, disk, wakeups | Sums of the per-process figures of readable processes | Process window | As above | First sweep: no attribution at all | Right as sums. The rows do not add up to the CPU total and the remainder is not a row (D1) |
| Per-owner energy | Σ Δ `ri_energy_nj` ÷ elapsed, watts | Process window | 1 decimal: anything below 0.05 W prints "0.0 W" | — | Right as a number; the display turns measured non-zero values into zero (D4) |
| Attributed share | Σ owner CPU ÷ (CPU total × core count) over the process window | Process window | Whole percent | — | Right (within 1 point of the reference) |
| Uptime | `timestamp − kern.boottime`, wall clock, includes sleep | — | Two units ("13 h 2 m") | — | Right (matches `uptime`) |
| JSON `timestamp`, `machine.bootTime` | ISO 8601 | — | **Whole seconds** | — | Undocumented: a 1 Hz series cannot be placed in time from its own timestamps; `bootTime` is truncated by up to 1 s (D13) |
| Own cost | Share of one core, footprint, watts of the monitor's own process | Sensor tier (5 s) | 1 decimal | Unavailable first | Right; the CLI's figure is the command's own process, and says so |


## 5. What could not be checked, and why

| Item | Why | What was done instead |
|---|---|---|
| Temperatures and fan speeds | No unprivileged reference exists (`powermetrics` needs `sudo`; nothing may be installed) | Internal consistency (CPU figure between its cluster averages, hottest ≥ average, GPU figure equals its sensor row, fan inside 0 or its SMC limits), plausible range, idle stability, and a rise under load. **This is not an independent check.** |
| System power (SMC `PSTR`) | Same: `powermetrics` needs `sudo`. The battery gauge's `SystemPowerIn` is a ~60-second average | Compared with the gauge with a wide tolerance, and the rise under load compared with the load children's own energy counters |
| Per-process energy as an absolute number | No unprivileged tool reports per-process watts. `top`'s `POWER` column equals `%CPU` for every process on this macOS except `kernel_task` (see the fixture `top-procs.txt`), so it is a CPU proxy, not an energy reference | Rank agreement with `top`'s column, and the load children's energy read directly with `proc_pid_rusage` |
| GPU utilisation | The only unprivileged source is the driver's own `PerformanceStatistics`, which Sightglass reads | Compared with the same counter at the read instant and over the stated window (G1); a consistency check, not an independent one |
| Activity Monitor's and Finder's windows | Reading another app's window needs assistive access, which was not granted | Activity Monitor's published definitions applied to `vm_stat`; Finder's figure is `volumeAvailableCapacityForImportantUsage`, read through Foundation |
| Sleep and wake | Sleeping the Mac during the audit was out of bounds | Code analysis only (definitions table). One risk is noted: rates divide by `CLOCK_UPTIME_RAW`, which stops in sleep, so bytes moved while the clock is stopped (for example a hibernation image written at sleep entry) would appear as a spike in the first rate after wake. Untested |
| Counter wrap | 32-bit CPU ticks wrap after about 497 days of one state; cannot be reached | Code analysis, plus a deterministic check of the calculator with a reset core |
| Battery on discharge | The Mac stayed on AC with a full battery | Time remaining is unavailable on AC, as it should be; discharge figures are untested |
| Memory pressure "critical", thermal states other than nominal | Not reached; pushing the Mac there was out of bounds | "warning" was seen and matched `sysctl` |
| Other users' listening ports, inside the tool | A process started by `sightglass-verify` sees no internet sockets in `netstat -anv` (the same command run from Terminal sees all of them) | Compared by hand from Terminal (D8) |
| The menu bar app at run time | The app was not launched for this audit; screenshots in `docs/screenshots` were not used as evidence | Its formatters were read and checked against the CLI's (D4) |
| Self-cost of the app | Measured by the builders' `scripts/measure-overhead.sh`, which needs the app running | Not audited |
| Chips other than M3 Pro | Not available | None |
| Cluster frequency | No unprivileged frequency tool exists | Since 2026-11-30: the kernel's cycle counters of the verifier's own busy children (G4); valid only while they keep the cluster busy, so idle-phase frequency is not checked |
| Per-app network for other apps | No unprivileged per-process byte counter the verifier can read reliably (its children see no sockets in `netstat`) | Since 2026-11-30: the verifier's own loopback transfer against the `lo0` counter |
| The quiet full run of the 2026-11-30 checks | The Mac was saturated by other builds | Smoke rounds only; the run is owed |


## 6. Decisions made during the audit

1. **The CLI stands in for the engine.** `sightglass vitals`, `top`, `top --processes` and `ports` run the same `Sampler`, sources and calculators as the app, so measuring the CLI measures the engine. The app's own formatting was audited by reading the code, not by running it.
2. **Sightglass's JSON is parsed independently** (`JSONSerialization`), not with the engine's `Codable` types, so an encoding mistake cannot hide behind a matching decoder. The engine is linked only to call its public `Format`, `TopN` and `CPUCalculator` in the presentation checks.
3. **The CPU reference is interpolated to Sightglass's window** from a 10 ms tick recorder, because no reference tool can be started at exactly the same instant. The window is placed from the command's start and exit times, since the JSON timestamp has whole seconds.
4. **Slow values are bracketed** by reads before and after, instead of a single read with a wide tolerance; this keeps tolerances tight (64 MiB of 18 GB) without false failures.
5. **Load was sized down** from what the task suggested for memory: 512 MiB rather than 1 GiB, because memory pressure was already "warning" with 2.8 GB of swap in use and the Mac was in use by other sessions. Four busy children, 40 MiB/s of disk writes and 50 MiB/s of loopback traffic were enough to move every figure. All load ran in the tool's own children and a temporary folder; both were removed (the tool checks the folder is gone).
6. **Pass rule:** 90% of rounds in tolerance and the median in tolerance. A stricter "every round" rule would fail checks whose reference is a different window (`top`, `iostat`) for reasons that are not Sightglass's.
7. **Checks that show a defect fail now** (exit status 1) and are written so they pass once the defect is fixed; none of them depend on this Mac's particular apps except the counts they report.
8. **Fixtures were sanitised**: host name, user name, Wi-Fi MAC address, LAN addresses, battery and adapter serial numbers, and the VPN server address were replaced; process names were kept because the parsers depend on their shape.
9. **`netstat` is never run with `-p`** inside the tool (it prints nothing through Foundation's `Process`), and the every-user port comparison is done from Terminal, because the tool's children see no internet sockets in `netstat` at all.
10. **The brief said Xcode is not installed**; `/Applications/Xcode.app` is present and `xcode-select` points to it. SwiftPM was used for everything; `xcrun llvm-cov` from that Xcode produced the coverage report.
11. **Two code bases.** `origin/main` moved four commits (`d5b6ac8`…`6c3069b`) during the audit, touching the disk, network and process sources. The full run was repeated on the newest `origin/main`; where results differ, both are given.
12. **The app-formatter review used a second reader** with no access to the measurements; every finding from it that this report uses was checked against the code by hand, and the ones that could not be confirmed were left out.

