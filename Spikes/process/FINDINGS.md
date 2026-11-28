# M0 spike: per-process and developer data sources

Machine: MacBook Pro, Apple M3 Pro (5 P + 6 E cores), 18 GB, macOS 27.2.1 (26B131), Swift 6.4.2, Command Line Tools only (SDK `MacOSX27.2.sdk`).
Process: unprivileged (uid 502), not sandboxed (`sandbox_check(getpid(), NULL, 0) == 0`), no entitlements, SwiftPM executable.
Every number below was printed by `Spikes/process` on this machine (release build, 628 to 676 live pids depending on the run).

Run it: `swift build -c release && .build/release/ProcessSpike` (all probes) or `ProcessSpike list rusage sweep accuracy cwd responsible appkit args ports network icmp docker tools` (any subset).

## The one finding that shapes the product

**On macOS 27.2.1 an unprivileged process can read resource data only for processes of its own uid.**
Of 676 pids, 473 were ours and 203 were not (131 root, 72 other system or human users). For all 203, these calls fail:

| Call | Error for other-uid pids |
|---|---|
| `proc_pid_rusage` (any flavor) | `EPERM` |
| `proc_pidinfo(PROC_PIDTBSDINFO)` | `EPERM` |
| `proc_pidinfo(PROC_PIDTASKINFO)` | `EPERM` |
| `proc_pidinfo(PROC_PIDVNODEPATHINFO)` | `EPERM` |
| `proc_pidinfo(PROC_PIDLISTFDS)` | `EPERM` |
| `proc_name` | fails (returns 0) |
| `sysctl KERN_PROCARGS2` | `EINVAL` |
| `responsibility_get_pid_responsible_for_pid` | returns <= 0 |

What still works for **every** pid: `proc_listallpids`, `proc_pidinfo(PROC_PIDT_SHORTBSDINFO)` (pid, ppid, uid, 16-char comm, flags), `sysctl KERN_PROC_ALL` (same plus start time), and `proc_pidpath` (full executable path, 202 of 203; the one miss is pid 0).

The unreadable set includes `WindowServer` (uid 88), `launchd`, `kernel_task` and every other daemon. So the coverage statement for the UI is: **"CPU, memory, energy and disk are measured for your own processes (about 70% of processes here); system daemons are listed by name only."** Two unprivileged fallbacks exist because the tools are setuid or entitled: `/bin/ps` for cumulative CPU time and RSS of all pids, `nettop` for network bytes of all pids.

## 1. Results table

| Source | Works | Cost per sample | Notes |
|---|---|---|---|
| 1. `proc_listallpids` | Yes, all pids | 0.007 ms | Returns a COUNT. Includes pid 0. `proc_listpids(PROC_ALL_PIDS)` returns BYTES and over-reports (654 slots for 635 pids). |
| 1. `proc_pidinfo(PROC_PIDTBSDINFO)` | Own uid only (473/473; others 0/203 `EPERM`) | 0.26 ms for all pids (0.38 us/pid) | ppid, uid, start time, 32-char name, flags. |
| 1. `proc_pidinfo(PROC_PIDT_SHORTBSDINFO)` | **Yes, all pids** (673/673) | 0.13 ms for all pids (0.20 us/pid) | pid, ppid, pgid, uid, gid, 16-char comm, flags. No start time. |
| 1. `sysctl [CTL_KERN, KERN_PROC, KERN_PROC_ALL]` | **Yes, all pids** | 0.12 ms, one call | `kinfo_proc`: pid, ppid, uid, 16-char comm, start time. Best bulk identity source. |
| 1. `proc_pidpath` | Yes, all pids except pid 0 (own 473/473, other 202/203) | 1.1 ms for all pids (1.6 us/pid) | Full executable path even for root daemons. |
| 1. `proc_name` | Own uid only | 0.38 ms for all pids | Use `pbi_name` or the `proc_pidpath` basename instead. |
| 2. `proc_pid_rusage(RUSAGE_INFO_V6)` | Own uid only (473/473; root 0/131, other 0/72, all `EPERM`) | about 0.9 us/pid | V6 is the newest (`RUSAGE_INFO_CURRENT == 6`); flavor 7 gives `EINVAL`. 464-byte struct. |
| 2. CPU time fields | Yes | same call | **Mach ticks**, not ns. Multiply by 125/3 on Apple silicon. |
| 2. Energy `ri_energy_nj` | Yes | same call | Nanojoules. Busy P-core loop: 3.9 to 4.3 W; same loop on E-cores: 0.11 to 0.19 W. |
| 2. `ri_billed_energy` | Populated (432/442 pids) but stayed 0 for a busy loop | same call | Not the process's own energy. Do not use for watts. |
| 2. P/E split (`ri_user_ptime`, `ri_system_ptime`, `ri_pinstructions`, `ri_pcycles`, `ri_penergy_nj`) | Yes | same call | 99.8% P for a default-QoS loop, 0.0% P under `taskpolicy -b`. |
| 2. `ri_neural_footprint` | Field exists, non-zero for 3 of 442 pids | same call | Mostly zero on this machine. |
| 2. Thread count `PROC_PIDTASKINFO.pti_threadnum` | Own uid only (473/473; others `EPERM`) | about 0.6 us/pid extra | |
| 3. Full sweep: list + rusage + bsdinfo | Yes | **1.08 to 1.30 ms** wall = CPU, avg of 20 (min 0.81, max 1.96) | 0.021 to 0.026% of one core at one sweep per 5 s. Budget is 25 ms. |
| 3. Cheap sweep: list + rusage only | Yes | **0.60 to 0.78 ms** | 0.012 to 0.016% of one core. |
| 3. Sweep + thread count | Yes | 1.0 to 1.4 ms | |
| 3. Fallback `/bin/ps -axo pid=,time=,rss=` | Yes, all pids incl. root (setuid) | 80 ms wall, 13 to 15 ms CPU through Foundation `Process` (10 ms in a shell) | 0.27 to 0.30% of one core at 5 s: too dear for every sweep, fine every 30 s. |
| 4. Accuracy vs `top` | See 2.4 | n/a | CPU within 0.84 points of top's steady samples (usually within 0.35); memory within 0.15%. |
| 5. cwd `PROC_PIDVNODEPATHINFO` | Own uid only (462/462; others 0/204 `EPERM`) | 0.66 ms for all pids (0.99 us/pid) | 185 of 462 had a cwd other than `/`. |
| 6. `responsibility_get_pid_responsible_for_pid` | Own uid only (462/462; others fail) | 0.64 ms for all pids (0.96 us/pid) | Folds helpers, XPC services, VM services and agent subprocesses. Differs from the ppid walk for 97 of 462 pids. |
| 6. pid to app via outermost `.app` + `Info.plist` | Yes | 68 to 96 us per bundle, uncached | 153 own pids sit inside 61 bundles. Cache by bundle path. |
| 6. `NSRunningApplication` (AppKit, comparison only) | Yes | cached list | Knows 101 of 462 own pids and 18 of 88 helpers. Adds activation policy, active/hidden, launch date, icon. |
| 7. `sysctl KERN_PROCARGS2` | Own uid only (462/462; others 0/203 `EINVAL`) | 3.4 ms for all pids (5.1 us/pid) | Dearest per-pid call. Read once per pid and cache. |
| 8. Listening ports (`PROC_PIDLISTFDS` + `PROC_PIDFDSOCKETINFO`) | Own uid only (462/462; others `EPERM`) | 1.55 ms full scan (6,889 fds, 762 sockets) | Identical to `lsof -nP -iTCP -sTCP:LISTEN` in every run (26, 27 and 23 pid:port pairs); lsof took 101 ms. |
| 9a. Network bytes in rusage / proc_info | **No** | n/a | No such field in `rusage_info_v6`, `proc_taskinfo` or `socket_fdinfo`. |
| 9b. `NetworkStatistics.framework` (private) | **Yes, own-uid flows only** | 1.1 ms per refresh (about 190 sources) | Works with no entitlement. Every pid within 5% of nettop (27/27, 28/28, 25/25). Bytes are in the COUNTS dictionary only. |
| 9c. `nettop -P -L 1 -x -n -J bytes_in,bytes_out` | Yes, **all users** (entitled binary) | 84 ms wall, 16 ms CPU through `Process` (10 ms in a shell) | Without `-n` it takes 5.1 s. Saw 13 root/other pids our NStat client cannot see. |
| 10. Unprivileged ICMP `socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)` | Yes | one round trip (4.4 ms avg to the LAN gateway) | Reply includes the IPv4 header. See the VPN caveat in 2.10. |
| 10. Default gateway via `sysctl NET_RT_FLAGS` | Yes | 0.032 ms | |
| 10. Default gateway via `SCDynamicStore` | Yes | 0.028 ms | Same answer; also gives `PrimaryInterface`. |
| 11. Docker socket `~/.docker/run/docker.sock` | Yes (Docker Desktop 4.90.0, Engine 29.7.2, API 1.55) | `/_ping` 1.05 ms, `/version` 5.2 ms, `/containers/json?all=1` 26 ms (13 containers, 38.7 KB), stats one-shot 1.5 to 1.7 ms each | `/var/run/docker.sock` is a symlink to it. |
| 11. Stats without `one-shot` | Yes | 1.4 to 1.9 s (blocks) | Do not use. Diff two one-shot calls. |
| 11. OrbStack, Colima, Rancher Desktop, Podman sockets | Absent on this Mac | n/a | Not tested against a live daemon. |
| 11. Apple `container` tool | Not installed | n/a | `which container`: not found. |
| 12. Claude Code local files | **Limit window + reset time exist locally** (cached; 264 h stale here) | file read | Plus a live session registry keyed by pid, and per-message token usage. |
| 12. Codex local files | **Limit window + reset time exist locally** (inside session logs; newest log 11 days old) | file tail | 5-hour and weekly windows with `used_percent` and `resets_at`. |
| 12. Cursor local files | **Nothing about usage or limits.** Only membership type and subscription status | SQLite read | Usage lives on the server. |

