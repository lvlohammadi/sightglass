# Sightglass M0 hardware spike: findings

Machine: MacBook Pro `Mac15,6` (`hw.targettype` J514s), Apple M3 Pro, 18 GB, macOS 27.2.1 (26B131), Swift 6.4.2, SwiftPM only.
Process: unprivileged (uid 502), unsandboxed, built by `swift build`. No entitlements.
Date of runs: 2026-11-28. Everything below was seen in output from this machine.

Run it:

```
cd Spikes/hardware
swift build -c release
.build/release/hwspike                 # every probe (about 4 minutes, mostly the spaced benchmarks)
.build/release/hwspike cpu memory      # named probes: facts cpu memory network battery gpu hid smc ioreport rusage thermal disk fast
.build/release/hwspike netwrap power load gpuload ioscan   # longer experiments, only when named
```

`sample-output.txt` is one complete default run. Costs are wall time from `ContinuousClock`, 200 to 1000 iterations, mean in microseconds. "CPU" is process user+system time from `getrusage` for the same iterations.

## Corrections to the brief

1. **This Mac has 11 cores, not 12: 6 efficiency + 5 performance.** `hw.ncpu` = 11, `hw.perflevel0` = Performance, 5 CPUs, `hw.perflevel1` = Efficiency, 6 CPUs.
2. **Efficiency cores are the LOW indices.** cpu0 to cpu5 are E, cpu6 to cpu10 are P. `perflevel0` being "Performance" does not mean index 0 is a P core.
3. **`NET_RT_IFLIST2` does not give real 64-bit counters to this process.** Byte counters are truncated to 32 bits and rounded down to 1024. A different sysctl gives exact 64-bit values (item 3).
4. **Battery temperature is no longer in `AppleSmartBattery`.** It is available from HID and SMC.
5. **`AppleRawMaxCapacity` and `DesignCapacity` moved** under the `BatteryData` sub-dictionary.
6. **`PowerTelemetryData` refreshes once every 60 s** (on AC, battery full). It is not a live power reading. SMC `PSTR`/`PDTR` update every second.
7. **PRD expectation confirmed:** IOReport CPU, ANE and DRAM energy are frozen; `GPU Energy` advances. CPU and GPU residency (frequency, utilisation) still works.
8. Several SMC keys named in the brief do not exist here: `Tp01`, `Tf04`, `Tg0f` return SMC result 132 (key not found).

## 1. Summary table

| Source | Works | Cost per sample | Notes |
|---|---|---|---|
| 1. `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` | Yes | 4.7 us (11 cores) | Ticks at 100 Hz, UInt32. Must `vm_deallocate` the array each call. |
| 1. `host_statistics(HOST_CPU_LOAD_INFO)` | Yes | 0.5 us | Sum of all cores. |
| 1. `getloadavg` | Yes | 0.4 us | |
| 1. Core to cluster map (`IODeviceTree:/cpus`, `cluster-type`) | Yes | 153 us, one-off | cpu0-5 = E, cpu6-10 = P. Confirmed by QoS load test. |
| 1. `hw.perflevelN.*` sysctls | Yes | not benchmarked, one-off | |
| 2. `host_statistics64(HOST_VM_INFO64)` | Yes | 0.5 us | Page size 16384. |
| 2. `vm.swapusage` | Yes | 0.6 us | `xsw_usage`. |
| 2. `kern.memorystatus_vm_pressure_level` | Yes | 1.2 us | Read 1 (normal). |
| 2. `kern.memorystatus_level` | Yes | 1.2 us | Readable; 48 to 58 during runs. |
| 2. `DispatchSource.makeMemoryPressureSource` | Created; no event seen | n/a | Fires only on a level change. None happened, so delivery is NOT proven. |
| 2. Activity Monitor formula | Not verified against the app | n/a | Assistive access denied to `osascript`. Checked against `top` and `vm_stat` only. |
| 3. `getifaddrs` `AF_LINK` `if_data` | Yes, 32-bit | 769 us | Slow. Bytes rounded down to 1024. |
| 3. sysctl `NET_RT_IFLIST2` `if_msghdr2` | Yes, but NOT 64-bit | 82 us (26 interfaces) | Bytes truncated to 32 bits and rounded down to 1024. Packets exact. |
| 3. sysctl `IFMIB_IFDATA` `ifmibdata` | **Yes, exact 64-bit** | **0.5 us per interface**, 15 us for all 26 | Use this. |
| 3. Primary interface (SCDynamicStore) | Yes | 92 us wall, 29 us CPU | `en0`. Make it event-driven, not polled. |
| 3. Human names (`SCNetworkInterfaceCopyAll`) | Yes | 2.9 ms, one-off | en0 = "Wi-Fi". |
| 4. `IOPSCopyPowerSourcesInfo` | Yes | 50 us wall, 21 us CPU | Charge, charging, source, time remaining. |
| 4. `AppleSmartBattery` single key | Yes | 3.3 us (number), 12 us (`PowerTelemetryData`) | 8 keys = 62 us. Whole table = 258 us. |
| 4. `PowerTelemetryData` system watts | Yes, but stale | 12 us | Refreshes every 60 s. |
| 4. Battery temperature in `AppleSmartBattery` | **No** | n/a | No key containing "temp" at top level or in `BatteryData`. |
| 4. On-battery behaviour | Not tested | n/a | Machine was on AC, 100 %, for every run. |
| 5. `IOAccelerator` `PerformanceStatistics` | Yes | 20 us | Values change. 99 % under Metal load. |
| 6a. HID temperature sensors | Yes | **1.4 ms wall per sensor** (29 us CPU); 41 ms wall for all 46 (1.3 ms CPU) | 45 of 46 return a value. Blocking IPC. |
| 6b. SMC (fans, temps, power) | Yes, no root | **182 us wall per key** (16 us CPU) | 2424 keys. Fans, 223 plausible temperatures, live watts. |
| 7. IOReport subscription + samples | Yes | 1.4 ms tight, 1.9 ms spaced (lean set) | Setup 45 ms one-off. |
| 7. Energy Model: CPU, ANE, DRAM, per-core | **Frozen** | n/a | 195 of 196 channels have zero delta under load. |
| 7. Energy Model: `GPU Energy` | **Advances** | part of the sample | 0.26 W idle, 16.07 W under Metal load. |
| 7. CPU residency and frequency | Yes | part of the sample | P cluster 4012 MHz average under load. |
| 7. GPU residency and frequency | Yes | 119 us alone | P13 = 99.6 % under load = 1378 MHz. |
| 7b. `proc_pid_rusage` `ri_energy_nj` (own process) | Yes, advances | 0.5 us | Side check: per-process energy is alive. |
| 8. `ProcessInfo.thermalState` | Yes | below 0.1 us | nominal. |
| 8. notify `com.apple.system.thermalpressurelevel` | Yes | 10.7 us wall, 3.9 us CPU | State 0. Only the nominal value was seen. |
| 9. Volume total + available | Yes | 7 us | Same value as `statfs` (0.9 us). |
| 9. `volumeAvailableCapacityForImportantUsage` | Yes, slow | **7.2 ms** | All four keys: 13.9 ms tight, 16.5 ms spaced. |
| 9. `mountedVolumeURLs(skipHiddenVolumes)` | Yes | 5 us | 1 volume (`/`); 9 without the option. |
| 9. `IOBlockStorageDriver` `Statistics` | Yes | 27 us (2 drivers) | Second driver is the empty SD slot. |
| 10. System facts | Yes | 0.8 to 1.4 us each | `hw.cpufrequency` does not exist (errno 2). |
| 11. Combined fast vitals (1+2+3+5) | Yes | **35 us tight, 186 us at 100 ms spacing, 207 us at true 1 Hz** | 0.021 % of one core. Budget is 0.5 %. |

