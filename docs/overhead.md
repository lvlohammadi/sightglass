# What Sightglass itself costs

PRD §9 sets a budget for the monitor's own use of the machine and asks that every release publish its figures with the method. These are the figures for each pre-release on my Mac.

- **Machine:** MacBook Pro (14-inch, Nov 2023), Apple M3 Pro, 11 cores, 18 GB, macOS 27.2.1, on AC power, other apps running as usual.
- **Build:** `scripts/make-app.sh` (release build, ad-hoc signed `build/Sightglass.app`).
- **Date:** 2026-11-29.

## Method

`scripts/measure-overhead.sh <seconds>` measures the running app from outside:

- **CPU** is the change in the process's CPU time (user + system, from `ps`) divided by the wall time, as a share of one core. 1% means one hundredth of one core, averaged over the run.
- **Memory** is the physical footprint from `footprint(1)`, the figure Activity Monitor shows, sampled every 10 s; the table gives the peak.
- Each run starts 15 to 20 s after launch, so start-up (listing the 2,400 SMC keys, the first process sweep) is not counted.
- Runs are three minutes unless noted. The PRD asks for a five-minute average; the default configuration was also run for five minutes (2.10% before the optimisations below).

Where the time goes was found with `sample(1)` and the Time Profiler (`xcrun xctrace record --template 'Time Profiler' --attach <pid>`), which counts only time on a CPU.

## The CPU panel on a busy Mac (2026-11-30)

Three runs of the pinned CPU panel, Efficient (the default mode), 180 s each, `ps` CPU time, while other sessions were building and testing on the same Mac:

| Build | CPU, share of one core | Footprint, peak | Load average at start |
|---|---|---|---|
| `main` (629f15d) | 1.86% | 43 MB | 8.6 |
| `perf/cpu-panel-layers` | 2.03% | 51 MB | 46.6 |
| `perf/cpu-panel-layers` | 3.46% | 76 MB | 5.4 |

**The CPU panel's figure ranged from 1.86% to 3.46% across runs, so whether it meets its 2% budget is open** until it is measured on a quiet Mac with three runs per build.

Tried and not kept: drawing the gauges, share bars, core map and live graphs as one Core Graphics bitmap each (`perf/cpu-panel-layers`, kept locally, not pushed). It showed no measurable CPU gain, raised the footprint, and differed by a few levels on antialiased edges, so it does not earn its place. The process sweep was timed as well: it already caches each process's name, path, arguments and responsible process, and the sweep plus owner aggregation costs about 0.2 to 0.4% of a core every 2 s.

## The CPU panel, comparable sections (2026-11-30, `perf/cpu-panel-cost`)

Four runs on this Mac with a renamed copy (own bundle id and preferences, first run done), started by path with the CPU panel pinned on screen and stopped by its pid; my own copy kept running.

| Run | What | Result |
|---|---|---|
| 1 | `sample` of the pinned panel, 60 s, `origin/main` d6da55d (load 3.7) | main thread: SwiftUI's AttributeGraph update about 940 ms (755 of 48,427 samples), Core Animation commit about 100 ms; the app's own view bodies only a few dozen samples (headline 56, owner icon lookup 57, CPU scale help string 26) |
| 2 | baseline with `scripts/measure-overhead.sh --pid` | lost: the script did not return after its window and its output went with it |
| 3 | before, d6da55d, 180 s, `ps` CPU time | **3.86%** of one core, 44 MB, load 5.65 at start |
| 4 | after, this branch, 180 s, `ps` CPU time | **3.42%** of one core, 47 MB, load 2.43 at start |

The change: the panel's body still runs on each snapshot, but each section gets only what it displays, rounded as displayed (levels to 0.5%, bars and cores to 1%), and is an `Equatable` view behind `.equatable()`: the headline (gauge, user, system, idle), the core map, the facts card, the owner list (its inputs change with the process sweep every 2 s), the GPU card, the shared panel header (`PanelHeader`, every module panel) and the own-cost line (`SelfCostLine`, every panel and the overview), and the graph's grid and usual-range band (`GraphBackdrop`, every `PanelGraph`). The look is unchanged: `--render` of the CPU panel before and after is the same size and layout in dark and light.