## 2. Recipes

### 2.0 Importing libproc in Swift 6

- `import Darwin` (or `Foundation`) is enough. It exposes `proc_listallpids`, `proc_listpids`, `proc_pidinfo`, `proc_pidfdinfo`, `proc_pidpath`, `proc_name`, `proc_pid_rusage`, `rusage_info_v6`, `proc_bsdinfo`, `proc_bsdshortinfo`, `proc_taskinfo`, `proc_vnodepathinfo`, `proc_fdinfo`, `socket_fdinfo`, `kinfo_proc`, `rt_msghdr`. No module map and no C target are needed for any public call.
- Imported as `Int32`: `PROC_PIDTBSDINFO`, `PROC_PIDT_SHORTBSDINFO`, `PROC_PIDTASKINFO`, `PROC_PIDVNODEPATHINFO`, `PROC_PIDLISTFDS`, `PROC_PIDFDSOCKETINFO`, `PROX_FDTYPE_SOCKET`, `RUSAGE_INFO_V6`, `TSI_S_LISTEN`, `INI_IPV4`, `INI_IPV6`, `PROC_ALL_PIDS`, `MAXPATHLEN`, `MAXCOMLEN`. `SOCKINFO_TCP` and `SOCKINFO_IN` import as `Int` (anonymous enum), so compare with `Int32(SOCKINFO_TCP)`.
- **Not imported** (expression macros): `PROC_PIDPATHINFO_MAXSIZE` (use `4 * Int(MAXPATHLEN)`), `PROC_PIDLISTFD_SIZE`, `PROC_PIDTBSDINFO_SIZE` and the other `*_SIZE` macros (use `MemoryLayout<T>.size`).
- Struct sizes measured: `proc_bsdinfo` 136, `proc_bsdshortinfo` 64, `proc_taskinfo` 96, `rusage_info_v6` 464, `proc_vnodepathinfo` 2352, `proc_fdinfo` 8, `socket_fdinfo` 792, `kinfo_proc` 648.
- Fixed C char arrays (`pbi_name`, `pbi_comm`, `vip_path`, `p_comm`) import as tuples. Read them with `withUnsafeBytes(of: tuple) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }`.
- `proc_pidinfo` returns the number of bytes written; success is `== MemoryLayout<T>.size`. On failure it returns 0 or -1 and sets `errno`.
- Strict concurrency: imported C structs with no pointers are `Sendable`. A global table of `KeyPath<rusage_info_v6, UInt64>` needs `nonisolated(unsafe) let` because `KeyPath` is not `Sendable`. Everything else compiled in Swift 6 language mode with no annotations.

### 2.1 Process list and identity

    let n = proc_listallpids(nil, 0)                       // count
    var pids = [pid_t](repeating: 0, count: Int(n) + 64)
    let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))   // count

Own-uid detail:

    var bi = proc_bsdinfo()
    proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bi, Int32(MemoryLayout<proc_bsdinfo>.size))