## 2. Recipes

### 1. CPU

Per-core ticks:

```swift
let hostPort: mach_port_t = mach_host_self()          // once; each call hands out a new send right
var cpuCount: natural_t = 0
var info: processor_info_array_t?
var infoCount: mach_msg_type_number_t = 0
host_processor_info(hostPort, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
// info[i * CPU_STATE_MAX + CPU_STATE_USER | _SYSTEM | _IDLE | _NICE], CPU_STATE_MAX = 4
vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
```

- Index is the logical CPU number. Values are `integer_t`; treat as `UInt32` and subtract with `&-`.
- Unit is 1/100 s (`sysconf(_SC_CLK_TCK)` = 100). Measured: each core's four deltas sum to 99 to 102 per second.
- Busy share = (user + system + nice) delta / total delta. `nice` was 0 on every core.

Total: `host_statistics(hostPort, HOST_CPU_LOAD_INFO, ...)` into `host_cpu_load_info_data_t`; `cpu_ticks` is a 4-tuple in the same state order. `HOST_CPU_LOAD_INFO_COUNT` is not imported into Swift: use `MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size`.

Load: `getloadavg(&array, 3)`. Sample: 3.65 4.45 5.54.

Topology:

| Key | Value here |
|---|---|
| `hw.ncpu`, `hw.physicalcpu`, `hw.logicalcpu`, `hw.activecpu` | 11 |
| `hw.nperflevels` | 2 |
| `hw.perflevel0.name` / `.logicalcpu` / `.l2cachesize` | Performance / 5 / 16 MiB |
| `hw.perflevel1.name` / `.logicalcpu` / `.l2cachesize` | Efficiency / 6 / 4 MiB |

Index to cluster: `IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")`, then `IORegistryEntryGetChildIterator(entry, "IODeviceTree", &iter)`. Per child:

- `cluster-type`: `Data`, one ASCII byte plus NUL, `"E"` or `"P"`.
- `logical-cpu-id`: number, equals the `host_processor_info` index.
- `logical-cluster-id`: number, 0 = E cluster, 1 = P cluster.

Result: cpu0-5 E (cluster 0, `apple,sawtooth`), cpu6-10 P (cluster 1, `apple,everest`).

Empirical check, per-core busy share from `host_processor_info`:

| Load | cpu0-5 | cpu6-10 |
|---|---|---|
| 4 threads at `.background` QoS | 78 to 85 % | 12 to 31 % |
| 4 threads at `.userInteractive` QoS | 3 to 25 % | 85 to 90 % |

### 2. Memory

```swift
var stats = vm_statistics64_data_t()
var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
withUnsafeMutablePointer(to: &stats) {
    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(hostPort, HOST_VM_INFO64, $0, &count) }
}
var pageSize: vm_size_t = 0; host_page_size(hostPort, &pageSize)   // 16384
```

Fields are page counts. Sample (pages): free 56316, active 300081, inactive 298774, wire 248962, speculative 1225, purgeable 1274, compressor_page_count 236129, external_page_count 207294, internal_page_count 392786. `hw.memsize` = 19327352832.

Formulas (bytes = pages x 16384):

| Activity Monitor term | Formula | Sample |
|---|---|---|
| App Memory | `internal_page_count - purgeable_count` | 5.97 GiB |
| Wired | `wire_count` | 3.80 GiB |
| Compressed | `compressor_page_count` | 3.60 GiB |
| Memory Used | App Memory + Wired + Compressed | 13.38 GiB |
| Cached Files | `external_page_count + purgeable_count` | 3.18 GiB |
| Free | `free_count - speculative_count` | 0.84 GiB |

What was checked, and what was not:

- `internal + external` = `active + inactive + speculative` exactly (600080 = 600080 pages), so the formula equals the common "active + inactive + speculative + wired + compressed - purgeable - external" form.
- `free + active + inactive + wire + compressor` = 17.40 GiB against 18.00 GiB physical. The 0.6 GiB gap is not covered by these counters.
- `top -l 1` printed "3812M wired, 3491M compressor", which matches `wire_count` and `compressor_page_count`. `vm_stat` "Pages free" equals `free_count - speculative_count`.
- **Not compared with the Activity Monitor window.** `osascript` got "not allowed assistive access (-1728)". Run `hwspike memory` beside Activity Monitor to confirm by eye.