**The panel is still over its 2% budget.** About 11% came off, and two runs on a busy Mac cannot separate that from load. What remains is the work of the figures that do change every second: the gauge, the three bars, eleven core cells, the 120-point graph and the GPU line are new values on every snapshot, so their views and shapes are rebuilt and committed once a second, plus about 0.9% of a core for the engine (the process sweep every 2 s and the sensors). Getting under 2% would take one of: drawing the per-second parts (gauge, bars, core cells, the two graphs) as one layer each instead of many SwiftUI views and shapes, so a second costs one draw instead of an attribute graph update; or a slower panel refresh in Efficient mode (2 s), which is a policy decision and is not made here. The Overview panel was not re-measured (no run left).

## 1.0.2 (2026-11-30, a Mac in use)

`scripts/measure-overhead.sh --pid --budget`, five minutes per run, default settings, one
renamed copy recording to its own history file. The Mac was in use: the owner was playing
music (about one core) and running another copy of Sightglass (about 25–30% of a core), so
no run started under a load of 3, and the figures are higher than a quiet Mac would give.

| What is open | Runs | CPU, share of one core | Footprint peak | Load at start | Budget (PRD 9) | Verdict |
|---|---|---|---|---|---|---|
| Menu bar only | 2 | **0.56%** (0.51%, 0.62%) | 23 MB, 38 MB | 4.07, 3.50 | 0.5%, 80 MB | **CPU over**, memory within |
| CPU panel pinned | 1 | **3.03%** | 45 MB | 3.30 | 2%, 120 MB | **CPU over**, memory within |
| Main window on Overview | 1 | **11.2%** | 122 MB | 3.59 | 5%, 200 MB | **CPU over**, memory within |

Before this release, on a quiet Mac with the same window fixes, one five-minute run of the
window measured 8.2% (load 2.67). Memory is now within budget in every state: the per-site
network history no longer loads at launch. With the Overview's table, cards, cores and sidebar
footer all hidden the window still costs about 4.3%; that floor is not yet broken down.

## 1.0.1 (7ce595d, 2026-11-30)

`scripts/measure-overhead.sh --pid --budget`, five minutes per run, default settings (Efficient,
background recording off), one renamed copy (`….perf`) recording to its own history file, a
copy of the owner's (38 MB), so no other recorder shared it. Each run started with the
1-minute load under 3.

| What is open | Runs | CPU, share of one core: median (range) | Footprint peak: median (range) | Load at start | Budget (PRD 9) | Verdict |
|---|---|---|---|---|---|---|
| Menu bar only | 3 | **0.59%** (0.57–0.71%) | 117 MB (115–121) | 2.79, 2.37, 1.53 | 0.5%, 80 MB | **over** (CPU and memory) |
| CPU panel pinned | 2 | **3.12%** (3.10–3.14%) | 138 MB (137–139) | 1.69, 2.68 | 2%, 120 MB | **over** (CPU and memory) |
| Main window on Overview | 2 | **11.6%** (11.5–11.7%) | 158 MB (157–158) | 2.62, 1.87 | 5%, 200 MB (PRD: on Timeline) | **CPU over**, memory within |

The 1.0.0 figures below were measured while the owner's copy (from before the recorder lock)
recorded the same history file as the measured copy: two writers on one SQLite file, so they
are not comparable and are replaced by these. The menu bar's memory is higher here than at
1.0.0 (117 MB held at the end of each run, against 86 MB); a 30 s profile of an idle 1.0.0 copy
held 64 MB. The cause is not yet known and is an open item.

## 1.0.0 (94248b5, 2026-11-30): mis-measured, see 1.0.1

`scripts/measure-overhead.sh --pid --budget`, five minutes per run, default settings (Efficient,
background network and quality recording off), one renamed copy at a time (own bundle id and
preferences, first run done), started by path and stopped by its pid; each run started with
the 1-minute load average under 3 or after waiting, and the load at its start is listed.
The measuring was cut short to release: the window rests on one run, and the menu bar with
background network recording on was not measured.

| What is open | Runs | CPU, share of one core: median (range) | Footprint peak: median (range) | Load at start | Budget (PRD 9) | Verdict |
|---|---|---|---|---|---|---|
| Menu bar only | 3 | **0.83%** (0.79–0.85%) | 86 MB (85–87) | 4.57, 2.71, 2.22 | 0.5%, 80 MB | **over** (CPU and memory) |
| CPU panel pinned | 3 | **4.50%** (4.27–4.51%) | 131 MB (95–132) | 2.73, 2.86, 1.80 | 2%, 120 MB | **over** (CPU and memory) |
| Main window on Overview | 1 | **11.88%** | 152 MB | 2.58 | 5%, 200 MB (PRD: on Timeline) | **CPU over**, memory within |
| Menu bar only, background network recording on | 0 | not measured | | | | |