Fields: `pbi_ppid`, `pbi_uid`, `pbi_ruid`, `pbi_pgid`, `pbi_status`, `pbi_name` (32 bytes, so 31 visible chars: `com.apple.Virtualization.VirtualMachine` arrives as `com.apple.Virtualization.Virtua`), `pbi_comm` (16 bytes), `pbi_start_tvsec` + `pbi_start_tvusec` (Unix epoch, wall clock), `pbi_flags`.
Flags seen: `PROC_FLAG_LP64` (all), `PROC_FLAG_EXEC`, `PROC_FLAG_SLEADER`, `PROC_FLAG_CTTY` + `PROC_FLAG_CONTROLT` (14 pids, the ones attached to a terminal), `PROC_FLAG_THCWD`, `PROC_FLAG_PSUGID`. `PROC_FLAG_SYSTEM` was never seen because system processes are unreadable.

All-uid identity (use this to build the tree, then enrich own-uid pids):

    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
    var size = 0
    sysctl(&mib, 3, nil, &size, nil, 0)
    size += size / 8                                        // table can grow between calls
    var buf = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
    sysctl(&mib, 3, &buf, &size, nil, 0)                    // size is updated to bytes written
    // k.kp_proc.p_pid, k.kp_eproc.e_ppid, k.kp_eproc.e_ucred.cr_uid, k.kp_proc.p_comm (16),
    // k.kp_proc.p_un.__p_starttime.tv_sec

`proc_pidpath(pid, &buf, UInt32(buf.count))` with a `4 * MAXPATHLEN` buffer returns the path length; it works for root daemons too.

### 2.2 `proc_pid_rusage` with `RUSAGE_INFO_V6`

    var ri = rusage_info_v6()
    let rc = withUnsafeMutablePointer(to: &ri) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {     // C type is rusage_info_t * (void **)
            proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
        }
    }                                                                    // 0 on success, -1 + errno

Flavors 0, 4, 5 and 6 are accepted; 7 returns `EINVAL`.

All V6 fields (SDK `<sys/resource.h>`), with how many of 442 readable pids had a non-zero value ("n.t." = not tallied):

| Field | Non-zero | Unit and meaning |
|---|---|---|
| `ri_uuid[16]` | n/a | Mach-O UUID of the main executable |
| `ri_user_time`, `ri_system_time` | 442 | **mach ticks**, cumulative |
| `ri_pkg_idle_wkups` | 242 | count |
| `ri_interrupt_wkups` | 422 | count |
| `ri_pageins` | 435 | count |
| `ri_wired_size` | 30 | bytes |
| `ri_resident_size` | 442 | bytes |
| `ri_phys_footprint` | 442 | bytes; equals `top` MEM and `footprint(1)` |
| `ri_proc_start_abstime` | 442 | mach ticks since boot |
| `ri_proc_exit_abstime` | 0 | zero while alive |
| `ri_child_user_time`, `ri_child_system_time` | 44, 51 | mach ticks of reaped children |
| `ri_child_pkg_idle_wkups`, `ri_child_interrupt_wkups`, `ri_child_pageins`, `ri_child_elapsed_abstime` | n.t. | |
| `ri_diskio_bytesread` | 420 | bytes, cumulative |
| `ri_diskio_byteswritten` | 180 | bytes, cumulative |
| `ri_cpu_time_qos_default / maintenance / background / utility / legacy / user_initiated / user_interactive` | 252 / n.t. / 353 / 290 / n.t. / 340 / 127 | mach ticks per QoS class |
| `ri_billed_system_time`, `ri_serviced_system_time` | 433, 328 | mach ticks |
| `ri_logical_writes` | 233 | bytes |
| `ri_lifetime_max_phys_footprint` | 442 | bytes |
| `ri_interval_max_phys_footprint` | 442 | bytes |
| `ri_instructions`, `ri_cycles` | 442, 442 | counts, cumulative |
| `ri_billed_energy`, `ri_serviced_energy` | 432, 323 | not own energy (see below) |
| `ri_runnable_time` | 442 | mach ticks |
| `ri_flags` | 0 | |
| `ri_user_ptime`, `ri_system_ptime` | 358, 365 | mach ticks spent on P-cores |
| `ri_pinstructions`, `ri_pcycles` | 365, 365 | P-core share of instructions and cycles |
| `ri_energy_nj` | 442 | **nanojoules**, cumulative |
| `ri_penergy_nj` | 365 | nanojoules on P-cores |
| `ri_secure_time_in_system`, `ri_secure_ptime_in_system` | 0, n.t. | |
| `ri_neural_footprint` | 3 | bytes |
| `ri_lifetime_max_neural_footprint`, `ri_interval_max_neural_footprint` | 5, n.t. | bytes |
| `ri_conclave_footprint` | 0 | |
| `ri_page_wait_time_mach` | 398 | mach ticks |
| `ri_page_cache_hits` | 433 | count |
| `ri_reserved[6]` | n/a | |

**Units, proven.** A `yes > /dev/null` child sampled over a 2005 ms window gave a raw delta of 48,062,041 for `ri_user_time + ri_system_time`. raw / wall_ns = 0.0240 = 3/125. Converted with the timebase it is 2002.6 ms = 99.9% of one core; read as nanoseconds it would be 2.4%. Cumulative check: converted total 2.31 s against `ps -o time` `0:02.31` (utime 0.16, stime 2.15 both match). `proc_taskinfo.pti_total_user/system` use the same tick unit (raw delta 48,062,053).

    var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)        // 125/3 on this Mac, 1/1 on Intel
    let (hi, lo) = ticks.multipliedFullWidth(by: UInt64(tb.numer))       // avoid overflow on long uptimes
    let ns = UInt64(tb.denom).dividingFullWidth((hi, lo)).quotient
    cpuPercent = Double(deltaNs) / Double(wallNs) * 100                  // 100 = one core
    eCoreNs = totalNs - pTimeNs                                          // there is no explicit E field

**Energy.** `watts = Double(delta ri_energy_nj) / 1e9 / seconds`.

| Load (2 s window) | CPU | P-core share | `ri_energy_nj` | Effective clock |
|---|---|---|---|---|
| `yes`, default QoS | 99.9% | 99.8% | 4.26 W (3.93 W on a second run) | 3.67 GHz, IPC 4.10 |
| `taskpolicy -b yes` (background QoS) | 95.7 to 99.5% | 0.0% | 0.110 W at 1.20 GHz; 0.190 W at 1.78 GHz | E-cores only |

