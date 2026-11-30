# Capabilities on this Mac

What each data source does for an unprivileged, unsandboxed process, checked by running code on my Mac. Anything marked "No" is shown as unavailable (a dash with a reason) in the product, never as zero and never as a guess.

- **Machine:** MacBook Pro `Mac15,6`, Apple M3 Pro, 11 cores (6 efficiency `cpu0` to `cpu5`, 5 performance `cpu6` to `cpu10`), 18 GB, macOS 27.2.1 (26B131).
- **Date:** 2026-11-28.
- **Evidence:** a throwaway hardware spike run on 2026-11-28 (its code was removed once its findings were recorded here), and the engine's own live tests (`Tests/SightglassEngineTests/SystemSourceTests.swift`).
- **Cost:** wall time per call, mean, from `ContinuousClock` over 200 to 1000 iterations. Where the thread mostly waits on another process (SMC, HID), the CPU cost is given too.

## System sources

| Source | Works | Cost per sample | Notes |
|---|---|---|---|
| Per-core CPU ticks, `host_processor_info` | Yes | 4.7 µs (11 cores) | 1/100 s ticks, 32-bit. The array must be freed each call. |
| Core layout, `IODeviceTree:/cpus` `cluster-type` | Yes | 153 µs, once | Efficiency cores are the low indices. Never assume the count. |
| Load average, `getloadavg` | Yes | 0.4 µs | |
| Memory, `host_statistics64(HOST_VM_INFO64)` | Yes | 0.5 µs | Page size 16 KB. Checked against `top` and `vm_stat`; not against the Activity Monitor window (assistive access denied). |
| Swap, `vm.swapusage` | Yes | 0.6 µs | |
| Memory pressure, `kern.memorystatus_vm_pressure_level` | Yes | 1.2 µs | 1 normal, 2 warning, 4 critical. "normal" and "warning" were seen and matched `sysctl`. |
| Memory pressure dispatch source | Created, no event seen | n/a | Fires only on a change; no change happened. Not relied on. |
| Interface bytes, `getifaddrs` / `NET_RT_IFLIST2` | **No (wrong values)** | 769 µs / 82 µs | Byte counters are truncated to 32 bits and rounded down to 1024 for this process. |
| Interface bytes, sysctl `IFMIB_IFDATA` | **Yes, exact 64-bit** | 0.5 µs per interface | Used by the engine. |
| Primary interface, `SCDynamicStore` | Yes | 92 µs | Cached for 3 s. |
| Interface names, `SCNetworkInterfaceCopyAll` | Yes | 2.9 ms | Cached for 60 s. |
| Battery charge and time, `IOPSCopyPowerSourcesInfo` | Yes | 50 µs | Only tested on AC power with a full battery. |
| Battery health and cycles, `AppleSmartBattery` | Yes | 3 µs per key | Capacity keys moved under `BatteryData`. None of them gives System Settings' "Maximum Capacity" (raw ÷ design 90.2%, nominal ÷ design 92.6%, System Settings 93%), so health is read from `system_profiler SPPowerDataType -json` (87 ms), at most once an hour. |
| Battery temperature, `AppleSmartBattery` | **No** | n/a | Key removed. Available from SMC `TB0T` to `TB2T` instead. |
| System power, `PowerTelemetryData.SystemLoad` | Stale | 12 µs | Refreshes every 60 s. Used only as an estimate when SMC fails. |
| System power, SMC `PSTR` | Yes | 182 µs wall, 16 µs CPU | Updates every second. Used by the engine. |
| GPU utilisation and memory, `IOAccelerator` `PerformanceStatistics` | Yes | 20 µs | Changes every sample. |
| Temperatures, HID sensor services | Yes, limited | 1.4 ms wall per sensor | 45 of 46 answer, but no name identifies CPU cores or GPU. Used only for the SSD (`NAND CH0 temp`). |
| Temperatures, SMC `Tp*`, `Te*`, `Tg*`, `TB*T` | Yes | 182 µs wall, 16 µs CPU per key | Mapped to performance cores, efficiency cores and GPU by load tests. 79 keys every 5 s ≈ 1.3 ms CPU. |
| Fan speed, SMC `FNum`, `F<n>Ac`, `Mn`, `Mx` | Yes, read only | 182 µs per key | 2 fans. Nothing in the app can write to the SMC. |
| CPU, ANE and DRAM energy, IOReport Energy Model | **No (frozen)** | n/a | 195 of 196 channels did not move under load. Confirms PRD §4.5. |
| GPU energy, IOReport `GPU Energy` | Yes | 1.4 to 1.9 ms with residency | Used for GPU power while a view shows it (Power panel, `vitals`). Unit nJ. Checked 2026-11-30 against the SMC's instant GPU power key `PG0C` averaged over the same seconds: 0.43 W against 0.42 W at idle over five 1 s windows. |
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
- **Coding-tool files** are opened only after you allow it for that tool (asked once in the AI view, changeable in Settings › Privacy); before that the card shows a dash with the reason.
- **Coding-tool quotas** come from each tool's own source where one exists (see "Coding-tool plan usage" below): Codex's app server, Claude Code's status-line payload. Cursor has none, so it shows a dash with the reason and a labelled estimate.