Swap: `sysctlbyname("vm.swapusage")` into `xsw_usage`: `xsu_total`, `xsu_used`, `xsu_avail` (bytes), `xsu_pagesize`, `xsu_encrypted`. Sample: total 5.00 GiB, used 3.72 GiB, encrypted.

Pressure:

- `kern.memorystatus_vm_pressure_level` (Int32): 1 normal, 2 warning, 4 critical. Read 1.
- `kern.memorystatus_level` (Int32): percent considered available. Read 48, 57, 58.
- `DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue:)` creates and activates (mask 7). No event arrived in 0.3 s and `data` was 0, so it gives no initial value. Read the sysctl once at start and use the source for changes.

### 3. Network

**Use this for counters** (exact, true 64-bit, 0.5 us per interface):

```swift
var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(ifIndex), IFDATA_GENERAL]
var data = ifmibdata(); var len = MemoryLayout<ifmibdata>.size
sysctl(&mib, 6, &data, &len, nil, 0)
// data.ifmd_data is if_data64: ifi_ibytes, ifi_obytes, ifi_ipackets, ifi_opackets, ifi_type, ifi_baudrate
// data.ifmd_name: char[16]; data.ifmd_flags & 0xffff (arrives sign-extended: 0xffff8863)
```

Interface count: `[CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT]` into `Int32` = 26. Indices run 1 to count.

Proof, after sending 3.3 GB through `lo0` (`hwspike netwrap`):

| Source | `lo0` received bytes |
|---|---|
| `netstat -ibn` (Apple binary with `com.apple.private.network.statistics`) | 4623557141 |
| sysctl `IFMIB_IFDATA` | 4626085002 (read a moment later; not a multiple of 1024) |
| sysctl `NET_RT_IFLIST2` `if_data64.ifi_ibytes` | 328589312 = (4623557141 mod 2^32) rounded down to 1024 |
| `getifaddrs` `if_data.ifi_ibytes` | 328589312 |

- Every non-zero byte counter from `NET_RT_IFLIST2` and `getifaddrs` was a multiple of 1024. Packet counters are exact.
- If `NET_RT_IFLIST2` is ever used, subtract as `UInt32` with `&-`. The wrapped delta was correct (3335815168 for 3321888768 sent plus TCP overhead).

`NET_RT_IFLIST2` (still useful to enumerate): mib `[CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]`; walk records by `if_msghdr.ifm_msglen`; when `ifm_type == RTM_IFINFO2` reload as `if_msghdr2` (`ifm_index`, `ifm_flags`, `ifm_data`). A `sockaddr_dl` follows: name length at byte 5, name at byte 8. Buffer was 12516 bytes; reuse it.

Which interfaces are real (26 present):

| Interface | Flags | `ifi_type` | In `SCNetworkInterfaceCopyAll` | Link active |
|---|---|---|---|---|
| en0 | 0x8863 up, running | 6 `IFT_ETHER` | "Wi-Fi" (IEEE80211) | true |
| en1, en2, en3 | 0x8963 | 6 | "Thunderbolt 1/2/3" (Ethernet) | false |
| en4, en5, en6 | 0x8863 | 6 | "Ethernet Adapter (enN)" | false |
| bridge0 | 0x8863 | 209 `IFT_BRIDGE` | "Thunderbolt Bridge" | false |
| lo0 | 0x8049 loopback | 24 `IFT_LOOP` | no | |
| utun0-7 | 0x8051 point-to-point | 1 `IFT_OTHER` | no | |
| anpi0-2, ap1, awdl0, llw0, nan0 | 0x8863 / 0x8822 | 6 | no | |
| gif0, stf0 | | 55, 57 | no | |

- Flags and type cannot separate Wi-Fi from `awdl0`, `anpi*`, `ap1`: all are `IFT_ETHER`, up and running.
- Rule that worked: keep interfaces whose BSD name is in `SCNetworkInterfaceCopyAll()`, then use `State:/Network/Interface/<bsd>/Link` key `Active` for "connected".
- `utun7` carried 262 MB. If it is a VPN tunnel its traffic is also counted on en0, so do not add the two; this was not checked.

Primary interface: `SCDynamicStoreCreate(nil, name, nil, nil)`, `SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4")` gives `PrimaryInterface` ("en0"), `PrimaryService` (UUID), `Router`. Use `SCDynamicStoreSetNotificationKeys` in the engine; polling costs 92 us of IPC.

Names: `SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]`, then `SCNetworkInterfaceGetBSDName`, `SCNetworkInterfaceGetLocalizedDisplayName`, `SCNetworkInterfaceGetInterfaceType`.

### 4. Battery and power

Public API (`import IOKit.ps`):

```swift
let blob = IOPSCopyPowerSourcesInfo().takeRetainedValue()
let list = IOPSCopyPowerSourcesList(blob).takeRetainedValue() as [CFTypeRef]
let d = IOPSGetPowerSourceDescription(blob, list[0]).takeUnretainedValue() as! [String: Any]
```

Keys seen: `Current Capacity` 100, `Max Capacity` 100, `Is Charging` 0, `Is Charged` 1, `Power Source State` "AC Power", `Time to Empty` 0, `Time to Full Charge` 0, `Name` "InternalBattery-0", `Type` "InternalBattery", `Is Present`, `LPM Active`, `Battery Provides Time Remaining`. `IOPSGetTimeRemainingEstimate()` = -2.0 on AC (-1 unknown, else seconds). `IOPSCopyExternalPowerAdapterDetails()` gives `Watts` 68, `Name` "70W USB-C Power Adapter".

`AppleSmartBattery`: `IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))`, then `IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0)` per key. Do not copy the whole table (258 us, includes the large `PortControllerInfo`).