Both are plausible for one M3 Pro P-core and one E-core. Not cross-checked against `powermetrics` (needs root). `ri_billed_energy` and `ri_serviced_energy` did not move for the busy loop (delta 0) while being non-zero for most long-lived pids, so they are not the process's own energy; I did not establish what they count.

Wakeups for the pure busy loop were 0 for both counters, as expected. `ri_proc_start_abstime` converts to process age: `machToNs(mach_absolute_time() - ri_proc_start_abstime)` gave 2.38 s for a child started 2.4 s earlier.

**Thread count.** `proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, 96)` then `ti.pti_threadnum`. Own uid 473/473, others `EPERM`.

### 2.3 Sweep cost (20 sweeps each, release build, 628 to 674 pids, three runs)

| Sweep | Wall = CPU (avg) | Per pid | Share of one core at 5 s |
|---|---|---|---|
| list + rusage + bsdinfo | 1.08 to 1.30 ms | 1.7 to 1.9 us | 0.021 to 0.026% |
| list + rusage only | 0.60 to 0.77 ms | 0.9 to 1.2 us | 0.012 to 0.015% |
| list + rusage only, reused buffers | 0.60 to 0.78 ms | same | same (allocation is not the cost) |
| list + rusage + taskinfo | 1.02 to 1.43 ms | 1.6 to 2.1 us | 0.020 to 0.029% |
| list + rusage + bsdinfo + taskinfo + proc_pidpath | 3.0 to 3.7 ms | 4.8 to 5.5 us | 0.06 to 0.07% |

The failing calls for other-uid pids are included in these times (they fail fast). Adding every other per-pid scan each sweep (cwd 0.66, responsibility 0.64, args 3.4, ports 1.55, NStat 1.1 ms) totals about 8.5 ms = 0.17% of one core at 5 s, still inside the 0.5% budget. Args, cwd, path, responsibility and bundle identity are static or slow-moving, so the steady state is the 0.6 ms rusage-only sweep.

### 2.4 Accuracy against `top` and `footprint`

`top -l 4 -s 3 -pid <pid> -stats pid,cpu,mem`, our rusage delta taken around the whole run (about 9.7 s). Three runs.

| Child | Ours | top sample 2 | top samples 3 and 4 | Diff vs sample 2 | Diff vs samples 3-4 |
|---|---|---|---|---|---|
| `yes > /dev/null` | 99.5 to 99.7% | 87.4 to 88.5% | 99.4 to 99.9% | +11.2 to +14.6 points | **-0.84 to +0.04 points** |
| own duty-cycle loop (35% target, 200 MiB dirty) | 33.3 to 33.5% | 29.1 to 30.2% | 32.9 to 34.1% | +3.2 to +5.2 points | **-0.35 to -0.12 points** |

**`top -l 2`'s second sample is biased low by about 12% relative.** Proof from top itself: between its samples 1 and 2 its TIME column advanced 3.06 s (01.45 to 04.51) while it printed 87.9%; samples 3 to 5 printed 99.5 to 99.9%. Use sample 3 onward as the reference.

Memory:

| Child | `ri_phys_footprint` | `top` MEM | `footprint <pid>` | Diff |
|---|---|---|---|---|
| `yes` | 1,032,408 B | 1008K (1,032,192 B) | 1008 KB | +216 B (0.02%) |
| duty-cycle loop | 211,485,224 to 211,550,760 B (201.7 MiB) | 202M | 202 MB | -0.12 to -0.15% (top rounds) |

`ri_resident_size` is a different number and moves with the compressor (108.6 MiB in one run and 206.4 MiB in another for the same 201.7 MiB footprint). Show `ri_phys_footprint`.

### 2.5 Working directory

    var vi = proc_vnodepathinfo()                                           // 2352 bytes
    proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vi, Int32(MemoryLayout<proc_vnodepathinfo>.size))
    let cwd = withUnsafeBytes(of: &vi.pvi_cdir.vip_path) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }

Own uid 462/462, others 0/204 (`EPERM`). 0.99 us/pid. Of the own pids: 250 at `/`, 178 under the home directory, 4 at home, 9 elsewhere. GUI apps sit at `/`; shells, agent sessions, dev servers and MCP servers sit in the project directory, which is what the worktree attribution needs. `pvi_rdir` is the chroot directory.

### 2.6 Responsible process and pid to app

C declaration (private, exported by `/usr/lib/system/libquarantine.dylib`, re-exported by libSystem, no linker flag):

    pid_t responsibility_get_pid_responsible_for_pid(pid_t pid);

Both ways work: the declaration in a C target header, or in Swift:

    @_silgen_name("responsibility_get_pid_responsible_for_pid")
    func responsibility_get_pid_responsible_for_pid(_ pid: pid_t) -> pid_t

Returns the pid itself when the process is its own responsible process. Own uid: 300 self, 162 another pid, 0 failures. Other uid: 203 of 203 failed (<= 0).

Observed against the ppid walk (highest ancestor below launchd); they disagreed for 97 of 462 own pids:

| Process | ppid walk says | Responsible pid says |
|---|---|---|
| Electron / Chrome helpers (`… Helper (Renderer)`, GPU, Plugin) | the app | the app (same) |
| XPC services (ppid is launchd) | themselves | **the app that uses them** |
| `com.apple.Virtualization.VirtualMachine` (Docker's VM, ppid launchd) | itself | **`com.docker.backend`** |
| All Docker Desktop processes | `com.docker.backend` | `com.docker.backend` (11 processes) |
| `zsh` in a terminal emulator (Warp) | the terminal | the terminal (same) |
| Claude Code session started by the Claude desktop app | Claude.app | **itself** (the app starts it through a `disclaimer` helper) |
| Everything a Claude Code session spawns: `zsh -c`, `node` MCP servers, compilers, `curl`, this spike | Claude.app | **that session's pid** |

So one call gives the grouping the product wants: helpers and XPC services fold into their app, the VM folds into Docker, and each agent session is the root of its own subtree (25 processes under one session during the run). Not observed: a `node` typed by hand into a terminal. Shells under Warp resolved to Warp, and children of a shell under an agent session resolved to the session, so a hand-started `node` is expected to resolve to the terminal app; verify when one is running.

pid to app, Foundation only:

1. `proc_pidpath(pid)`.
2. Outermost bundle: the path up to and including the **first** component ending in `.app` (`/Applications/Foo.app/Contents/Frameworks/Foo Helper.app/…` gives `/Applications/Foo.app`).
3. Read `<bundle>/Contents/Info.plist` with `PropertyListSerialization`; keys `CFBundleName`, `CFBundleDisplayName` (often absent), `CFBundleIdentifier`. 68 to 96 us per bundle uncached. `Bundle(path:)` returns the same values but caches instances process-wide and cost 80 ms on its first pass over 61 bundles.

298 of 451 own pids are not inside any `.app` (daemons, CLI tools): for those use the responsible pid's bundle, else the executable name.

What `NSRunningApplication` would add (measured with AppKit in the spike only): `activationPolicy` (11 regular, 48 accessory, 42 prohibited), `isActive`, `isHidden`, `launchDate`, `icon`, `localizedName`. It resolves only 101 of 462 own pids and 18 of 88 helpers, so it cannot replace the libproc route. One real difference: for Docker it reports `com.electron.dockerdesktop` / "Docker Desktop" (the nested UI app) where the outermost bundle gives `com.docker.docker` / "Docker". Bundle id matched for the other 10 of 11 regular apps.

### 2.7 Command line

    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = buffer.count                       // one reused buffer of kern.argmax bytes (1,048,576)
    sysctl(&mib, 3, &buffer, &size, nil, 0)

Layout: `int32 argc` | exec path, NUL | NUL padding | `argv[0]` NUL … `argv[argc-1]` NUL | environment. **Stop after `argc` strings**: what follows is the environment, which can hold secrets. Own uid 462/462, others `EINVAL`. 5.1 us/pid (the size-only query costs 2.8 us/pid by itself, so skip it and pass the big buffer).

### 2.8 Listening ports

    let need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)                 // BYTES needed
    let got  = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * MemoryLayout<proc_fdinfo>.stride))
    // for each fds[i] where proc_fdtype == UInt32(PROX_FDTYPE_SOCKET):
    var si = socket_fdinfo()                                                // 792 bytes
    proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &si, Int32(MemoryLayout<socket_fdinfo>.size))

- TCP listener: `si.psi.soi_kind == Int32(SOCKINFO_TCP)` and `si.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN`; socket info in `…pri_tcp.tcpsi_ini`.
- UDP: `soi_kind == Int32(SOCKINFO_IN)` and `si.psi.soi_protocol == IPPROTO_UDP`; socket info in `…pri_in`; skip port 0.
- Port: `insi_lport` is an `Int32` holding the port in **network byte order**: `UInt16(truncatingIfNeeded: ini.insi_lport).bigEndian`.
- Family: `insi_vflag & INI_IPV4`, `& INI_IPV6`; both set means a dual-stack socket (lsof prints it once, as `*:port`).
- Address: IPv4 is `insi_laddr.ina_46.i46a_addr4`, IPv6 is `insi_laddr.ina_6`; `inet_ntop` either.
- Gotcha: `insi_laddr` and `insi_faddr` import as two different anonymous union types, so one helper cannot take both.

Result: 33 listening sockets, 27 distinct pid:port, identical to lsof's 27. Docker-published ports appear as listeners of `com.docker.backend`, not of a container: map them through the Docker API `Ports[].PublicPort`. Each Claude Code session held one listener on `127.0.0.1:<ephemeral>`.

### 2.9 Per-process network bytes

(a) Not available from rusage or proc_info.

(b) **Usable for own-uid processes: `NetworkStatistics.framework`.** Loaded with `dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_LAZY)` and `dlsym`, so a missing symbol degrades instead of failing at launch. C shapes:

    NStatManagerRef NStatManagerCreate(CFAllocatorRef, dispatch_queue_t, void (^)(NStatSourceRef, void *));
    void NStatManagerDestroy(NStatManagerRef);
    void NStatManagerAddAllTCP(NStatManagerRef);
    void NStatManagerAddAllUDP(NStatManagerRef);
    void NStatManagerQueryAllSources(NStatManagerRef, void (^)(void));              // fires counts blocks
    void NStatManagerQueryAllSourcesDescriptions(NStatManagerRef, void (^)(void));  // fires description blocks
    void NStatSourceSetCountsBlock(NStatSourceRef, void (^)(CFDictionaryRef));
    void NStatSourceSetDescriptionBlock(NStatSourceRef, void (^)(CFDictionaryRef));
    void NStatSourceSetRemovedBlock(NStatSourceRef, void (^)(void));

Sequence: create with a serial queue and a new-source block; inside it set the three per-source blocks; `AddAllTCP`; `AddAllUDP`; then call `NStatManagerQueryAllSources` each refresh and wait for its completion block.

- Key constants resolve to these strings: `kNStatSrcKeyPID` = `"processID"`, `kNStatSrcKeyProcessName` = `"processName"`, `kNStatSrcKeyRxBytes` = `"rxBytes"`, `kNStatSrcKeyTxBytes` = `"txBytes"`, `kNStatSrcKeyRxPackets` = `"rxPackets"`, `kNStatSrcKeyTxPackets` = `"txPackets"`, `kNStatSrcKeyProvider` = `"provider"` (`"TCP"` / `"UDP"`), `kNStatSrcKeyLocal` = `"localAddress"`, `kNStatSrcKeyRemote` = `"remoteAddress"`, `kNStatSrcKeyInterface` = `"interface"`, `kNStatSrcKeyTCPState` = `"TCPState"`, `kNStatSrcKeyEPID` = `"epid"`, `kNStatSrcKeyUUID` = `"uuid"`, plus `rxWiFiBytes`, `rxWiredBytes`, `rxCellularBytes` and the tx twins. Other keys present: `uniqueProcessID`, `startAbsoluteTime`, `durationAbsoluteTime`, `rttAverage`, `txRetransmittedBytes`. Numbers are `NSNumber`.
- **Byte counters are filled only in the counts dictionaries.** The description dictionaries have the same keys but `rxBytes`/`txBytes` were 0 in 173 of 173; the counts dictionaries were non-zero in 130 of 173. The counts dictionary also carries `processID`, so the description query is not needed.
- Coverage: 28 pids, all own uid. nettop saw 13 more, all root or other users.
- Agreement: every pid within 5% of nettop's bytes (27/27, 28/28, 25/25 across runs).
- Cost: 1.06 ms wall, 1.13 ms CPU per refresh for about 190 sources.
- A source is one open flow. Counters are per flow since it opened and vanish when it closes. For per-process totals keep the manager alive, remember the last counts per source, and add deltas.
- Swift gotcha: in a `@convention(c)` function type, block parameters are non-escaping by default. The framework keeps them, so they must be `@escaping`, or the process traps with "closure argument passed as @noescape to Objective-C has escaped". Callbacks arrive on the manager's queue: the collector needs a lock and `@unchecked Sendable`. Sources were held as `UnsafeMutableRawPointer` (no ARC traffic).