Against 461aede (before the menu-bar fixes, same method): menu bar 0.79–0.85% and 76–104 MB,
panel 4.42–4.92% and 97 MB, window without a panel 10.3–15.2% and up to 137 MB. The memory peak
of the menu bar no longer passes 100 MB and holds at about 86 MB, but the CPU figure did not
move: what remains in a menu-bar-only sample is the sampler's own tick, the history
recorder's minute and AppKit re-rendering the status item, and that work was not re-profiled
after the fixes. The panel's cost is SwiftUI's rendering of its per-second sections; the
window's is the Overview's live sections. All three are over their CPU budgets in 1.0.0.

## Where the app shows these figures

Settings › Performance shows one figure per mode, menu bar only, with the release or commit it was measured at. They come from one table, `measured` in `Sources/SightglassUI/Models/PerformanceModeInfo.swift`. After measuring a release, update that table with its figures and release name; a mode that was not re-measured keeps its older figure and commit. At 1.0.2: Efficient 0.56% (above); Balanced 0.75% from 0.1.0-beta.2 and Detailed 0.79% from `c17c7cd` ("Performance modes"), not re-measured.

## The second pre-release (0.1.0-beta.2, 0b35681)

Five minutes per state, 2026-11-29 night, one renamed copy at a time (own bundle id and preferences, first run completed), started by path and stopped by its pid. CPU from `ps` CPU time, memory the `footprint(1)` peak.

| What is open | CPU, share of one core | Footprint, peak | Load average at start | Budget | Verdict |
|---|---|---|---|---|---|
| Menu bar only, Efficient (default) | **0.21%** | 21 MB | 6.10 | 0.5%, 80 MB | within |
| Menu bar only, Balanced | 0.75% | 21 MB | 3.25 | — | |
| CPU panel (pinned, on screen) | **3.45%** | 44 MB | 2.60 | 2%, 120 MB | **CPU over** |
| Main window (Overview, on screen) | **4.79%** | 62 MB | 5.39 | 5%, 200 MB | within |

The menu bar dropped from 0.50% after the module monitors were made lazy (`LazyBox` in `Stores.swift`): the history recorder built every module store at launch, and the network monitor opened its per-connection statistics feed as soon as it existed, so it ran in every state and cost more the busier the network was (one Efficient run had read 15.1% and 129 MB). The commits after 0b35681 in this pre-release (the `container` adapter, inside the Developer monitor that is built only when a Developer view reads it, and a comment and test changes) were not re-measured. The CPU panel measured 1.61% before the panel-layout change that landed after it, and 3.45% at this tip; the one allowed fix-and-remeasure went to the monitor change above, so the panel stays over its budget in this pre-release. The window is close to its 5% budget.

## The first pre-release (ca7bb87)

Same method, 2026-11-29 evening, default policy unless noted.

| What is open | CPU, share of one core | Footprint, peak | Budget | Verdict |
|---|---|---|---|---|
| Menu bar only, Efficient (default) | **0.50%** | 21 MB | 0.5%, 80 MB | at the budget |
| Menu bar only, Balanced | 2.18% | 40 MB | — | |
| CPU panel (pinned) | **4.37%** | 94 MB | 2%, 120 MB | **CPU over** |
| Main window (Overview) | **3.38%** | 59 MB | 5%, 200 MB | within |

The window fell from 11.87% after the sidebar and title bar stopped reading the live snapshot; Efficient now redraws the menu bar at most every 3 s (PRD 18.16). The CPU panel's own view tree is re-evaluated each second: 56% of its time is SwiftUI updating the panel (`CPUPanel` and its parts), about 11% the process sweep every 2 s. Making its rows skip unchanged seconds, as the window's owner table does, is the next fix; those files are being reworked on the visual branch. Runs started at load averages of 4 to 12 (`ps` CPU time is less affected by load than a profile, but the efficiency cores run slower under load).

## Before the first pre-release (1ab69ed)