| Key | Value | Unit |
|---|---|---|
| `CycleCount` | 211 | |
| `DesignCycleCount9C` | 1000 | |
| `Voltage`, `AppleRawBatteryVoltage` | 13078 | mV |
| `Amperage`, `InstantAmperage` | 0 | mA, signed |
| `CurrentCapacity`, `MaxCapacity` | 100, 100 | percent |
| `IsCharging`, `FullyCharged`, `ExternalConnected` | 0, 1, 1 | |
| `TimeRemaining`, `AvgTimeToEmpty`, `AvgTimeToFull` | 65535 | minutes; 65535 = not available |
| `UpdateTime` | 1795889527 | seconds, timestamp of last refresh |
| `BatteryData.AppleRawMaxCapacity` | 5616 | mAh |
| `BatteryData.DesignCapacity` | 6249 | mAh |
| `BatteryData.NominalChargeCapacity`, `.FullChargeCapacity` | 5768, 5616 | mAh |
| `AdapterDetails.Watts`, `.AdapterVoltage`, `.Current` | 68, 20000, 3390 | W, mV, mA |
| `ChargerData.NotChargingReason`, `.IsCharging` | 4194305, 0 | |
| `PowerTelemetryData.SystemPowerIn`, `.SystemLoad`, `.BatteryPower` | 6510, 6510, 0 | mW |
| `PowerTelemetryData.SystemVoltageIn`, `.SystemCurrentIn` | 20452, 318 | mV, mA |

- Absent at top level: `AppleRawMaxCapacity`, `DesignCapacity`, `NominalChargeCapacity`, `Temperature`, `VirtualTemperature`.
- Health = `AppleRawMaxCapacity / DesignCapacity` = 5616 / 6249 = 89.9 %.
- Signed values arrive as unsigned 64-bit two's complement (`AdapterEfficiencyLoss` read as -43). Use `(value as? NSNumber)?.int64Value`.

System power in watts:

- `PowerTelemetryData.SystemLoad / 1000`. Check: 20452 mV x 318 mA = 6.50 W against `SystemLoad` 6.51 W.
- **It refreshes every 60 s.** `UpdateTime` moved 1795889587, 647, 707, 767, 827, 887, 947, 1795890007 over 400 s of 1 Hz polling. `SystemLoad` did not change once in 36 s while SMC power went from 6 W to 38 W.
- For a live number use SMC: `PSTR` and `PDTR` (`flt `, watts) changed every second. On AC, `PSTR` at second t equalled `PDTR` at second t-1 in 34 of 35 consecutive samples, so they are the same quantity one sample apart. Which key to show on battery was not tested.

Battery temperature: SMC `TB0T` 33.60, `TB1T` 33.50, `TB2T` 33.60 °C; HID "gas gauge battery" 33.0 to 33.6 °C (6 services).

### 5. GPU

`IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter)`. One service: class `AGXAcceleratorG15X`, `model` = "Apple M3 Pro". Keep the `io_service_t`; read `PerformanceStatistics`:

| Key | Sample |
|---|---|
| `Device Utilization %` | 0 to 37 idle, 99 under Metal load |
| `Renderer Utilization %` | same as device when idle; 58 to 68 under compute load |
| `Tiler Utilization %` | same as renderer |
| `In use system memory` | 1269579776 bytes |
| `Alloc system memory` | 3582935040 bytes |
| also | `In use system memory (driver)`, `Allocated PB Size`, `TiledSceneBytes`, `SplitSceneCount`, `recoveryCount`, `lastRecoveryTime` |

Eight samples 0.5 s apart: 0, 9, 5, 9, 5, 6, 7, 9 %. Values change every sample.

### 6a. Temperatures through the HID event system

C declarations (`Sources/CPrivate/include/CPrivate.h`). The two `...Ref` types and `IOHIDEventSystemClientCopyServices`, `IOHIDServiceClientCopyProperty` are in the public SDK headers `IOKit/hidsystem/IOHIDEventSystemClient.h` and `IOHIDServiceClient.h`:

```c
CF_IMPLICIT_BRIDGING_ENABLED
typedef struct CF_BRIDGED_TYPE(id) __IOHIDEvent *IOHIDEventRef;
IOHIDEventSystemClientRef _Nullable IOHIDEventSystemClientCreate(CFAllocatorRef _Nullable allocator);
int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef _Nonnull client, CFDictionaryRef _Nonnull match);
IOHIDEventRef _Nullable IOHIDServiceClientCopyEvent(IOHIDServiceClientRef _Nonnull service, int64_t type, int32_t options, int64_t timestamp);
double IOHIDEventGetFloatValue(IOHIDEventRef _Nonnull event, int32_t field);
CF_IMPLICIT_BRIDGING_DISABLED
```

```swift
let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault)!
IOHIDEventSystemClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
let services = IOHIDEventSystemClientCopyServices(client) as! [IOHIDServiceClient]
let name = IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String
let event = IOHIDServiceClientCopyEvent(service, 15, 0, 0)      // kIOHIDEventTypeTemperature
let celsius = IOHIDEventGetFloatValue(event!, 15 << 16)
```

46 services, 45 return a value (`als-temp` returns no event):

| Name | Count | Range °C | What it is on this Mac |
|---|---|---|---|
| `PMU tdie1` to `PMU tdie10` | 20 (each name twice) | 48.0 to 50.5 | PMU die sensors. Rose only 1 to 3 °C under a P-core load that raised SMC `Tp*` by 7 to 11 °C. Not per-core CPU sensors. |
| `PMU tdev1` to `PMU tdev8` | 16 (each twice) | 34.1 to 43.6 | Board sensors. |
| `PMU tcal` | 2 | 51.85, constant | Calibration reference. Ignore. |
| `gas gauge battery` | 6 | 33.0 to 33.6 | Battery. |
| `NAND CH0 temp` | 1 | 36.0 | SSD. |
| `als-temp` | 1 | no event | |

