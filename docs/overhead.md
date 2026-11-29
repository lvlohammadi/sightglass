# What Sightglass itself costs

PRD §9 sets a budget for the monitor's own use of the machine and asks that every release publish its figures with the method. These are the figures for 0.1.0-dev on the owner's Mac.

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

## Results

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
- **Menu bar refresh** in Settings: 1 s (default, as goal G5 and the design ask), 2 s or 5 s. Panels always update every second, and sampling and recording are not affected.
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

The footprint stays at 16 to 17 MB with only the menu bar (budget 80 MB). Opening a panel loads SwiftUI and its view tree; closing it releases the panel's views.

## Not measured yet

- On battery power, and with Low Power Mode on (PRD §9 asks rates to drop then; not built).
- The main window on the Timeline (the Timeline does not exist yet).
- Energy: the app's own `ri_energy_nj` is shown in its footer, but no run recorded it here.
- Any chip other than M3 Pro.