`scripts/measure-overhead.sh --pid`, five minutes per run, default policy (Efficient, menu bar refresh 2 s, recording on), 2026-11-29 16:05–16:21, load average 3.4 to 7.0. A renamed copy of the bundle with its own preferences, first run already completed.

| What is open | CPU, share of one core | Footprint, peak | Budget | Verdict |
|---|---|---|---|---|
| Menu bar only | **0.79%** | 20 MB | 0.5%, 80 MB | **CPU over** |
| CPU panel (pinned) | **2.76%** | 40 MB | 2%, 120 MB | **CPU over** |
| Main window (Overview) | **11.87%** | 60 MB | 5%, 200 MB | **CPU over** |

At 163c69e the same runs gave 0.94%, 4.03% and 13.85%. Two causes found and fixed in 1ab69ed:
- The combined item's glyph cell asked for the sensor feed, so every SMC sensor was read every 5 s with only the menu bar showing.
- The window's resolution note built a date formatter on every update.

What remains:
- **Menu bar only:** a 60 s Time Profiler trace gives 599 ms. About 29% is the status item redraw every 2 s (AppKit's replica update and our rasterising), 10% the process sweep every 30 s, 6% the network read and 6% SQLite recording. There is no single cheap cause left. Meeting 0.5% needs a slower item refresh in Efficient mode or fewer visible changes, which is a product decision.
- **Window:** `OverviewView` itself is unchanged since it measured 3.6–4.1%. Each once-a-second update now costs about 70 ms of main-thread time (SwiftUI update, layout and Core Animation commit), against about 25 ms then. The difference is in the shared components reworked with the visual styles (cards, icons, glass backgrounds), not in the engine.
- **Panel:** the same per-second SwiftUI cost, in the CPU panel's views.

## Performance modes

Build `c17c7cd` (`scripts/make-app.sh --no-launch`), 2026-11-29 11:54–12:21, five minutes per run, each starting 20 s after launch. Each run used a copy of the bundle whose executable is renamed `SightglassPerf` and whose bundle identifier ends in `.perf`, so other sessions' `pkill -x Sightglass` could not stop it and its mode setting did not touch the real app's preferences. CPU is from `ps` CPU time; footprint is the peak of `footprint(1)` read every 10 s; resident (RSS, from `ps`) is shown too, because it is the figure `ps` and Activity Monitor's "Real Memory" show. Menu bar refresh 2 s, the combined item with CPU, memory and download.

| Mode and what is open | CPU, share of one core | Footprint, peak | Resident, peak | Load average | PRD budget |
|---|---|---|---|---|---|
| Efficient, menu bar only | **0.28%** | **18 MB** | 67 MB | 12.9 | 0.5% (aim 0.3%), 80 MB |
| Efficient, CPU panel open and pinned | **2.41%** | 35 MB | 100 MB | 11.0 | 2%, 120 MB |
| Efficient, main window open | **1.94%** | 49 MB | 114 MB | 5.0 | 5%, 200 MB |
| Balanced, menu bar only | 0.62% | 18 MB | 71 MB | 10.9 | |
| Detailed, menu bar only | 0.79% | 19 MB | 75 MB | 3.2 | |

The same Efficient states on `e89b005` (the same engine, 11:24–11:35): menu bar only 0.42% and 18 MB (load 8.4); CPU panel pinned 1.81% and 40 MB (load 4.2). The panel is within its budget at a load average of 4 and over it at 11: the load from other work on this Mac slows the efficiency cores Sightglass runs on, and it varied from 3 to 15 during these runs.

**With history recording (build `9599155`, 14:12, five minutes, load average 14.3):** Efficient, menu bar only, recording every snapshot into SQLite (`--history-file` pointed at a scratch file): **0.46%** of one core, footprint 23 MB, resident 71 MB. Recording adds about 0.2 points and 5 MB; the five minutes wrote 4.4 MB (most of it the write-ahead log, folded in by maintenance).

**Engine alone.** The engine's own CPU time for one simulated minute, counted on its thread (`TickBudgetTests`, real sources, menu bar showing CPU, memory and network): Efficient 35 ms, Balanced 58 ms, Detailed 98 ms. That is 0.06%, 0.10% and 0.16% of a core. The rest of each mode's cost is the main thread drawing what changed.

**Where the panel's cost goes.** A 60 s Time Profiler trace of the pinned CPU panel (Efficient) gives 1,919 ms: 1,538 ms on the main thread, of which SwiftUI's update of the panel is 866 ms and the Core Animation commit 418 ms, once per second (1.2 updates a second), and about 320 ms for the engine, mostly the process sweep every 2 s. The panel re-evaluates its whole view tree on each snapshot; its owner list and key-value rows could skip the seconds in which their figures did not change, as the window's owner table now does (`OwnersTable` is `Equatable`), which is why the main window, though it shows more, costs less. The panel views are being reworked on `feat/visual`; that change belongs there.

**What caused the rise from about 0.3% to 1.3–1.6%.**

- **CPU:** the VPN decision added in `e60853d` read the routing table and the VPN service list every 5 s, about 43 ms a time (Time Profiler, 260 ms in 30 s), which is 0.8% of a core on its own. `b3c6cf5` keeps the answer until macOS reports a network change, with a 2-minute fallback.
- **Wake-ups:** a feed was counted as due 25% early, so the 2 s reads ran about every 1.5 s, and the slower feeds woke the engine on their own schedule. Fixed in `e89b005`: a read is never early, and slow feeds ride on the fast feed's wake-ups.
- **Memory:** 72–75 MB is resident memory (RSS), not footprint. The footprint stayed at 18 to 21 MB throughout; RSS also counts the shared system frameworks (AppKit, Core Text, SwiftUI) the process has touched, which other apps share. The 16 MB of the earlier figures was footprint, the figure the PRD's budget uses.
- **Start-up in the window:** a measurement that begins at launch includes the one-off start-up work (listing the SMC keys, the first sweep classifying every process, the battery health read), about 0.5 s of CPU. These runs start 20 s after launch.

## Results before performance modes

Menu bar only, three minutes each, 2026-11-29, before the fixes of the next round (see "Changes" below):

| Configuration | CPU, share of one core | Footprint, peak | PRD budget |
|---|---|---|---|
| Combined item, refresh 2 s | 0.98% | 17 MB | 0.5%, 80 MB |
| Glyph-only item | 0.38% | 16 MB | 0.5%, 80 MB |
| Engine alone (menu bar frozen after its first draw) | 0.50% | 16 MB | |
| Combined item, refresh 1 s (default) | run invalid: a panel was open during it (159 MB); being repeated | | 0.5%, 80 MB |

Five-minute runs, 2026-11-29 01:47–02:03, build `8ba8472` (before the window fix below), menu bar refresh 1 s, load averages 7 to 14 from other work on the Mac:

| Configuration | CPU, share of one core | Footprint, peak | PRD budget |
|---|---|---|---|
| Menu bar only | 1.32% | 18 MB | 0.5%, 80 MB |
| CPU panel open and pinned | 2.81% | 34 MB | 2%, 120 MB |
| Main window open (Overview) | 12.80% | 46 MB | 5%, 200 MB |

## The main window

The 12.8% was traced with the Time Profiler (30 s, 3,312 ms of CPU, 80% of it on the main thread): about 40% of the window's CPU was SwiftUI measuring the whole window (`sizeThatFits` through the scroll view and the owner table's `Grid`) on every once-a-second update. `NSHostingView` does that by default to keep the window's minimum and maximum size in step with its content. The window's limits are set on the window, so the hosting view's `sizingOptions` is now empty, as the panels' already was. With that alone: 9.75% over 60 s.