No HID name identifies P cores, E cores or GPU on this M3 Pro. Use SMC for those.

### 6b. SMC

```swift
let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
var conn: io_connect_t = 0
IOServiceOpen(service, mach_task_self_, 0, &conn)              // KERN_SUCCESS without root
var input = SMCParamStruct(), output = SMCParamStruct()
var outSize = MemoryLayout<SMCParamStruct>.stride              // 80
IOConnectCallStructMethod(conn, 2, &input, 80, &output, &outSize)   // selector 2
```

`SMCParamStruct` (80 bytes, in `CPrivate.h`): `key` (UInt32 FourCC, first character in the high byte), `vers`, `pLimitData`, `keyInfo { dataSize: UInt32, dataType: UInt32, dataAttributes: UInt8 }`, `result`, `status`, `data8`, `data32`, `bytes[32]`.

| `data8` command | Input | Output |
|---|---|---|
| 9 key info | `key` | `keyInfo.dataSize`, `keyInfo.dataType` |
| 5 read | `key`, `keyInfo.dataSize` | `bytes` |
| 8 key at index | `data32` = index | `key` |

`output.result` 0 = OK, 132 = key not found. Cache key info per key.

Data types as decoded here:

| Type | Decode | Evidence |
|---|---|---|
| `flt ` | Float32 little endian | `F0Mx` raw `0080d445` = 6800.0 |
| `ui8 ` | byte | `FNum` = 2 |
| `ui16` | little endian | `B0AV` raw `1633` = 13078 mV, equal to `Voltage` |
| `ui32` `#KEY` | **big endian** | raw `00000978` = 2424; enumeration returned 2424 keys |
| `si16`, `si8 ` | little endian signed | `B0AC` = 0 |
| `fpe2` | not present on any fan key here | fans are `flt ` |
| `ioft` | 9 `T*` keys; decode not verified | |

Fans (2):

| Key | Type | Value |
|---|---|---|
| `FNum` | ui8 | 2 |
| `F0Ac`, `F1Ac` | flt | 2322, 2503 rpm |
| `F0Mn`, `F1Mn` | flt | 2317 rpm |
| `F0Mx`, `F1Mx` | flt | 6800 rpm |
| `F0Tg`, `F1Tg` | flt | 2317, 2502 rpm |
| `F0Md`, `F1Md` | ui8 | 0 |

Temperatures: 262 `T*` keys (253 `flt `, 9 `ioft`); 223 read between 10 and 120 °C. Keys from the brief: `Tp05` 64.2, `Tp0D` 64.7, `TB0T` 33.6, `Tg05` 56.6, `TW0P` 45.0, `Ts0P` 31.9, `TaLP` 44.3, `TH0x` 37.1 exist. `Tp01`, `Tp09`, `Tf04`, `Tf09`, `Tg0f`, `Tg0j`, `Tm02` do not.

Mapping by load test (`hwspike load`, `hwspike gpuload`; rise after 12 s of load). Another agent was building at the same time, so treat the size of each rise as approximate:

| Group | Keys present | Rise under 5 P-core threads | Rise under 6 E-core threads | Rise under Metal GPU load | Reading |
|---|---|---|---|---|---|
| `Tp*` (48) | `Tp04 05 06 0C 0D 0E 0K 0L 0M 0R 0S 0T 0U 0V 0W 0a 0b 0c 0g 0h 0i ... 1Q 1R 1S 3O 3P ...` | +7 to +10.6 (top of list) | +2 to +2.8 | +11 to +12 for a few | Performance cores |
| `Te*` (13) | `Te04 05 06 0G 0H 0I 0P 0Q 0R 0S 0T 0U 0V` | +7.7 for `Te04 05 0P` | +3.1 to +4.0 (`Te06 0Q 0T 0V`, near top of list) | +10.4 | Efficiency cores |
| `Tg*` (18) | `Tg00 01 04 05 0C 0D 0K 0L 0U 0V 0u 0v 12 13 1A 1B 1k 1l` | small | +2.1 to +2.7 | **+14 to +17 (top of list)** | GPU |
| `TB0T`, `TB1T`, `TB2T` | | flat | flat | flat | Battery |
| `TH0a`, `TH0b`, `TH0x` | 37.0 to 37.1 | | | | Likely SSD (same range as HID NAND 36.0); not load-tested |
| `Th*`, `Ts0C..0i` | 48 to 52 | | `Th06` +4.7, `Ts0E` +4.3 | +15 | SoC, not attributed |
| `TaLP`, `TaRF`, `TW0P`, `Ts0P`, `Ts1P` | 30 to 45 | | | | Board, airflow, palm rest by name; not load-tested |

Power keys (`flt `, watts), rise under load:

| Key | Idle | P-core load | GPU load | Reading |
|---|---|---|---|---|
| `PSTR` | 6 to 18 | +11.5 | +23.2 | System total |
| `PDTR` | 6 to 22 | +13.7 | +20.9 | DC input |
| `PPBR` | 1.4 to 1.8 | | | Battery rail |
| `PG0C` | 0.11 | | **+21.5** | GPU (IOReport GPU Energy said 16.1 W) |
| `PHPC` | 1 to 13 | +7.2 | +13.9 | SoC high-power total, mapping not confirmed |
| `PP0C` | 0.3 to 5 | +5.7 | | CPU-related, mapping not confirmed |

Cost: one read is 182 us wall but 16 us CPU (the thread waits on the SMC). 20 temperature keys: 2.4 ms wall, 0.28 ms CPU. Key-at-index is fast: 2424 keys in 18 ms. Open + close: 61 us.

**HID or SMC:** both work without root. SMC is cheaper (182 us against 1.4 ms wall per sensor) and is the only one with fans, per-cluster CPU and GPU temperatures and live watts. HID adds SSD and battery by readable name. Neither belongs on the main actor or in the 1 Hz fast sample.