## Not tested yet

- Anything on battery power (discharge figures, time to empty, which SMC power key to show).
- Memory pressure warning and critical, and thermal states other than nominal.
- External disks, Ethernet, a second network link.
- Any chip other than M3 Pro.

## Accuracy against top

PRD §9 asks per-app CPU and memory to agree with a reference tool sampled over the same window, to within 2 percentage points of CPU and 5% of memory.

### Method

`scripts/accuracy-check.sh 5` runs both tools over the same window:

1. `top -l 3 -s 5 -o cpu -stats pid,command,cpu,mem` takes three samples five seconds apart.
2. Five seconds after `top` starts (at its second sample), `sightglass top --processes --json --interval 5` takes its two process sweeps five seconds apart, so its window matches `top`'s third sample.
3. Rows are joined by pid; processes under 1% CPU in both tools are left out.

`top`'s second sample is not used. The process spike showed that it under-reports a busy process by about 12% (top's own TIME column advanced 3.06 s in a window where it printed 87.9%).

Memory is compared as the physical footprint (`ri_phys_footprint`), which is what `top`'s MEM column and Activity Monitor show. `top` rounds it to whole megabytes, which accounts for most of the small differences.

### Result, 2026-11-28, MacBook Pro M3 Pro, macOS 27.2.1

| Process | Sightglass CPU | top CPU | Difference | Sightglass memory | top memory | Difference |
|---|---|---|---|---|---|---|
| Spotify Helper (Renderer) | 107.8% | 107.7% | +0.1 | 687.4 MB | 687.0 MB | +0.1% |
| Pingoo | 19.2% | 19.2% | +0.0 | 153.7 MB | 154.0 MB | −0.2% |
| Docker's virtual machine | 15.5% | 15.2% | +0.3 | 4,146.7 MB | 4,147.0 MB | −0.0% |
| Claude Helper | 10.0% | 10.4% | −0.4 | 604.6 MB | 612.0 MB | −1.2% |
| Google Chrome Helper | 9.6% | 9.4% | +0.2 | 163.5 MB | 164.0 MB | −0.3% |
| Claude Helper (Renderer) | 7.6% | 7.9% | −0.3 | 1,168.9 MB | 1,167.0 MB | +0.2% |
| Claude | 6.4% | 6.2% | +0.2 | 339.8 MB | 340.0 MB | −0.0% |
| claude | 5.1% | 4.9% | +0.2 | 351.3 MB | 351.0 MB | +0.1% |
| NotificationCenter | 4.9% | 4.8% | +0.1 | 118.6 MB | 119.0 MB | −0.4% |
| Telegram | 2.3% | 2.3% | +0.0 | 436.0 MB | 436.0 MB | −0.0% |
| MacPacketTunnel | 1.8% | 1.7% | +0.1 | 60.6 MB | 61.0 MB | −0.6% |
| Sightglass | 2.0% | 1.6% | +0.4 | 16.7 MB | 17.0 MB | −1.6% |
| Google Chrome | 1.6% | 1.5% | +0.1 | 398.4 MB | 398.0 MB | +0.1% |

**13 processes. CPU: mean difference 0.18 percentage points, largest 0.37. Memory: mean 0.37%, largest 1.56%.** Both are inside the PRD budget.

CPU is a share of one core, as in `top` and Activity Monitor: 100% is one core fully busy.

The two tools cannot sample at exactly the same instants, so a process whose load changes inside the window can differ by more than this; the check is repeatable with the script.

### What this does not cover

