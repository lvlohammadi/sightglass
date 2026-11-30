# Benchmarks

PRD section 18.13 asks for the engine's tick budget and the history store's write cost, size
and query latency. These are the figures from real runs, with the commands that reproduce
them. The app's own CPU and memory while running are a separate measurement, in
[overhead.md](overhead.md).

**Run:** 2026-11-30 on an M3 Pro (11 cores, 18 GB) with macOS 27.2.1, at commit `95d9d5d`
(branch `feat/system-integration-2`, `main` 8e06521 plus the system-integration commits, none
of which touch the engine tick or the history store). The Mac was busy: the load average was
about 9 during the runs. A quiet Mac gives lower numbers.

## Engine tick budget

`swift test --filter TickBudgetTests`: the engine's own thread CPU for one simulated minute of
each performance mode, with this Mac's real sources and the menu bar showing CPU, memory and
network. The test fails above its budget. Three runs:

| Mode | Run 1 | Run 2 | Run 3 | Budget | Reads per minute (CPU, memory, network / processes / GPU, disk I/O) |
|---|---|---|---|---|---|
| Efficient | 40 ms | 36 ms | 37 ms | 120 ms | 30 / 2 / 6 |
| Balanced | 69 ms | 65 ms | 59 ms | 400 ms | 30 / 6 / 30 |
| Detailed | 106 ms | 101 ms | 98 ms | 800 ms | 60 / 12 / 60 |

40 ms of CPU per minute is 0.07% of one core: the engine is not where the app's own cost goes.
Drawing the menu bar and panels is (see overhead.md).

## History store

`swift run -c release sightglass-history-bench` (about 8 minutes; `--quick` shortens the
writer run). Everything is written to a temporary folder and removed afterwards.

### Write cost per tick

| What | Mean | p50 / p95 / max |
|---|---|---|
| Owner tick: 600 processes ranked to top 10 + other, 7 measures, with commit | 1.417 ms (CPU 1.357 ms) | 1.336 / 1.474 / 10.825 ms |
| Vitals tick: 35 series, commit every 5 s | 0.195 ms (CPU 0.131 ms) | 0.010 / 0.641 / 30.094 ms |

Over a 300-second real-time run (vitals at 1 Hz, 600 owners every 5 s, maintenance every
60 s) the writer used **0.131% of one core**; the longest maintenance pass took 8.6 ms.

### Size

| What | Size |
|---|---|
| One day at full rate (main file + log) | 31.95 MB |
| 90 days, steady state (main file + log) | 158.58 MB, of which 79.26 MB used pages |
| 90 days after a clean close | 81.79 MB main file, empty log |
| Opening the 90-day file, including `quick_check` | 204 ms (198 ms of it the check) |

The default storage cap is 200 MiB of used pages (`HistoryConfiguration.storageCapBytes`); the oldest fine-grained data goes first.

### Query latency (90-day database, median / p95 of 30 runs)

| Range and step | Series `cpu.total` | Stacked owners, top 4 | Stretch totals, CPU owners |
|---|---|---|---|
| Live 2 min @1 s | 0.058 / 0.088 ms | 0.093 / 0.113 ms | 0.072 / 0.081 ms |
| 1 h @10 s | 0.710 / 0.744 ms | 1.844 / 1.994 ms | 1.118 / 1.141 ms |
| 6 h @1 min | 1.039 / 1.088 ms | 2.640 / 2.705 ms | 1.578 / 3.500 ms |
| 24 h @5 min | 2.200 / 2.633 ms | 5.430 / 6.737 ms | 3.181 / 3.317 ms |
| 7 d @30 min | 3.989 / 4.273 ms | 11.893 / 12.561 ms | 5.727 / 7.126 ms |
| 90 d @1 d | 9.389 / 10.170 ms | 49.780 / 50.971 ms | 8.598 / 9.093 ms |

| Other queries | Median / p95 |
|---|---|
| Ranking at one moment, 3 days ago | 0.027 / 0.048 ms |
| Same range one period earlier, 24 h | 0.296 / 0.327 ms |
| Receipt, 3 owners, 1 h / 24 h / 7 d, with the span before | 7.4 / 22.2 / 39.9 ms |
| Baseline, one owner's CPU, 7 / 30 days | 0.059 / 0.076 ms |
| Sustained-run check over 90 days, one owner | 9.0 ms |

### Signature features

| What | Result |
|---|---|
| Rewind, last hour @1 s, 35 series and 2 rankings, whole range | 88 ms for 3,600 frames (40,806 frames/s) |
| Rewind, one 300-frame page, median / max | 7.2 / 8.0 ms |
| Replay, last 24 h @10 s, whole range | 234 ms for 8,640 frames |
| Replay, one 300-frame page, median / max | 7.2 / 22.6 ms |

## Not measured here

- The app's own CPU and memory with the menu bar, a panel or the window open: [overhead.md](overhead.md).
- New sources added in the same branch (device batteries, drive health) read once a minute or
  once every ten minutes, and only while shown; they have no benchmark of their own.