### 7. IOReport

Link `/usr/lib/libIOReport.dylib`: SwiftPM `.linkedLibrary("IOReport")` (the SDK has `libIOReport.tbd`). Declarations used:

```c
CF_IMPLICIT_BRIDGING_ENABLED
typedef struct __IOReportSubscription *IOReportSubscriptionRef;   // imported as OpaquePointer
CFDictionaryRef _Nullable IOReportCopyAllChannels(uint64_t a, uint64_t b);
CFDictionaryRef _Nullable IOReportCopyChannelsInGroup(CFStringRef _Nullable group, CFStringRef _Nullable subgroup, uint64_t a, uint64_t b, uint64_t c);
void IOReportMergeChannels(CFMutableDictionaryRef _Nonnull into, CFDictionaryRef _Nonnull from, CFTypeRef _Nullable unused);
IOReportSubscriptionRef _Nullable IOReportCreateSubscription(void *_Nullable a, CFMutableDictionaryRef _Nonnull desiredChannels, CFMutableDictionaryRef _Nullable *_Nullable subbedChannels, uint64_t channelID, CFTypeRef _Nullable b);
CFDictionaryRef _Nullable IOReportCreateSamples(IOReportSubscriptionRef _Nonnull sub, CFMutableDictionaryRef _Nullable subbedChannels, CFTypeRef _Nullable a);
CFDictionaryRef _Nullable IOReportCreateSamplesDelta(CFDictionaryRef _Nonnull prev, CFDictionaryRef _Nonnull current, CFTypeRef _Nullable a);
CFStringRef _Nullable IOReportChannelGetGroup(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable IOReportChannelGetSubGroup(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable IOReportChannelGetChannelName(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable IOReportChannelGetUnitLabel(CFDictionaryRef _Nonnull channel);
int32_t IOReportChannelGetFormat(CFDictionaryRef _Nonnull channel);          // 1 simple, 2 state
int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef _Nonnull channel, int32_t index);
int32_t IOReportStateGetCount(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable IOReportStateGetNameForIndex(CFDictionaryRef _Nonnull channel, int32_t index);
int64_t IOReportStateGetResidency(CFDictionaryRef _Nonnull channel, int32_t index);
typedef int (^sg_ioreport_iterate_block)(CFDictionaryRef _Nonnull channel);
void IOReportIterate(CFDictionaryRef _Nonnull samples, sg_ioreport_iterate_block _Nonnull block);   // return 0 to continue
CF_IMPLICIT_BRIDGING_DISABLED
```

Sequence: `IOReportCopyChannelsInGroup` per group, `CFDictionaryCreateMutableCopy`, `IOReportMergeChannels`, `IOReportCreateSubscription(nil, desired, &subbed, 0, nil)`, then `IOReportCreateSamples(sub, subbed, nil)` each tick and `IOReportCreateSamplesDelta(prev, cur, nil)`.

- The channel dictionary is `{"IOReportChannels": [dict]}`. Filtering that array before subscribing works (17 or 4 channels instead of 212).
- The spike trims unit labels before comparing them.
- 10174 channels in 182 groups. Every group subscribed except `AMC Stats`.

**Energy Model (196 channels), 2 s windows:**

| Channel | Unit | Raw before | Raw after 4 busy threads | Delta |
|---|---|---|---|---|
| `CPU Energy` | mJ | 48230618 | 48230618 | **0** |
| `ECPU` | mJ | 7566803 | 7566803 | 0 |
| `PCPU` | mJ | 40663814 | 40663814 | 0 |
| `ECPU0`, `PCPU0` | mJ | 1051999, 6518276 | same | 0 |
| `GPU` | mJ | 8429038 | 8429038 | 0 |
| `ANE` | mJ | 10659 | 10659 | 0 |
| `DRAM` | mJ | 10157707 | 10157707 | 0 |
| **`GPU Energy`** | **nJ** | 4842553685730 | 4842894892064 | **341206334 = 0.170 W** |

- Advancing: 1 channel (`GPU Energy`). Zero delta: 195. The frozen channels hold non-zero totals, so they counted at some point and then stopped.
- `GPU Energy` under Metal compute: 192947930719 nJ in 12.01 s = **16.07 W**. Idle: 0.26 W.
- `hwspike ioscan` checked all 181 groups for channels in mJ, uJ, nJ, mW under CPU load: `GPU Energy` was the only one that moved. `PMP / Power` holds duty cycle and heap counters, no watts.
- CPU power therefore has no IOReport source. Candidates: SMC watt keys (above) and per-process `ri_energy_nj` (below).

**CPU Stats** (unit `24Mticks`; residency advances about 24,000,000 per second per channel):

| Subgroup | Channels | States |
|---|---|---|
| `CPU Core Performance States` | `ECPU0`..`ECPU5`, `PCPU0`..`PCPU4` | E: `IDLE, V0P7 .. V7P0` (9). P: `IDLE, V0P19 .. V19P0` (21) |
| `CPU Complex Performance States` | `ECPU`, `PCPU`, `ECPM`, `PCPM` | same |

Frequency tables: `IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/arm-io/pmgr")`. The property is `Data` of little-endian `(UInt32 hertz, UInt32 millivolts)` pairs. Values are in **Hz** on this M3 Pro.

| Property | Entries | MHz |
|---|---|---|
| `voltage-states1-sram` (E) | 8 | 744 1044 1476 2004 2268 2448 2640 2748 |
| `voltage-states5-sram` (P) | 20 | 696 1092 1356 1596 1884 2172 2424 2616 2808 2988 3144 3288 3420 3576 3624 3708 3780 3864 3960 4056 |
| `voltage-states9` (GPU) | 14, first is 0 | 338 618 796 832 924 952 1056 1064 1182 1182 1312 1242 1380 |