Then, in `b3c6cf5`:

- The owner tables are `Equatable`, so the window's update skips them until the process sweep changes the rows (every 2 s).
- The VPN answer, which costs about 40 ms to work out (the VPN service list and the route dump), is kept until macOS reports a network change instead of being recomputed every 5 s. This also lowers the menu-bar-only cost.
- The menu bar refresh default is 2 s.

| Main window open, after `b3c6cf5` | CPU, share of one core | Footprint |
|---|---|---|
| Run 1, 60 s (load average 3.3) | 4.03% | 56 MB |
| Run 2, 60 s (load average 2.6) | 4.10% | 51 MB |
| Run 3, 60 s (load average 2.7) | 3.55% | 50 MB |

All three are under the 5% budget. One earlier 60 s run of the same build measured 9.9%; in that run the window had opened by itself at launch (not through `--window`), and the cause was not found. Five-minute runs of this build are still to be made.

Menu bar only after `b3c6cf5`, 2 s refresh, 60 s: 1.67% and 20 MB. A 40 s Time Profiler trace gives 682 ms: 461 ms on the main thread (AppKit redrawing the status item into the menu bar), about 220 ms for the engine, and one 40 ms VPN read.

## Visual styles (2026-11-29, `feat/visual`)

What the styles of DESIGN.md section 16 cost, measured on the same Mac with the method above, while other sessions were building and running their own copies of Sightglass (load averages 3 to 45). Panel runs are 60 s of `ps -o time=` after 15 s of warm-up, with "before" (`main` at `c17c7cd`) and "after" run back to back for each panel so both see similar load; the copies run under their own executable names so no other session's `pkill` can stop them. Single runs on this Mac move by more than a point between consecutive minutes, so read the pairs, not the absolute figures.