(c) **Usable for all users: `/usr/bin/nettop -P -L 1 -x -n -J bytes_in,bytes_out`.** Runs without root (it carries `com.apple.private.network.statistics`). Output is CSV: header `,bytes_in,bytes_out,` then `<name truncated to 15 chars>.<pid>,<in>,<out>,`. Parse the pid after the last dot. **`-n` is required**: without it one sample took 5.1 s. With it: 84 ms wall and 16 ms CPU through Foundation `Process`, 10 ms in a shell. Same open-flows-only semantics as (b).

Plainly: use (b) in-process for own-uid processes every sweep; use (c) at a slow cadence only if system daemons' traffic must be shown.

### 2.10 Unprivileged ICMP and the default gateway

    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)          // works as uid 502, no entitlement
    // SO_RCVTIMEO = 2 s. Packet: type 8, code 0, checksum, identifier, sequence (big-endian), 56 payload bytes.
    // Checksum: 16-bit ones'-complement sum over the ICMP message. sendto() a sockaddr_in. recv().

- The reply **includes the IPv4 header**: if `buf[0] >> 4 == 4`, skip `(buf[0] & 0x0f) * 4` bytes; TTL is `buf[8]`.
- The identifier came back unchanged: match type 0 plus your own identifier and sequence, and ignore anything else until the timeout.
- Measured: LAN gateway 3 of 3 replies, 4.2 to 4.6 ms (one run had a 28 ms outlier on Wi-Fi), TTL 64.
- **Caveat seen here:** 1.1.1.1 answered in 0.6 to 1.0 ms with TTL 64, faster than the LAN gateway. A packet-tunnel VPN was running, so that reply almost certainly came from the tunnel, not from the internet. The engine must not label that number "internet latency" when a tunnel is in the path.

Gateway without shelling out, both verified to return the same address and `en0`:

    // A: routing table. 0.032 ms.
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_GATEWAY]
    // Walk rt_msghdr records (rtm_msglen). Sockaddrs follow the header in RTA bit order (rtm_addrs),
    // each padded: len == 0 ? 4 : 1 + ((len - 1) | 3). Default route = RTAX_DST 0.0.0.0, RTF_GATEWAY set,
    // RTF_IFSCOPE clear. Gateway = RTAX_GATEWAY sockaddr_in. Interface = if_indextoname(rtm_index).

    // B: configd. 0.028 ms. import SystemConfiguration
    SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString)   // ["Router", "PrimaryInterface", "PrimaryService"]

### 2.11 Docker-compatible sockets

| Path | Result |
|---|---|
| `~/.docker/run/docker.sock` | socket, `/_ping` 200 `OK` |
| `/var/run/docker.sock` | symlink to the path above, 200 `OK` |
| `~/.orbstack/run/docker.sock`, `~/.colima/default/docker.sock`, `~/.rd/docker.sock`, `~/.local/share/containers/podman/machine/podman.sock` | absent |

Transport: `socket(AF_UNIX, SOCK_STREAM, 0)`, `sockaddr_un` (`sun_path` is 104 bytes), `connect`, then

    GET <path> HTTP/1.1\r\nHost: localhost\r\nAccept: application/json\r\nConnection: close\r\n\r\n

Read to EOF, split at `\r\n\r\n`, and de-chunk when the header has `Transfer-Encoding: chunked`. Set `SO_NOSIGPIPE` and send/receive timeouts. Only GETs were issued.

| Call | Time | Keys |
|---|---|---|
| `/_ping` | 1.05 ms | body `OK` |
| `/version` | 5.2 ms | `Version`, `ApiVersion`, `MinAPIVersion`, `Os`, `Arch`, `KernelVersion`, `Platform.Name`, `Components`, `GitCommit`, `GoVersion`, `BuildTime` |
| `/containers/json?all=1` | 26 ms (13 containers, 38.7 KB) | below |
| `/containers/<id>/stats?stream=false&one-shot=true` | 1.5 to 1.7 ms | below |
| `/containers/<id>/stats?stream=false` | 1.4 to 1.9 s | same keys, `precpu_stats` filled |

Container list element:

- name: `Names[0]` (leading `/`); id: `Id`; image: `Image`, `ImageID`
- state: `State` (`running`, `exited`, `restarting` seen), human text `Status`, `Health.Status`, `Created` (Unix seconds)
- compose: `Labels["com.docker.compose.project"]`, `["com.docker.compose.service"]`, `["com.docker.compose.project.working_dir"]` (the project directory, useful for worktree attribution), `["com.docker.compose.project.config_files"]`, `["com.docker.compose.container-number"]`, `["com.docker.compose.oneoff"]`. All 13 containers here carried the project label.
- ports: `Ports[]` = `{IP, PrivatePort, PublicPort, Type}`
- also `Command`, `HostConfig.NetworkMode`, `NetworkSettings.Networks.<name>`, `Mounts[]` = `{Type, Name, Source, Destination, Driver, Mode, RW, Propagation}`

Stats:

- CPU: `cpu_stats.cpu_usage.total_usage` (ns), `cpu_stats.system_cpu_usage` (ns, summed over the VM's CPUs: it advanced 4.03e9 in 2 s with 2 CPUs), `cpu_stats.online_cpus`, also `usage_in_usermode`, `usage_in_kernelmode`, `throttling_data`.
  `cpu% = (Δtotal_usage / Δsystem_cpu_usage) × online_cpus × 100` (100 = one VM core). Measured (29,150,000 / 4,030,000,000) × 2 × 100 = 1.45%.
  **In a one-shot reply `precpu_stats` has no `system_cpu_usage` and `total_usage` is 0**, so keep the previous sample and diff two calls.
- Memory: `memory_stats.usage`, `memory_stats.limit`, `memory_stats.stats.inactive_file` (cgroup v2 names: `anon`, `file`, `active_file`, `inactive_anon`, …). What `docker stats` shows is `usage - inactive_file`: 72,564,736 - 59,117,568 = 13,447,168 B (12.8 MiB), 0.33% of the 4,107,407,360 B limit. That limit matched the VM's memory (`--memoryMiB 4096`), not a per-container cap.
- Network: `networks.<interface>.rx_bytes`, `.tx_bytes` (also `rx_packets`, `tx_packets`, `*_errors`, `*_dropped`), cumulative. Sum over interfaces.
- Block I/O: `blkio_stats.io_service_bytes_recursive[]` = `{major, minor, op, value}`, `op` is `read` or `write` (compare case-insensitively); sum `value` per op. The other `blkio_stats.*` arrays were `null`.
- Processes: `pids_stats.current`, `num_procs`. Timestamps: `read`, `preread`.

Cost per refresh = one list call (26 ms) + one one-shot stats call per running container (1.6 ms × 5 here), nearly all of it wall time waiting on the daemon.

Host side: the containers' real memory and CPU live in `com.apple.Virtualization.VirtualMachine`, whose responsible pid is `com.docker.backend`. `com.docker.virtualization` argv carries the VM size (`--cpus 2 --memoryMiB 4096` here).

Apple `container`: not installed (`which container` finds nothing; not in `/usr/local/bin`, `/opt/homebrew/bin`, `/usr/bin`).

### 2.12 Coding-tool local files (paths, formats, key names only)

**Claude Code: limit window and reset time exist locally, as a cache.**

- `~/.claude.json` (JSON), key `cachedUsageUtilization`:
  - `fetchedAtMs` (Unix ms), `accountUuid`, `utilization`
  - `utilization.five_hour` and `utilization.seven_day`: `utilization` (integer percent), `resets_at` (ISO-8601 with offset), `limit_dollars`, `used_dollars`, `remaining_dollars`, `locked_reason`
  - `utilization.limits[]`: `kind` (`session`, `weekly_all`, `weekly_scoped` seen), `group` (`session`, `weekly`), `percent`, `resets_at`, `is_active`, `severity`, `scope`
  - also `utilization.extra_usage` (`is_enabled`, `monthly_limit`, `used_credits`, `utilization`, …), `utilization.spend` (`percent`, `used.{amount_minor, currency, exponent}`, `limit`, `cap`, …), and `seven_day_opus`, `seven_day_sonnet` (null here)
  - **Staleness:** the cache here was 264 hours old and both `resets_at` values were in the past, although seven sessions were running. Treat it as "last known", show its age, and discard a window whose `resets_at` has passed.
- `~/.claude/sessions/<pid>.json` (JSON, one per live session; 7 files, 7 live pids, file name equals the pid): `pid`, `sessionId`, `cwd`, `kind` (`interactive`), `entrypoint` (`claude-desktop`), `name`, `status` (`busy` / `idle`), `statusUpdatedAt`, `startedAt` (Unix ms), `updatedAt`, `procStart`, `version`, `hostSessionId`, `messagingSocketPath`. This maps a pid straight to a session, its project directory and whether it is working.
- `~/.claude/projects/<cwd with "/" replaced by "-">/<session uuid>.jsonl` (JSON Lines; 695 files): lines with `type: "assistant"` carry `timestamp`, `sessionId`, `cwd`, `gitBranch`, `requestId`, `isSidechain`, `message.model` and `message.usage` = `input_tokens`, `output_tokens`, `cache_creation_input_tokens`, `cache_read_input_tokens`, `cache_creation.{ephemeral_5m_input_tokens, ephemeral_1h_input_tokens}`, `output_tokens_details.thinking_tokens`, `server_tool_use.{web_search_requests, web_fetch_requests}`, `service_tier`. Usage log per message; no limit in these files. Sub-agent logs sit in a `subagents/` folder beside the session file. These files also hold the conversation: read only the listed keys.
- `~/.claude/stats-cache.json`: `dailyActivity[]` (`date`, `messageCount`, `sessionCount`, `toolCallCount`), `dailyModelTokens[]` (`date`, `tokensByModel`), `modelUsage.<model>` (`inputTokens`, `outputTokens`, `cacheReadInputTokens`, `cacheCreationInputTokens`, `costUSD`, …), `totalMessages`, `totalSessions`, `hourCounts`, `lastComputedDate`.
- `~/.claude.json` `projects.<absolute cwd>`: `lastSessionId`, `lastCost`, `lastTotalInputTokens`, `lastTotalOutputTokens`, `lastTotalCacheReadInputTokens`, `lastTotalCacheCreationInputTokens`, `lastDuration`, `lastModelUsage`.
- Do not read: `oauthAccount` (identity) in `~/.claude.json`.

**Codex: limit window and reset time exist locally, inside the session logs.**

- `~/.codex/sessions/YYYY/MM/DD/rollout-<timestamp>-<uuid>.jsonl` (JSON Lines; 15 files, newest 11 days old). Each line: `type`, `timestamp`, `ordinal`, `payload`.
- Lines with `type: "event_msg"` and `payload.type: "token_count"`:
  - `payload.rate_limits.primary` and `.secondary`: `used_percent` (float), `window_minutes` (300 and 10080 seen: 5 hours and 7 days), `resets_at` (Unix seconds)
  - `payload.rate_limits`: also `plan_type`, `limit_id`, `limit_name`, `credits.{has_credits, unlimited, balance}`, `rate_limit_reached_type`
  - `payload.info.total_token_usage` and `.last_token_usage`: `input_tokens`, `cached_input_tokens`, `cache_write_input_tokens`, `output_tokens`, `reasoning_output_tokens`, `total_tokens`; `payload.info.model_context_window`
- `type: "session_meta"` payload: `id`, `session_id`, `cwd`, `cli_version`, `originator`, `source`, `timestamp`. `type: "turn_context"` payload: `cwd`, `model`, `effort`. `type: "token_usage_record"` payload: `turn_token_usage`, `thread_token_usage`, `session_id`.
- The newest `token_count` event of the newest rollout file is the freshest limit reading; it is only as fresh as the last Codex turn (both `resets_at` values here were in the past). Read the file tail, not the whole file.
- Do not read: `~/.codex/auth.json` (tokens).

**Cursor: nothing local about usage or limits.**

- `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` (SQLite; tables `ItemTable`, `cursorDiskKV`, `composerHeaders`). Open read-only with `file:<path>?mode=ro&immutable=1` so the running app's WAL is never touched. `ItemTable` keys under `cursorAuth/`: `stripeMembershipType`, `stripeSubscriptionStatus` (plan and status only), plus tokens that must not be read (`accessToken`, `refreshToken`). Zero keys mention usage, quota, rate limit or resets.
- `~/.cursor/`: `cli-config.json` (model and auth info, no usage), `ai-tracking/ai-code-tracking.db` (SQLite: `ai_code_hashes`, `scored_commits`, `conversation_summaries`, `tracking_state`; AI-authored-line accounting, not usage against a limit), `chats/`, `projects/`.
- Cursor usage against a plan would need its server API. Not attempted (no network allowed in this spike).

## 3. Recognition patterns (item 7)

Observed on this Mac unless marked NOT OBSERVED. Arguments were inspected in redacted form; no prompt, token or file content is reproduced here.

**Claude Code session started by the Claude desktop app (7 running)**

- Executable: `~/Library/Application Support/Claude/claude-code/<version>/<build id>/claude.app/Contents/MacOS/claude`; process name `claude`; bundle `com.anthropic.claude-code`, `CFBundleName` "Claude Code".
- `argv[0]` is that same path; flags include `--output-format stream-json`, `--input-format stream-json`, `--model=<model id>`, `--effort=<level>`, `--permission-mode=<mode>`, optionally `--resume=<session uuid>`. Model and effort can be shown from argv.
- Parent: `/Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- <claude path> <same flags>`. Because of it the session is **its own responsible process**, while the ppid chain ends at Claude.app.
- Its cwd (2.5) is the project directory. `~/.claude/sessions/<pid>.json` confirms it and adds `sessionId`, `status`, `name`.
- One TCP listener on `127.0.0.1:<ephemeral port>` per session.
- Rule: `basename(exec path) == "claude"` AND `basename(argv[0]) == "claude"` AND responsible pid == own pid. Everything whose responsible pid is that pid belongs to the session.
- **False positive to exclude:** the `claude` binary re-executes itself as embedded tools. Seen: process name `claude`, same exec path, `argv[0] == "ugrep"`. Hence the `argv[0]` test.
- Children seen: `/bin/zsh -c <command>` (tool calls), `node ~/.npm/_npx/<hash>/node_modules/.bin/<server>` and `npm exec <package>` (MCP servers, cwd = project directory), compilers.

**Claude Code started from a terminal: NOT OBSERVED running.** On disk: `~/.local/bin/claude` is a symlink to `~/.local/share/claude/versions/<version>` (the file is named after the version). Match on the exec path prefix `~/.local/share/claude/versions/` or `basename(argv[0]) == "claude"`. Its responsible pid is expected to be the terminal app. Verify the process name when one is running.

**Codex: NOT OBSERVED running.** On disk: `~/.local/bin/codex` is a symlink to `~/.codex/packages/standalone/current/bin/codex` (Mach-O arm64). Match on exec path under `~/.codex/packages/` or `basename == "codex"`. Session logs are described in 2.12.

**Cursor: installed (`/Applications/Cursor.app`, `~/.local/bin/cursor`), NOT OBSERVED running.**

**Docker Desktop (11 processes, all with responsible pid = the first `com.docker.backend`)**

| Process name | Executable / args |
|---|---|
| `com.docker.backend` | `/Applications/Docker.app/Contents/MacOS/com.docker.backend`; three instances: no args (root), `services`, `fork` |
| `com.docker.virtualization` | `…/MacOS/com.docker.virtualization --kernel … --disk …/Docker.raw --cpus <n> --memoryMiB <n> …` (VM size is in argv) |
| `com.apple.Virtualization.Virtua` (31-char truncation of `…VirtualMachine`) | `/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine`; ppid launchd; **responsible pid `com.docker.backend`**. This process holds the containers' memory and CPU. |
| `com.docker.build` | `…/MacOS/com.docker.build` |
| `docker-agent` | `/Applications/Docker.app/Contents/Resources/cli-plugins/docker-agent serve api …` |
| `Docker Desktop`, `Docker Desktop Helper (Renderer / GPU / …)` | `/Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/MacOS/Docker Desktop` (Electron UI) |

cwd of the backend processes: `~/Library/Containers/com.docker.docker/Data`. Rule: outermost bundle id `com.docker.docker`, or responsible pid's name `com.docker.backend`. The generic rule for any VM-based runtime: a `com.apple.Virtualization.VirtualMachine` process, attributed through its responsible pid.

**Electron / Chromium helpers:** name `<App> Helper` or `<App> Helper (Renderer|GPU|Plugin)`, path `<App>.app/Contents/Frameworks/<App> Helper (…).app/…`, args `--type=renderer|gpu-process|utility` and for utilities `--utility-sub-type=<service>`. Responsible pid is the app.

**Model servers: NONE RUNNING, so nothing verified.** `ollama` and `lms` are not on PATH, no Ollama or LM Studio app is installed (`~/.ollama` exists as a leftover directory). Expected patterns, to verify on a machine that runs them: `ollama serve` (and its runner children), `lms` / LM Studio helpers, `python -m mlx_lm.server` (argv contains `mlx_lm.server`), `llama-server`. For interpreter-hosted servers the rule must look at argv beyond `argv[0]` (script path or `-m <module>`), as the MCP `node` servers above show.

## 4. What did not work

- **Everything per-process for other users' and root processes**: `proc_pid_rusage`, `PROC_PIDTBSDINFO`, `PROC_PIDTASKINFO`, `PROC_PIDVNODEPATHINFO`, `PROC_PIDLISTFDS` return `EPERM` (errno 1); `KERN_PROCARGS2` returns `EINVAL` (errno 22); `proc_name` returns 0; the responsibility call returns <= 0. 203 of 676 pids. `sandbox_check` reports the process is not sandboxed, so this is the OS policy on 27.2.1.
- **`proc_pidpath` for pid 0**: `ESRCH`.
- **`RUSAGE_INFO` flavor 7**: `EINVAL`. V6 is the ceiling.
- **`ri_billed_energy` as a watts source**: delta 0 for a loop burning 4 W.
- **Network bytes from rusage / proc_info**: no field exists.
- **NetworkStatistics for other users' flows**: not delivered to an unentitled client (0 of 13).
- **NStat description dictionaries for byte counts**: `rxBytes`/`txBytes` are always 0 there; only the counts dictionaries are filled.
- **`nettop` without `-n`**: works but takes 5.1 s per sample.
- **`top -l 2` as a CPU reference**: its second sample under-reports by about 12% relative.
- **Docker stats without `one-shot`**: blocks 1.4 to 1.9 s per container.
- **`precpu_stats` in one-shot replies**: zeroed.
- **Cursor**: no local usage or limit data.
- **Swift import gaps**: `PROC_PIDPATHINFO_MAXSIZE` and all `*_SIZE` macros are not visible; variadic `sandbox_check` is not imported (reached through `dlsym`); `@convention(c)` block parameters must be `@escaping`.
- **Not testable here**: OrbStack / Colima / Rancher / Podman sockets (absent), Apple `container` (not installed), Codex / Cursor / terminal-launched Claude Code / any model server as live processes (none running), energy against `powermetrics` (needs root), a hand-started `node` under a terminal.
- **ICMP to 1.1.1.1** technically worked, but the 0.6 ms TTL-64 reply came through an active VPN tunnel, so it is not a valid internet latency figure on this machine.