- `voltage-states1` and `voltage-states5` (no `-sram`) hold other numbers (88086, 62773 ...), not hertz. Use the `-sram` ones for CPU.
- Mapping: state index i after `IDLE` = table entry i. Counts match (8 and 20).
- Average active frequency = sum(freq[i] x residency[i]) / sum(non-idle residency). Active share = non-idle / total.
- Measured with 4 busy threads: `PCPU0` 90.9 % active at 4011 MHz, complex `PCPU` 100 % active at 4012 MHz, `V19P0` 95.7 %. Idle: `PCPU` 61.5 % active at 2844 MHz.
- `ECPM` and `PCPM` show a different distribution from `ECPU` and `PCPU`. Use `ECPU`/`PCPU`.

**GPU Stats / GPU Performance States**: one channel `GPUPH`, states `OFF, P1 .. P15` (16).

- GPU utilisation = 1 - `OFF` share. Idle 7 to 13 %; Metal load 100 %.
- Frequency: `P1`..`P13` map to the 13 non-zero `voltage-states9` entries (device tree `sgx` node: `gpu-num-perf-states` = 13). Under load `P13` = 99.6 % gives 1378 MHz against a table maximum of 1380. `P14` and `P15` had zero residency in every sample.
- The one-second residency figure (7 %) and the `IOAccelerator` `Device Utilization %` read at the same moment (6 to 28 %) did not agree.

Cost (sample + delta + decode):

| Subscription | Channels | Tight loop | 50 ms apart |
|---|---|---|---|
| Energy + CPU + GPU, all | 212 | 2.26 ms | 3.39 ms (5.15 ms in an earlier run) |
| GPU Energy + CPU residency + `GPUPH` | 17 | 1.39 ms | 1.88 ms |
| GPU Energy + `ECPU` + `PCPU` + `GPUPH` | 4 | 1.37 ms | 1.90 ms |
| `GPUPH` only, `CreateSamples` alone | 1 | 0.12 ms | |
| CPU Stats only, `CreateSamples` alone | 15 | 0.93 ms | |

- Cutting the Energy Model to one channel saves about 1 ms. Cutting CPU cores to two complex channels saved nothing (1.37 ms against 1.39 ms).
- Each sample returns a new CF dictionary. Subscription setup is 45 ms: do it once.
- At 1 Hz the lean set is about 0.19 % of one core by itself, nine times the whole fast sample.

**7b. Per-process energy (side check):** `proc_pid_rusage(getpid(), RUSAGE_INFO_V6, ...)` into `rusage_info_v6`. Over 2 s with 4 busy threads `ri_energy_nj` went 12629468 to 9567489435 (9.55 J, about 4.8 W) and `ri_penergy_nj` rose by 9.38 J. So the per-process energy counter is alive on macOS 27 while the system-wide IOReport CPU channels are frozen. Only the own process was tested.

### 8. Thermal pressure

- `ProcessInfo.processInfo.thermalState`: `.nominal` (raw 0). Free to read.
- `import notify`; `notify_register_check("com.apple.system.thermalpressurelevel", &token)` returned `NOTIFY_STATUS_OK`; `notify_get_state(token, &state)` gave 0. Register once, keep the token, `notify_cancel` at the end.
- Also readable, all 0: `com.apple.system.thermalpressurelevel.cold`, `com.apple.thermal.cltm.level`, `com.apple.system.lowpowermode`.
- Only the nominal state occurred. The meaning of non-zero values was not observed.

### 9. Disk

Volumes: `FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys:options: [.skipHiddenVolumes])` returned `["/"]`. Without the option: 9 (`/System/Volumes/VM`, `Preboot`, `Update`, `xarts`, `iSCPreboot`, `Hardware`, `/System/Volumes/Data/home`, `/Volumes/Recovery`).

Space for `/` ("Macintosh HD", APFS, internal, not removable):

| Key | Bytes | |
|---|---|---|
| `volumeTotalCapacity` | 494384795648 | 460.43 GiB |
| `volumeAvailableCapacity` | 80673898496 | 75.13 GiB, equal to `statfs` `f_bavail x f_bsize` |
| `volumeAvailableCapacityForImportantUsage` | 85822244947 | 79.93 GiB |
| `volumeAvailableCapacityForOpportunisticUsage` | 69857095682 | 65.06 GiB |
| purgeable = important - available | | 4.79 GiB |

- **`URL` caches resource values.** Reusing one `URL` measured 1.4 us against 7 us for a fresh one. Build a new `URL(fileURLWithPath:)` per sample or call `removeAllCachedResourceValues()`.
- Total + available: 7 us. Either "important" or "opportunistic": about 7 ms each. All four: 14 to 16.5 ms. Sample the cheap pair often and the purgeable-aware pair rarely (every 30 to 60 s), off the main actor.

I/O: `IOServiceMatching("IOBlockStorageDriver")`, property `Statistics`:

| Key | Sample (disk0) | Unit |
|---|---|---|
| `Bytes (Read)` | 202279374848 | bytes, cumulative |
| `Bytes (Write)` | 80023797760 | bytes |
| `Operations (Read)` / `(Write)` | 10578983 / 4303676 | count |
| `Total Time (Read)` / `(Write)` | 2100212708010 / 136454031180 | ns (unit not verified) |
| `Latency Time (Read)` / `(Write)` | 0 / 0 | always 0 here |
| `Errors`, `Retries` (Read/Write) | 0 | |

- BSD name: child of the driver in the `IOService` plane (class `IOMedia`), property `BSD Name` = `disk0`.
- Two drivers exist. The second (parent `AppleSDXCBlockStorageDevice`) is the empty SD card slot: no `IOMedia` child, all zeros. Skip drivers with no media child.
- A 32 MiB test write showed as 33726464 bytes / 63 operations in the next second.

### 10. System facts