**Menu bar.** Building and rasterising one cell, the part Sightglass controls (`MenuBarCostTests`, 200 redraws each at 2x, `swift test`):

| Style | Time per redraw |
|---|---|
| Level, dot | 17–76 µs |
| Value | 54–93 µs |
| Ring, segments | 53–73 µs |
| Bars | 48–150 µs |
| Graph | 92–174 µs |
| Split | 138–139 µs |

AppKit's own status item update after each change is about 12 ms, so every style adds under 1.5% to a redraw. Menu bar only, three minutes each: `main` with the default item 0.73% and 22 MB; this branch with the default item 0.78% and 21 MB; with a graphic combined item (glyph, CPU bars, memory segments, network graph) 0.59% and 20 MB.

**Panels, round 1** (after the first cost fixes):

| Panel | Before (`main`) | After, default look | After, Bars graphs | Load (before / after / bars) |
|---|---|---|---|---|
| overview | 0.28% (30 MB) | 1.43% (39 MB) | 2.35% (39 MB) | 44.71 / 16.93 / 10.19 |
| cpu | 2.43% (36 MB) | 2.72% (36 MB) | 3.12% (36 MB) | 7.52 / 6.00 / 3.85 |
| memory | 2.20% (32 MB) | 1.00% (36 MB) | 1.03% (34 MB) | 4.65 / 4.92 / 6.55 |
| network | 0.82% (30 MB) | 1.17% (31 MB) | 1.25% (31 MB) | 7.29 / 6.53 / 9.56 |
| disk | 1.35% (32 MB) | 2.78% (35 MB) | 2.77% (34 MB) | 14.73 / 7.99 / 4.56 |
| power | 1.72% (36 MB) | 1.85% (37 MB) | 2.00% (33 MB) | 3.25 / 3.32 / 5.23 |

The overview "before" of 0.28% at load 45 is an outlier (the next round measured 1.45% and 3.27%).

What raised the cost, found with the Time Profiler (30 s traces, only samples where a thread was running, split into SwiftUI update, Core Animation commit, events and engine):

- Every token read registered with Observation (hundreds per update): tokens are now plain reads, and each panel's root reads the look once, observed.
- Owner rows re-ran their body every second because one field (a tuple) defeated SwiftUI's comparison: rows now compare their content and redraw only with the process sweep or their trend.
- The disk tank's meniscus stepped every sample, so the volume card, with its clip mask and gradients, re-rendered every second (disk 2.78% against 1.35%): it now moves only when the level changes.
- Bars graphs filled up to 60 rounded subpaths with a gradient: now at most 40 square bars in a flat fill.
- Geometry readers in the core map (12), the arc gauge, share bars and the scrubber re-ran every second: all are shapes now; the scrubber stores its width when it changes.
- Small rings dropped their angular gradient; the newest-point halo is one layer, not two; symbol effects only where a state changes (battery).

No `TimelineView`, display link or looping animation exists anywhere; the panels' view trees are released when they close, as before.

**Panels, rounds 2 and 3** (after the fixes above; the panels that had regressed). The first three rows are round 2, before the geometry readers were removed; the last three are round 3, the build in this pull request:

| Panel | Before (`main`) | After, default look | After, Bars graphs | Load (before / after / bars) |
|---|---|---|---|---|
| overview | 1.45% (32 MB) | 1.85% (36 MB) | 1.92% (33 MB) | 11.09 / 8.85 / 15.56 |
| cpu | 2.37% (36 MB) | 2.87% (37 MB) | 1.33% (35 MB) | 8.11 / 7.79 / 17.77 |
| disk | 1.77% (33 MB) | 1.82% (36 MB) | 1.65% (36 MB) | 8.80 / 6.38 / 4.63 |
| cpu | 3.35% (35 MB) | 3.72% (38 MB) | 3.30% (37 MB) | 7.66 / 5.41 / 3.42 |
| overview | 3.27% (35 MB) | 3.80% (36 MB) | 3.63% (36 MB) | 3.75 / 3.01 / 3.44 |
| cpu | 3.15% (35 MB) | 3.42% (37 MB) | 3.43% (37 MB) | 4.26 / 3.03 / 2.60 |

Every pair after the fixes is within 0.53 points of `main`; disk, power and memory are at or below it. The CPU and overview panels stay 0.3 to 0.5 points above `main` in most pairs (+0.50, +0.37, +0.27 for CPU; +0.40, +0.53 for overview): what remains is SwiftUI work for the extra views (arc gauge, owner trends, the four overview rings), not any animation. In the last round `main`'s own CPU and overview panels measured above the 2% budget (3.15 to 3.35%), with the machine's load average at 3 to 8, so the budget question for those two panels is open on `main` as well.

## Why the menu bar costs what it does

A minimal AppKit app that does nothing but change one status item once a second was measured the same way (`main.swift` with a `Timer` setting `statusItem.button.title`, release build, ad-hoc signed):

| Minimal app | CPU, share of one core |
|---|---|
| Status item title changed once a second | 1.17% |
| Status item image changed once a second | 1.18% |

On macOS 27.2 AppKit re-renders a status item into the menu bar's replicas each time it changes (`-[NSStatusItem _updateReplicants]`, then a Core Animation commit), about 12 ms of main-thread time per change. That floor is above the 0.5% budget before Sightglass samples anything, so **no menu bar item that shows a value changing every second can meet the PRD budget on this macOS.** The PRD (§18 item 12) records this as an owner decision: raise the menu-bar-only budget to about 2%, or make a slower refresh the default.

What Sightglass does about it:

- The item is rasterised once per change and handed to AppKit as a template image; earlier, a custom view drawn three times per change cost more.
- It is redrawn only when what it shows changes.
- **Menu bar refresh** in Settings: 1 s, 2 s (the default since `b3c6cf5`) or 5 s; Efficient mode redraws the items at most every 3 s. Panels always update every second, and sampling and recording are not affected.
- The **glyph-only** form (32 pt) redraws only when the health state changes.

## The engine

With the menu bar frozen after its first draw (`--freeze-menu-bar`, a diagnostic flag), the sampler, attribution and app model cost:

| Stage | CPU, share of one core |
|---|---|
| First complete build | 0.69% |
| After caching owners, working directories and thread counts, and keeping the network store and disk drivers | 0.50% |

Time Profiler breakdown of the remaining engine cost over 60 s (296 ms of CPU, 295 of them on efficiency cores):

| Part | CPU per minute | Notes |
|---|---|---|
| Process sweep (every 5 s) | 78 ms | Almost all in the kernel: one `proc_pid_rusage` per readable process (about 420), about 13 µs each on an efficiency core. |
| Attribution (classify, aggregate, worktrees) | 51 ms | |
| Temperatures and fans (SMC) | 45 ms | Every sensor is read: a subset of eight per group averaged 3 to 5 °C cooler than all 48, so it was rejected. Now every 10 s when no panel is open. |
| Vitals (every second) | 49 ms | CPU ticks, memory, interface counters, GPU statistics, disk counters. |
| App model and menu bar bookkeeping | about 25 ms | |

## Memory

The footprint stays at 18 to 21 MB with only the menu bar. Opening a panel loads SwiftUI and its view tree; closing it releases the panel's views, and since `e89b005` closing the main window releases its views too (a hidden hosting view kept observing the model). Resident memory (RSS) is 67 to 80 MB with only the menu bar; most of it is shared framework pages.

## Not measured yet

- On battery power, and with Low Power Mode on. The policy steps one mode toward Efficient then (unit-tested), but no run was made on battery.
- The main window on the Timeline: the Timeline area exists now, but no overhead run has been made with it open.
- Energy: the app's own `ri_energy_nj` is shown in its footer, but no run recorded it here.
- Any chip other than M3 Pro.