- **Per-app (owner) figures** are sums of these per-process figures, so they inherit the same accuracy; `top` has no per-app view to compare with.
- **Processes of root and other users** cannot be read by Sightglass without the optional helper, so they are not in the comparison. `sightglass top` states how many there are.
- **Other chips.** Only this M3 Pro was checked. On any other chip, private-source readings are shown as estimates (`ChipVerification`). `sightglass capture <file>` records an anonymized fixture of a Mac's readings; files under `Tests/SightglassEngineTests/Fixtures/replay/` are replayed by `FixtureReplayTests`. One fixture exists, from this M3 Pro.

## Per-process energy against top

`ri_energy_nj` advances for every readable process; it counts the energy of the CPU cores that ran the process, not GPU, display or memory. Measured 2026-11-29 over 4 s with the machine loaded: efficiency-core work draws about 0.2 to 0.4 W per busy core (Claude's helpers at 7% of a core: about 0.02 W), performance-core work about 1.5 W per busy core (Docker's virtual machine at 21%: 0.32 W). Shown with one decimal in watts these small figures read "0.0 W", which looked like a broken counter; below 1 W Sightglass now shows milliwatts.

`top -stats power` is not a reference in watts: on this Mac its POWER column equalled %CPU for every process sampled (it is an energy-impact score). The rows' CPU energy plus the remainder row add up to system power from the SMC.

## Coding-tool plan usage (checked 2026-11-29)

What each installed tool offers, non-interactively, for the plan's real usage and limits. Checked against the installed tools' own `--help`, Codex's generated app-server schema, and the current documentation (code.claude.com/docs/en/statusline and /costs, cursor.com/docs/cli/reference).

| Tool (version here) | Supported non-interactive source | What it gives | What it does not | Sightglass |
|---|---|---|---|---|
| Codex CLI 0.169.0 | **Yes.** `codex app-server` (JSON-RPC over stdio): `initialize`, then `account/rateLimits/read` and `account/usage/read`. Listed in `codex app-server generate-json-schema`. | Plan type; primary (300 min) and secondary (10,080 min) `usedPercent` with `resetsAt` (Unix s) and `windowDurationMins`; credits; per-day token counts (`dailyUsageBuckets`) as Codex counts them. Codex makes the request with its own sign-in. | Per-category tokens (input, output, cache). | Primary source when the owner turns on "Live limits" for Codex (off by default). Runs at most every 5 minutes, background priority, 20 s timeout, only while the AI view is open and only if `codex` is installed. 3.4 s wall for one run here. |
| Claude Code 2.1.326 | **Only the status-line payload.** There is no `usage` subcommand; `claude -p "/usage" --output-format json` prints only the session's cost (all zeros), not the plan bars. The documented machine-readable source is the JSON on a `statusLine` command's stdin: `rate_limits.five_hour` and `.seven_day`, `used_percentage` (0–100) and `resets_at` (Unix s), for Pro, Max and Ultra subscribers, after the session's first response. | The plan's 5-hour and weekly use, written by Claude Code after each response in an interactive session. | Anything while no interactive session runs; per-model weekly windows. | Primary source when the owner turns on "Live limits" for Claude Code: Sightglass adds `sightglass ai statusline` as the status line (never over an existing one) and reads the two windows it keeps in `~/Library/Application Support/Sightglass/claude-rate-limits.json`. The cache in `~/.claude.json` (`cachedUsageUtilization`) is used only for windows still open; it was 288 h old here. |
| Claude Code, this Mac | `claude auth status --json` → `loggedIn: false`: the terminal CLI is signed out (the desktop app signs in its own sessions), so no figure could be read from a terminal session today. | | | |
| Cursor Agent 2026.11.13 | **No.** Commands: `status`, `about` (both `--format json`), `models`, … none reports usage. `about --format json` gives `subscriptionTier` (null here), no usage. No `/usage` slash command, no status-line payload. | The plan name from `state.vscdb`. | Requests, spend, included usage, reset date: all on Cursor's server. | Limits: a dash with the reason. Estimate: requests that wrote code, from `~/.cursor/ai-tracking/ai-code-tracking.db`, labelled ≈. |


## App update sources (checked 2026-11-30)

Which existing sources can tell that an installed Mac app is outdated, from the current documentation (docs.brew.sh/Manpage, formulae.brew.sh/docs/api, github.com/mas-cli/mas, performance-partners.apple.com/search-api, sparkle-project.org/documentation, support.apple.com/101555) and from listing them on the reference Mac (M3 Pro, macOS 27.2.1). Nothing was installed or upgraded to check.