| Fact | Call | Value |
|---|---|---|
| Boot time | `sysctlbyname("kern.boottime")` into `timeval` | 2026-11-28 07:57:44 UTC |
| Uptime since boot | now - boot time | 36441 s; `clock_gettime(CLOCK_MONOTONIC)` agrees (36440) |
| Uptime awake | `ProcessInfo.processInfo.systemUptime` | 25660 s (excludes sleep) |
| Chip | `machdep.cpu.brand_string` | Apple M3 Pro |
| Model | `hw.model` | Mac15,6 |
| OS | `kern.osproductversion`, `kern.osversion` | 27.2.1, 26B131 |
| OS | `ProcessInfo.operatingSystemVersion` | 27.2.1 |
| Memory | `hw.memsize` | 19327352832 |
| Timebase | `hw.tbfrequency` | 24000000 |
| `hw.cpufrequency` | | does not exist (errno 2) |

### 11. Combined fast sample

Per-core ticks + VM statistics + network (`IFMIB_IFDATA` for the 8 hardware interfaces) + GPU `PerformanceStatistics`, all handles cached (`FastVitalsSampler`):

| Spacing | Iterations | Wall mean | Process CPU | Share of one core at 1 Hz |
|---|---|---|---|---|
| Tight loop | 1000 | 34.9 us | 34.2 us | 0.0035 % |
| 100 ms apart | 200 | 186.1 us | 191.9 us | 0.019 % |
| 1 s apart (real 1 Hz) | 30 | 206.6 us | 209.3 us | **0.021 %** |

- With `NET_RT_IFLIST2` instead: 141 us tight, 308 us at 100 ms spacing.
- Parts, tight: ticks 4.2 us, VM 0.6 us, network 4.4 us, GPU 18.0 us.
- A spaced sample costs about six times the tight-loop figure. Budget with the spaced numbers.
- The fast sample uses 4 % of the 0.5 % budget (5000 us per second). Adding the lean IOReport sample (1.9 ms) and a few SMC keys (16 us CPU each) at 1 Hz would bring the total to about 0.22 %.

## 3. Swift 6 and bridging notes (all hit in this spike)

- `vm_page_size` and `vm_kernel_page_size`: rejected ("reference to var ... is not concurrency-safe because it involves shared mutable state"). Use `host_page_size(hostPort, &size)`.
- `mach_task_self_` compiles in Swift 6 mode on this toolchain. The C shim `sg_mach_task_self()` in `CPrivate.h` is not required.
- `HOST_VM_INFO64_COUNT` and `HOST_CPU_LOAD_INFO_COUNT` are not imported ("cannot find in scope"). Compute from `MemoryLayout`.
- `mach_host_self()` returns a new send right on each call. Call once and keep it.
- Private CF functions declared inside `CF_IMPLICIT_BRIDGING_ENABLED` import with managed memory: `Create`/`Copy` names are owned, `Get` names are not. Without it they import as `Unmanaged<T>`.
- `typedef struct CF_BRIDGED_TYPE(id) __IOHIDEvent *IOHIDEventRef;` makes the event a Swift class type. `IOReportSubscriptionRef` without the attribute is an `OpaquePointer`; it is never released here.
- `IOReportCreateSubscription`'s out-parameter imports as `UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>`: call `takeRetainedValue()`.
- `IOKit.ps` functions return `Unmanaged`: `IOPSCopy...` need `takeRetainedValue()`, `IOPSGetPowerSourceDescription` needs `takeUnretainedValue()`.
- The SMC `bytes[32]` field is a 32-tuple: read with `withUnsafeBytes(of: out.bytes) { Array($0) }`.
- `ifmibdata.ifmd_flags` arrives sign-extended: mask with `0xffff`.
- IOKit numbers bridge as `NSNumber`; negative values are stored as unsigned 64-bit, so read `int64Value`.
- The reader classes (`SMC`, `HIDTemperatureReader`, `IOReportSubscription`, `FastVitalsSampler`) are plain non-`Sendable` classes used from one thread. The spike did not test them inside an actor.
- The package links `IOKit`, `SystemConfiguration` and `IOReport` through `linkerSettings`; `import notify` and `import Metal` need nothing extra.

## 4. What did not work

| Item | Result |
|---|---|
| IOReport `CPU Energy`, `ECPU*`, `PCPU*`, `ANE`, `DRAM`, `GPU` (mJ) and 189 others | Delta 0 under load. Frozen. |
| `NET_RT_IFLIST2` and `getifaddrs` as 64-bit counters | Bytes are 32-bit and rounded down to 1024 for this process. |
| `AppleSmartBattery` `Temperature`, `VirtualTemperature` | Absent. |
| `AppleSmartBattery` top-level `AppleRawMaxCapacity`, `DesignCapacity` | Absent; under `BatteryData`. |
| `PowerTelemetryData` as a live reading | Refreshes every 60 s. |
| SMC `Tp01`, `Tp09`, `Tf04`, `Tf09`, `Tg0f`, `Tg0j`, `Tm02`, `PBLR` | SMC result 132, key not found. |
| SMC `fpe2` fan values | No fan key uses `fpe2`; all are `flt `. |
| HID `als-temp` | `IOHIDServiceClientCopyEvent` returns nil. |
| IOReport group `AMC Stats` | Subscription returned nil. |
| `hw.cpufrequency` | errno 2. |
| Activity Monitor comparison | `osascript`: "not allowed assistive access (-1728)". |
| Memory pressure dispatch source delivering an event | None arrived; no pressure change happened. |

## 5. Not tested

- Anything on battery power: discharge `Amperage` sign, `BatteryPower`, `Time to Empty`, `PSTR` against `PDTR`, telemetry refresh rate while discharging.
- Non-nominal thermal pressure and memory pressure values.
- External disks, a second network link, Ethernet.
- The meaning of SMC `PHPC`, `PP0C`, `PE0b`, `PZC0`; they respond to load but were not isolated.
- Reading other processes' `ri_energy_nj`.
- Benchmarks ran while another agent was working in `Spikes/process/`, and the early part of the full run overlapped a 1 Hz `ioreg` logger. Expect the idle numbers to be a little lower on a quiet machine.