| Source | How it is asked | What it gives | Limits | Sightglass |
|---|---|---|---|---|
| Homebrew 7.0.13 | `brew outdated --json=v2 --greedy` (`--greedy` adds casks that update themselves and `:latest` casks). `HOMEBREW_NO_AUTO_UPDATE=1`, so it never runs `brew update`. | `{"formulae": […], "casks": […]}`, each with `name`, `installed_versions`, `current_version`, `pinned`. 136 entries here in 2.3 s. | Only what Homebrew installed. Homebrew refreshes its index from formulae.brew.sh itself when it is older than `HOMEBREW_API_AUTO_UPDATE_SECS` (450 s by default). A `:latest` cask has no version, only a changed download. | Used. Update with `brew upgrade [--cask] <name>`, shown in full, streamed. Pinned formulae left out. |
| Mac App Store | `https://itunes.apple.com/lookup?bundleId=<id>&entity=macSoftware`: the bundle identifier only, no storefront country, so Apple's default storefront answers (an app sold only in other storefronts shows as not answered). `bundleId` is not in Apple's parameter list but answers (checked live). | `version`, `trackId`, `trackViewUrl`, `fileSizeBytes` (a string), `minimumOsVersion`. 12 of 13 App Store apps answered here; 4 had updates. | About 20 calls a minute (Apple's figure); Apple's data can lag a release. Checked live against `mas` 7.0.0: `mas outdated` listed 3 of the 4 apps the lookup flagged; for the fourth (a universal iPhone/iPad/Mac listing) the lookup answered a newer version than `mas`, which answers for the signed-in account. So with `mas` installed, `mas outdated` decides which apps have an update and the lookup only adds the size; without it, the lookup alone is used. | Used, one lookup per App Store app, spaced past 20. Update by opening the app's App Store page, or `mas upgrade <id>` when `mas` is installed. |
| Apps' own feeds (Sparkle) | `SUFeedURL` in the app's Info.plist; the appcast is RSS with `sparkle:version` (compared with `CFBundleVersion`), `sparkle:shortVersionString`, `sparkle:minimumSystemVersion`, `sparkle:channel`, enclosure `length`. | The newest item on the default channel this macOS can run. 5 apps here have a feed; 4 had updates. | One request per app to the vendor's host. Sparkle 2.10 also has phased rollouts and hardware requirements, not read. | Used, comparing like Sparkle (build first). Update by opening the app; its own updater offers it. |
| macOS | `softwareupdate --list`. `--no-scan` is not documented, so it is not used. | `* Label:` lines with `Title`, `Version`, `Size` (KiB), `Action: restart`. Nothing pending here. | Contacts swscan.apple.com and other Apple hosts; can take a minute; the installed version of non-macOS items is not reported. | Used. Update by opening Software Update. |
| Homebrew cask API for apps not installed through Homebrew | `https://formulae.brew.sh/api/cask.json`, matching `artifacts[].app` to the bundle name. | `version`, `auto_updates`, `bundle_short_version`. | A download of every cask (several MB); `bundle_short_version` lagged `version` in the sample read. | **Left out**: the feeds and the App Store already cover most such apps, and the match by name is a guess. |
| Aggregators | Latest (GPL, App Store and Sparkle, last release 2025-06), MacUpdater (discontinued; data no longer kept current after 2026-01-01), Cork (a Homebrew front end), topgrade (runs updaters). | — | None offers data another app can use. | **Left out.** |

Version comparison (`AppVersion`): numbers by value, pre-release words (dev, alpha, beta, rc…) below the release, missing parts as zero, builds after a comma or in parentheses compared only when the versions are equal, Homebrew revisions (`_1`) as a further number. "latest" and empty strings compare as unknown, and an unknown, equal or older version is never shown as an update.

## System integration (checked 2026-11-30)

| Feature | Works with SwiftPM, `make-app.sh` and an ad-hoc signature? | How |
|---|---|---|
| Bluetooth device batteries | **Yes, without a permission.** Apple keyboards, mice and trackpads publish `BatteryPercent` on their `AppleDeviceManagementHIDEventService` (IOKit). `system_profiler SPBluetoothDataType -json` lists connected devices with `device_batteryLevelMain`, or `…Left`, `…Right` and `…Case` for earbuds, in about 0.1 s. IOBluetooth was not used: it needs the Bluetooth permission. Devices that do not send the battery service show a dash. | `DeviceBatteryReader` |
| Disk health (NVMe SMART) | **Yes, without elevated rights**, for the internal SSD. The SDK's NVMe SMART plug-in (`IOKit/storage/nvme/NVMeSMARTLibExternal.h`, user client on the block device with "NVMe SMART Capable") returns the NVMe health log. On an M3 Pro (APPLE SSD AP0512Z) it gave wear 3%, spare 100%, 45 °C and 2,174 hours. `system_profiler SPNVMeDataType` only says "Verified". External USB or Thunderbolt drives behind a bridge do not offer this interface. Every internal drive is read, and each external drive with a disk attached is listed with its health when it offers the log, otherwise with the reason; disk images and empty card readers are left out. | `DiskHealthReader`, `sg_nvme_smart_read` |
| App Intents (Shortcuts, Spotlight, Siri) | **Yes.** The actions are compiled into the app; Shortcuts finds them through `Contents/Resources/Metadata.appintents`, which Xcode writes with `appintentsmetadataprocessor`. SwiftPM's build already emits the constant values that tool reads (`SightglassApp-primary.swiftconstvalues`, with the App Intents protocol list), so `make-app.sh` runs the tool itself and copies the result into the bundle. No entitlement is needed. | `Sources/SightglassApp/Intents.swift`, `IntentBridge` |

Not checked by hand: the actions appearing in the Shortcuts app and in Spotlight. That needs
the built app registered with Launch Services (run from Applications), which was not done on
this Mac. The metadata in the bundle lists all five actions and their phrases.

### Desktop widgets and Control Center controls: blocked

Not built. Packaging is not the obstacle: an extension can be built with SwiftPM (an executable
linked with `-e _NSExtensionMain`, an `NSExtension` Info.plist with
`com.apple.widgetkit-extension`, placed in `Contents/PlugIns` and signed before the app). The
blockers are these:

1. **The extension must be sandboxed.** Every macOS app extension runs in the App Sandbox, and
   Xcode 27's macOS Widget Extension template turns it on (`ENABLE_APP_SANDBOX = YES`). In the
   sandbox the widget cannot read the process table, the SMC or Sightglass's history file, so
   it can only show what the app hands it.
2. **Handing it data needs an App Group, and an App Group needs a Team ID.** The app and the
   widget would share a group container. Since macOS 15, a group container is granted only
   when the group identifier carries the signer's Team ID and the signature or provisioning
   profile authorises it; otherwise macOS asks the user whether the app may access data from
   other apps. An ad-hoc signature has no Team ID, and getting one needs a paid Apple Developer
   membership (see `docs/PRD.md`, decision 3). This point is Apple's documented behaviour; it
   was not tried here.
3. **Not verified on this Mac.** Trying it means registering an extension with the system
   (Launch Services and `pluginkit`), a system-wide change this project does not make on the
   author's Mac without asking.

Control Center controls (`ControlWidget`) live in the same extension and have the same
blockers. Shortcuts and Spotlight cover the same questions without an extension (see App Intents above).

## Other coding tools and local model runners (checked 2026-11-30)

| Tool | Non-interactive usage source | Used |
|---|---|---|
| OpenCode | `opencode stats --json [--days N]` (documented `stats` command). With `--standalone` no background service is left running; 0.2 s. | Yes: tokens as OpenCode counts them; no plan limit exists. |
| Gemini CLI | None for the plan: `/stats` is interactive; `--output-format json` reports only the call just made (and spends quota); a telemetry file needs the owner's own `telemetry.outfile` setting. | No |
| GitHub Copilot CLI | None: AI credits and quota appear only in the interactive footer, `/statusline` (`quota`) and `/usage` (`copilot help billing`). | No |
| Aider | None persistent: it prints a session's cost in the session; `--analytics-log` is the owner's opt-in. Not installed here. | No |
| Zed agent | None local: usage is on the account's server. Not installed here. | No |
| Cursor | None documented for exact limits; only an undocumented endpoint with the stored sign-in, which is not used. | Estimate only |
| llama.cpp server | `/metrics` (with `--metrics`): `llamacpp:predicted_tokens_seconds`, `llamacpp:kv_cache_usage_ratio`. | Yes |
| vLLM | `/metrics`: `vllm:kv_cache_usage_perc`, `vllm:generation_tokens_total` (speed from two reads). | Yes |
| Ollama | `/api/ps`: memory, GPU share, context length; no passive speed (Test speed measures it). Unload: `keep_alive: 0`. | Yes |
| LM Studio | `/api/v0/models`: loaded state, context length; no passive speed; no documented unload request in this API. | Yes |
| MLX server | `/v1/models` only. | Listing |

