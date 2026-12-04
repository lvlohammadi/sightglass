# Changelog

All notable changes to Sightglass are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). `scripts/release.sh` copies the section of the
version being released into the release notes.

## [Unreleased]

## [1.0.5] - 2026-12-04

A verification release: the last failing verifier check is fixed in the verifier, and the
test suite no longer fills `~/Library/Preferences`. The app's readings are unchanged.

### Measured

- **Verifier, load phase** (10 rounds, 2026-12-04 15:41–15:54, a Mac in use, load 3.4 at the
  start and 11.1 at the end): `cpu.efficiencyFrequencyHz` 10 of 10 inside ±5% (worst +2.7%),
  `cpu.performanceFrequencyHz` 10 of 10. History checks were not run (no recording copy).
  Own cost was not re-measured; the 1.0.2 figures stand.

### Fixed

- **Verifier: efficiency-cluster frequency.** The reference was one background child's cycles,
  which matches the cluster's frequency only while that child keeps the cluster busy. On a busy
  Mac the cluster also ran other work, at other frequencies, while the child waited, so the
  cluster's average (what Sightglass shows) read 1–5% under it. One background child per
  efficiency core now keeps the cluster busy, as four children do on the performance side.
- **Test runs no longer pile up preferences.** Each run left about 70 domains in
  `~/Library/Preferences` (over 13,000 on one Mac). Test domains are now emptied and their
  files deleted when the test process exits, and each run deletes the test files earlier runs
  left (a test prefix and a UUID in the name, untouched for 10 minutes): the files cfprefsd
  writes again just after exit last until the next run.
- **Verifier.** History checks with nothing recorded in the span are skipped with a note (run a
  copy that records to `--history-db`), instead of failing as if the reading were wrong.

## [1.0.4] - 2026-12-04

A settings release: every choice is kept across updates, downgrades and reinstalls, and
settings whose stored form changes are migrated once at launch. The verifier's load now lasts
as long as its rounds.

Built and checked on a Mac (M3 Pro, macOS 27.2.1): `swift build` with no warnings, the full
test suite passing, and the String Catalog complete. Own cost was not re-measured; the 1.0.2
figures stand.

### Measured

- **Verifier, load phase** (30 rounds, 2026-12-04 14:50–15:28, a Mac in use, load 3.6 at the
  start and 11.5 at the end): the two checks that failed at 1.0.3 for missing values pass:
  the memory child's footprint 30 of 30, loopback per app 29 of 30. The efficiency cores'
  frequency was inside ±5% in 25 of 30 rounds (27 needed). The history checks were not run
  in this pass (no recording copy).

### Fixed

- **Settings are kept across updates, downgrades and reinstalls.** A stored setting was read
  whole: a field added in a later version, a renamed or removed option, or one module the
  version did not know made all of it unreadable, the defaults were used, and the next change
  saved them over the user's choice. Each setting is now read over its default, field by field
  and element by element; only what cannot be read falls back, and the stored value is kept
  aside (`<key>.unreadable`) for a later version. Settings that change form are converted by
  ordered, one-time migrations at launch; an older copy opened after a newer one never undoes
  them, and an imported or synced settings file is migrated from the version it was written at.
- **Verifier.** The load children stopped after a fixed 30 minutes; 30 load rounds on a busy Mac
  took about 40, so the last rounds were measured without their load and failed for missing
  values (the memory child's footprint and loopback per app at 1.0.3). The limit now grows with
  the rounds asked for, and a load child that stops ends the load phase with a note. The
  loopback check accepts up to 1% over the interface's highest reading, for the timing of a
  2-second window.

## [1.0.3] - 2026-12-04

A Developer release: remove a worktree from the panel, Settings › Developer, richer worktree,
build and agent rows, and fixes found by checking every panel and command on a Mac.

Built and checked on a Mac (M3 Pro, macOS 27.2.1): `swift build` with no warnings, 1,439
tests passing, the String Catalog complete, every panel rendered (window-framed images drawn
without glass, as Screen Recording was not granted), the command-line tool run against real
data, and worktree removal run on a throwaway repository with the confirmation card's exact
command lines. The verifier result is under Measured. Own cost was not measured: the Mac was
busy for the whole session, so the 1.0.2 figures stand.

### Measured

- **Accuracy**: one full run of `sightglass-verify` (default rounds), 2026-12-04 09:42–10:57,
  on a Mac in use (load 6.6 at the start, 2.4 at the end), the measured copy recording its own
  history file: **270 of 273 checks pass**, as at 1.0.2. Failing, all under load:
  `cpu.efficiencyFrequencyHz` (17 of 23 rounds inside ±5%), `process footprintBytes (memory
  child)` (23 of 30) and the loopback rate of the app holding the load child (21 of 30). In the
  last two, every round that was compared is inside the tolerance (worst +0.1 MiB and
  +27 KB/s); the others are rounds without one of the two values, which the verifier now
  notes. The checks that failed at 1.0.2 (GPU utilisation, recorded core-seconds) pass.
- **Own cost**: not re-measured; the 1.0.2 figures stand.

### Added

- **Developer: remove a worktree, with or without its branch.** Every linked worktree has
  Remove in its row, its context menu and the Developer window. "Remove worktree and branch…"
  also runs `git branch -d` afterwards: git's safe delete only, so a branch that is not fully
  merged is kept and git's message is shown. Both command lines are shown before anything runs.
- **Settings › Developer.** Which sections the panel shows and in what order, rows per section,
  the worktree order, hiding clean worktrees (counted in one row), the age after which a clean
  idle worktree is marked stale, and how long an agent may wait before it is marked.
- **Developer panel and window.** Worktree rows show ahead and behind, the last commit's age
  and a stale mark. Finished builds and tests show their outcome, their duration and the change
  from the run before. Agent rows say how long they have worked or waited; a long wait is the
  panel's finding. Section titles carry their count.

### Changed

- `vitals --interval` and `top --interval` without `--sample` exit 64; before, the interval was
  ignored whenever the running app answered.
- `history` and `receipt`: `--last` with `--from` or `--to` exits 64, and `--to` alone is the
  hour before it.
- `deps --no-size --json` leaves out `totalAllocatedBytes` and `totalExclusiveBytes` instead of
  giving 0.
- `agents --json` may carry `activitySince`; `units --json` reports the seconds it watched.
- The history recorder's gap threshold is 20 s, above the engine's quiet cadence of 10 s; at
  5 s every sample of a quiet Mac was recorded as a gap. Gaps already recorded stay.
- Menu bar: the GPU and disk cells are measured with "≈100%" and "99.9 TB".

### Fixed

- **Three states.** Figures that were shown or exported as 0 when they were not measured are
  a dash with the reason: developer space in the Disk panel, the hidden processes' row, model
  servers before their first read, unrecorded averages in `history`, `caches --no-size`, an
  app excluded from per-app network, a worktree with no recorded CPU in the idle-cost finding.
- **Lists that did not add up.** `top --worktrees` and the Power, CPU and memory panels have a
  row for what the listed rows leave out.
- **Network.** Minutes that aged together lost about half of their hour's traffic; a domain and
  its `www` host were two rows; a link that went down showed neither loss nor a drop; a new
  quality target carried the old target's statistics.
- **History.** A write that was rolled back left new series and owners without a row; after the
  clock was set back every sample was written on its own.
- **Engine and helper.** Sizes and rates that round up to the next unit use it ("1.0 GB", never
  "1024 MB"); the helper survives an interrupted read and a failed accept; several conversions
  that could stop the app on an unexpected value are guarded.
- **Windows and panels.** A change of look repaints the open window; a panel pinned a second
  time can be moved; an alert rule switched off in the list stays off when saved; a rule
  switched off in Insights shows no finding in panels; rates read "KB/s", not "KB/s/s".
- **Localisation.** Several hundred labels that were passed as plain strings go through the
  String Catalog.
- **Developer window.** The worktree detail decided removal with its own rules: a worktree
  with changes and an agent in it said "Has uncommitted changes" instead of naming what runs in
  it, and a worktree whose folder is gone was removed from inside that folder. It now follows the
  panel's decision. The subtitle and the Overview note say "1 agent", not "1 agents".
- **Insights.** A rule that cannot judge names the reading in words ("No free disk space
  recorded in the range"), not its series key ("disk.available").
- **Package tools.** A tool's output could be left unread when many tools ran at once: each
  pipe is now read on a thread of its own, not on a shared queue whose threads blocked reads
  can use up.
- **Right to left.** The dot between the GPU's use and its memory in the CPU panel stays
  between them.

## [1.0.2] - 2026-11-30

A cost release: the main window and the menu bar's memory, found by profiling and by hiding
parts of the window one at a time.

### Measured

- **Own cost**, five-minute runs of the 1.0.2 build with a private history file and default
  settings, **on a Mac in use** (the owner was playing music, about one core, and running
  another copy of Sightglass), so loads were 3.3–4.1 (`docs/overhead.md`): menu bar only
  **0.56%** of one core (0.51 and 0.62%, 2 runs) and 23–38 MB: budget 0.5%, 80 MB, **CPU over,
  memory within**; CPU panel pinned **3.03%** and 45 MB (1 run): budget 2%, 120 MB, **CPU over,
  memory within**; main window on Overview **11.2%** and 122 MB (1 run): budget 5%, 200 MB,
  **CPU over, memory within**. The window measured 8.2% on a quiet Mac with the same fixes
  (one run before this release, `docs/overhead.md`).
- **Accuracy**: `sightglass-verify`, default rounds, one run on the same Mac in use (load 3.9 at
  the start, 7.4 at the end), the measured copy recording its own history file as the only
  recorder: 270 of 273 checks pass. Failing: `gpu.utilization (over the stated window)`, idle and load, each 26 of 30 rounds inside ±5 points
  (27 needed); `history: load child core-seconds`, 34.4 s recorded against 39.4 s, 4 of 8 rounds.

### Fixed

- **Main window.** The Overview's owner table compared raw readings, which change every
  second, so the whole table was laid out again each second; it now compares the text each
  cell shows and each bar to the pixel. The per-app network lookup made a fresh process
  classifier, losing its caches, on every sweep (about 75 ms each); it keeps one.
- **Menu bar memory.** The saved per-site network history (about 12 MB in memory) was loaded at
  launch with nothing reading it; it now loads on the first read of the network and is never
  saved over while unloaded. Idle footprint after three minutes: 22 MB, from 55 MB.
- **History upkeep.** The pruning's orphan check read the whole usage table twice; it now
  checks against the set of referenced owners it already reads.
- **Verifier.** Per-process CPU at idle is compared over Sightglass's own window (processes
  read every 10 ms) instead of `ps` over the whole command; the Disk line's purgeable figure is
  read with its unit.

### Open

- With the Overview's table, cards, cores and sidebar footer all hidden, the window still
  costs about 4.3% of one core; that floor is not yet broken down.
- The menu bar's remaining per-minute work (sampler tick, history roll-ups, the status item,
  SMC and tunnel reads) is not reduced further; SMC keys are still read for every sensor, not
  only those shown.

## [1.0.1] - 2026-11-30

A fix release. **Correction:** the own-cost figures published with 1.0.0 were measured while a
second copy of the app recorded the same history file, which inflates them; they are
replaced by the figures below, measured with a private history file.

### Measured

- **Own cost**, five-minute runs at 7ce595d with a private history file (a copy of the owner's,
  38 MB), default settings, `docs/overhead.md`: menu bar only **0.59%** of one core (0.57–0.71%,
  3 runs) and 117 MB (115–121): budget 0.5%, 80 MB, **over**; CPU panel pinned **3.12%**
  (3.10–3.14%, 2 runs) and 138 MB: budget 2%, 120 MB, **over**; main window on Overview
  **11.6%** (11.5–11.7%, 2 runs) and 158 MB: budget 5%, 200 MB, **CPU over**.
- **Accuracy**: `sightglass-verify`, default rounds, at 7ce595d, with the owner's installed 1.0.0
  copy as the only recorder: 271 of 272 checks pass. The history check that failed at 1.0.0
  passes. Failing: `process cpu (each process ≥ 1%)` (idle): 179 of 204 process rounds inside ±2 points against `ps` over a longer window (the rule needs 90%); median difference +0.30 points, worst −7.6 points.

### Fixed

- **History with two copies of the app.** A copy from before the recorder lock (the 0.1.0
  pre-releases) and a newer copy writing one history file numbered owners separately, and the
  newer copy pruned rows the older one still used: rows lost their owner and queries dropped
  them (the 1.0.0 verifier read 0.0 s for a busy short-lived process). Maintenance now notices
  owners numbered elsewhere, stops pruning and numbers after them; pruning checks inside its
  transaction that no kept row loses its owner; a copy refuses to record while a pre-1.0.0
  copy is running and says which to quit; and rows already left without an owner are removed
  once at start (nothing says whose they were, so they cannot be restored) and counted.
- **Short-lived processes keep their CPU time** through cache eviction, pruning and
  compaction (a test with a burst of busy children).
- **A history file per copy.** A copy with any bundle identifier but the released app's
  records to its own `history-<id>.sqlite`; `scripts/measure-overhead.sh` refuses to measure a
  copy that has the owner's file open.
- **Idle cost.** The per-connection statistics interface opens on the first poll, not when the
  network source is made, so the menu bar alone receives no flow events. With the window on
  Overview, owner rows' network looked up every process each time a new process appeared; it
  now does so at most every 5 s.
- **The release guard.** `scripts/release.sh` runs the menu-bar-only guard tests and refuses
  to tag when one fails.

## [1.0.0] - 2026-11-30

The first release. It folds in everything since 0.1.0-beta.2, so a reader who never used the
pre-releases can read this section alone; the pre-release sections stay below. Signed ad hoc,
not by Apple (no Apple Developer membership): the first open needs one approval in System
Settings, as described under Install. Built locally on an M3 Pro.

### Measured

- **Own cost**, five-minute runs at 94248b5, default settings (`docs/overhead.md`): menu bar
  only 0.83% of one core and 86 MB (3 runs; budget 0.5%, 80 MB: **over**); CPU panel pinned
  4.50% and 131 MB (3 runs; budget 2%, 120 MB: **over**); main window on Overview 11.9% and
  152 MB (1 run; budget 5%, 200 MB: **CPU over**). Background network recording on: not
  measured.
- **Accuracy**: `sightglass-verify`, default rounds, at 94248b5: 271 of 272 checks pass. The
  failing check: the recorded history held 0.0 s of a short-lived busy child's 40 s of CPU
  time under load (one run; `docs/accuracy-audit.md`).

### Added

**Mac and system**

- **Shortcuts and Spotlight actions**: Get Mac Vitals, Who Is Using the Mac, Open Sightglass
  Panel, Rewind the Mac (a moment of the last hour, in the Timeline) and Show App Updates, with
  Spotlight phrases. They answer from what the running app already measures.
- **Device batteries**: connected Bluetooth keyboards, mice, trackpads and headphones (left,
  right and case), as a panel block and an optional Power panel section (off by default). Read
  without any permission, once a minute and only while shown; a device that reports no level
  shows a dash with the reason.
- **Drive health** in the Disk panel: the internal SSD's own NVMe health log (wear, spare,
  temperature, hours powered on, data written, unsafe shutdowns, media errors and any critical
  warning), read without administrator rights every ten minutes while shown. A drive behind a
  USB or Thunderbolt bridge shows a reason instead.
- **Settings sync through a folder** (Settings › General › Sync, off by default): settings are
  written to `Sightglass Settings.plist` in a folder you choose, such as one a sync service
  shares between your Macs, and read back when another Mac changes it. No iCloud entitlement
  and nothing sent by Sightglass; settings from another Mac take effect after a restart, which
  Settings offers.
- **Localisation groundwork**: the engine's and modules' "unavailable" reasons (195) are now in
  the String Catalog, looked up in the app bundle from the app and from the command-line tool.
  What is not localisable yet, and why there is no second language, is in
  `docs/localisation.md`.
- Shortcuts for Search and Lens can be changed in Settings › General, with a message when
  the other shortcut or another app already uses a combination, and a reset.
- When every Sightglass item is hidden from the menu bar, a short guide says how to bring
  it back, once.
- A log of errors and state changes (subsystem `io.github.lvlohammadi.sightglass`), and
  **Copy diagnostics** in Settings › About for bug reports.

**App updates**

- **Packages › Updates**: installed apps and packages with a newer version, from Homebrew
  (`brew outdated`), the App Store (looked up by bundle identifier), each app's own update feed
  (Sparkle) and macOS (`softwareupdate --list`). Each row shows the installed and available
  version, the source, the size when known and when it was checked; a version that cannot be
  read is a dash with the reason, and a downgrade is never shown as an update. Updating goes
  through the source's own way, after the exact command or page is shown: `brew upgrade` with
  its output, the App Store page (or `mas upgrade`), the app's own updater, Software Update.
  Running apps are flagged first. Off until you turn a source on: each has its own switch in
  Settings › Privacy › Connections, with the hosts it contacts. Checks run at most every six
  hours and on demand, never on battery in Efficient mode unless you ask, and can post a
  notification (off by default). The Developer panel shows a row when updates exist.
- `sightglass updates` (`--json`, `--source`, `--online`) lists them with the command or page
  for each; without `--online` it checks Homebrew only, and it never runs anything.

**History and network**

- **Internet quality is recorded continuously**: one probe round every 60, 30 or 15 s
  (Efficient, Balanced, Detailed), paused in Low Power Mode, and only to the targets you
  allowed (the router always; the public target and DNS host only when set). A lost probe is
  never a 0 ms latency. Each drop is a marker on the Timeline, and a new **poor internet**
  finding covers 10 minutes or more with loss of 5% or more, or a round trip of 150 ms or more.
- History can now give the leading owners at any range with their band and gaps, a summary
  of a selected stretch (average and peak cores, core-minutes, Wh, the leading owner), and
  network use by app and site for today, this week and this month.
- Each app's network rate is shown beside its owner in the owner table, the Apps area and Lens,
  read only while one of those views is on screen.
- **GPU power** from the GPU's own energy counter (IOReport), in the Power panel and `vitals`,
  read only while asked for.

**Window**

- A search field in the sidebar opens the same search as ⌘K. The toolbar has back and forward
  (⌘[ and ⌘]), a breadcrumb in detail views, the range control on the views that follow it,
  and "Recording paused" and "On battery" chips.
- **Disk and Power detail views** with tables and history over the toolbar's range.
- **Memory detail**: recorded memory pressure as amber and red bands behind the graph, and what
  would free memory (marked as estimates).
- Keyboard use across the window areas: Tab reaches rows and cards, with a 2 pt focus ring, and
  Return or Space does what a click does.

**Panels**

- The CPU owner lists show their unit ("% of 1 core" or "% of the Mac"); clicking it switches
  the CPU-per-app setting. The Memory lists say their unit (footprint), and when footprints
  add up past memory in use, a "Counted in more than one app" row shows the overlap.
- The Overview panel has the pin button the module panels have.
- The Developer and AI panels show **Retry** beside a stale or failed read, and still
  placeholder rows while the first read runs.
- Network, Developer and AI panel sections can be hidden and reordered in Settings › Menu bar ›
  Module panels, as CPU, Memory, Disk and Power already could.
- **Disk panel**: time until the startup disk is full, from the disk-filling forecast (marked ≈,
  or the reason there is none), and "Developer space you can get back", linking to Packages.

**Developer**

- **Remove a worktree with uncommitted changes**, offered only when those changes are the one
  thing blocking removal, after two confirmations: the first shows
  `git worktree remove --force`, the second names how many changed files are deleted. Neither
  button is the default.
- The worktree detail draws its processes as a tree and breaks down its disk use (Git data,
  each dependency folder, the rest).
- The container detail lists the processes inside a running container.
- **Runtime clean-up**: each row of the runtime disk table has **Clean…**, which shows the
  runtime's own prune command, runs it after you confirm with its output shown, and refreshes
  the figures. Not offered for Apple's `container`.
- **Kubernetes** through `kubectl`, when it is installed: the current context, its namespaces,
  and pods with state, ready count and restarts, plus CPU and memory when the metrics API
  answers. Only a cluster whose API server is on this Mac is queried; a remote context is named
  and left alone.

**AI**

- **Findings worded by a local model** (off by default; Settings › Privacy › Findings, and the
  connections list): a model server on this Mac (loopback only, enforced in code) rewords each
  finding's sentence. A worded sentence is shown only when it keeps every number, name and
  meaning word (no, not, warning, at least…) of the rule's sentence and adds none, and it is
  marked as generated with the rule's sentence on hover. 8 s timeout; one request at a time;
  cached per finding and sentence. Alerts and notifications always use the rule's sentence.
  Checked with qwen3:0.6b on Ollama 0.40.17: 25 of 32 fixture sentences accepted (the other 7 came
  back unchanged), median 318 ms, about 0.5 s of server CPU per sentence. A model that small
  mostly spells out units; a larger model words more freely.
- `sightglass ai models`: on-disk sizes in Finder's units (as `ollama list`), and a CONTEXT column.
- **OpenCode** joins the coding tools: token use as OpenCode counts it, from its documented
  `opencode stats --json` (run with `--standalone`, so no background service is left running),
  after the same per-tool consent. OpenCode has no plan limit of its own, so the limit is a dash
  with that reason.
- **Local models**: generation speed and context in use for llama.cpp's server (with
  `--metrics`) and vLLM, from their documented `/metrics` page, and each model's loaded context
  length. Unload stays Ollama-only, the one server with a documented unload request; it is now
  tested.
- **AI provider incidents are badged outside the AI panel**: the AI menu bar item adds "!" in
  the warning tone, and the Overview panel's AI row shows an Incident chip, while provider
  status (off by default) reports an incident or degraded service.

**Command line**

- `sightglass serve --metrics --port <n>` serves the Prometheus text format on 127.0.0.1 only,
  leaving unavailable readings out.
- `sightglass capture <file>` records an anonymised fixture of this Mac's readings (names,
  paths and folders become tokens; arguments are dropped) for the replay tests.
- `deps`, `caches` and `toolchains` reuse saved sizes when nothing changed, and say how many and
  how old; `--refresh` measures again.

**Helper**

- Helper protocol 2: the optional helper also lists other accounts' listening ports and gives
  each process's working directory. An older installed helper is reported as outdated.
- Helper protocol 3: the helper also counts the network bytes of processes this account cannot
  read (root's and other accounts'), per process and interface, with the same flow source the
  app uses. Those bytes are charged to their owners and leave the "Kernel and other accounts"
  remainder. Counters only: no addresses, ports or traffic. A protocol 2 helper is reported as
  outdated.

**Project**

- `CODE_OF_CONDUCT.md` (Contributor Covenant 2.1), a beta-status section and an uninstall
  line in the README.
- Golden-output tests for the command-line tool, and replay tests that run a recorded fixture
  through the engine.

### Changed

- **Coding-tool files are read only after you allow it, per tool.** The AI panel has one
  compact card, "Read usage files · On this Mac only", with a switch for each tool found; a
  tool gets its own card only once allowed. Change it later in Settings › Privacy › Coding
  tools. `sightglass ai usage` still reads on request.
- **One switch per connection.** "AI provider status pages" in Settings › Privacy and first run
  is the same stored value as the AI panel's Provider status switch; "Coding-tool limits" is now
  "Codex live limits", the same value as the Codex card's Live limits switch. Claude Code's live
  limits (no connection of Sightglass's own) are under Settings › Privacy › Coding tools.
- **The AI menu bar item has its own figure**: the used share of the limit nearest to running
  out when one is known and current, else the number of running coding agents, else the glyph
  alone. It was a CPU placeholder.
- `vitals` and `top` read the running app's sample, or take their own, and say which
  (`source` in JSON). `top` always lists owners, other, the remainder and busy cores.
- On a chip other than the M3 Pro, every reading from a private source (SMC temperatures, fans
  and system power, cluster frequency, GPU power, the GPU driver's use and memory) is marked as
  an estimate (≈).
- Rows that macOS 27 never fills are hidden: the CPU and memory power rows are gone, and GPU
  power, the temperature section, the fan line and the energy remainder show only once read.
- The Power menu bar item's temperature label reads TMP; the default network cell shows its
  number.
- Area graphs fade from the line down. The Overview glyph settles once when its panel opens
  (about 0.7 s), and not at all under Reduce Motion.
- Free disk space reads the same in `vitals`, the Disk panel and `insights` ("free 28.0 GB ·
  ≈ 6.9 GB more can be purged"); the Disk panel's figure is free space as `df` counts it.
- `ai --provider` needs `--online` and names the host it contacts.

### Fixed

- After a sleep, rates start a new window instead of showing a spike.
- Codex limits read "Limit unknown" even with consent and Live limits on: the read was cut off
  before the `codex` command could answer.
- In the Apps area at narrow widths the owner column collapsed to nothing; it now keeps its
  width and the inspector moves below the table.
- The command-line tool: `history` lists the unattributed remainder, so owner rows add up to
  the header; `receipt` with nothing recorded is an error, not 0 s and 0 Wh; an unknown
  `net --scope`, a missing folder for `--folder` or `--root`, or a missing or malformed
  `alerts --rules` file fails with one line and exit 64; `net verify` follows `--rounds`;
  tiny energy prints `<1 mW`, never `0.00 W`; paths print with `~`.
- Network rows show the app's own icon; the figure beside each bar is the bar's measure; week
  and month use are hidden until history covers them.
- Releases no longer include a `-dSYMs.zip`: the debug symbols carried the build machine's
  home-folder path. The two pre-releases had theirs removed. Source paths are now written as
  `Sources/…` in the binaries, and `scripts/release.sh` and CI fail if `strings` finds a
  home-folder path in the app (`scripts/check-paths.sh`).
- The Homebrew formula has one source, `Packaging/sightglass.rb`; `scripts/update-tap.sh`
  copies it unchanged to the tap and `--check` reports any difference.
- Only the menu bar shown cost 0.8% of a core and up to 104 MB after the new recording landed:
  per-app network was polled every 10 s with no view open, the history loaded every recorded
  process instance into memory and scanned them each minute, and the Overview's owner rows
  ran the whole network model. Background recording is now a switch (off), process instances
  are looked up on demand and pruned with their data, and owner rows read only the per-app
  sample every 2 s. `scripts/measure-overhead.sh --budget` fails above the PRD's budget.
- Settings › Performance showed own-cost figures from before 0.1.0-beta.2; it now shows the
  beta.2 figures with the release they were measured at, from one table that
  `docs/overhead.md` names.

### Known limitations

- **Not signed by Apple**: no Developer ID, so the first open needs an approval.
- **Verified on one chip** (M3 Pro); on other chips, figures from private sources are marked
  as estimates until verified there.
- **Background recording is off by default**: per-app network usage and internet quality are
  recorded only while a Network view is open, unless switched on in Settings › History. With
  them off, the Network traffic alert rule, Transferred in receipts and quality drops on the
  Timeline cover only those minutes.
- **On-device phrasing is off by default.**
- **Never tried by hand**: the optional helper (protocol 3, never installed); Apple's
  `container` adapter (recorded output only); llama.cpp, vLLM and Ollama (fixtures and mock
  servers); the Shortcuts actions seen in the Shortcuts app; Bluetooth device levels with a real
  device; drive health on an external drive; settings sync between two Macs; Claude Code's
  status-line path; trackpad pan and pinch; Lens and alert notifications on screen. Kubernetes
  and App Store updates were verified live; settings sync, the Shortcuts actions, Open at Login
  and the update check as far as one Mac allows.
- **Not built**: desktop widgets and Control Center controls (they need an App Group and a
  Team ID); per-process network for other accounts in the helper (needs the network
  statistics source as root); Cursor's exact plan limits (Cursor writes none locally).
- **Own cost is over every CPU budget** (see Measured). The pinned CPU panel's cost is
  SwiftUI's rendering of its per-second sections, with no cheap fix; the menu-bar-only figure
  was not re-profiled after the fixes in this release.
- **Golden files cover seven commands** (14 files); the other subcommands have none yet.

## [0.1.0-beta.2] - 2026-11-29

Second pre-release. Signed ad hoc, not by Apple (no Apple Developer membership): the first
launch needs one approval in System Settings, as described under Install. Built locally on
my Mac.

### Measured

- **Own cost**, five minutes each on my M3 Pro at 0b35681 (`docs/overhead.md`): menu bar only 0.21% CPU and 21 MB in Efficient (the default), 0.75% and 21 MB in Balanced; CPU panel 3.45% and 44 MB (**over its 2% budget**); main window 4.79% and 62 MB (within 5%).
- **Accuracy**: `sightglass-verify` with default rounds at 6ab6552 (the commits after it change how coding-tool usage is read and the Insights model, not the engine or the verifier): 240 of 243 checks pass. The three failures are under load, each 25 of 30 rounds inside tolerance (27 needed): loopback download and upload rate at about 48 MB/s, and GPU utilisation under the new check that reads the counter alone before and after (`docs/accuracy-audit.md`). The verifier now asks `vitals` and `top` for a live sample.

### Added

- History in every panel: a playhead and a stretch selection on each graph, the processes
  recorded at a past moment, and the usual range for this Mac as a band.
- Per-process history (the busiest processes by CPU and memory) and the `history` and
  `receipt` commands; `vitals` and `top` can read the app's recorded store.
- CPU cluster frequency, read from IOReport residency.
- Developer actions on worktrees, containers and ports, with a confirmation; runtime disk
  use; a bounded log tail.
- Timeline export of a selected stretch as JSON or CSV; Share on receipts and selections.
- Notifications once per critical finding and once per provider incident.
- Local model server endpoints can be added and removed; a public address lookup service
  can be chosen or given as a URL (off by default).
- Settings in sections that fit the window; accessibility labels; every user-visible string
  localised through the String Catalog; right-to-left layouts checked.
- An optional privileged helper, installed only when you choose to, from Settings › Privacy (with
  macOS's administrator prompt) or with `sudo`: a read-only root daemon that measures the
  processes of root and other accounts instead of leaving them in the unreadable remainder.
- Panel layout: the combined panel is made of blocks you arrange; module panels'
  sections can be hidden and reordered.
- The adapter for Apple's `container` runtime, beside the Docker-compatible ones, read
  through its command line (`container list` and `container stats`).

### Changed

- The main window's sidebar and title bar no longer re-evaluate every second; Efficient mode
  redraws the menu bar items at most every 3 s.
- The single-instance lock is per bundle identifier.

### Off by default

- **Live limits** for coding tools (the AI panel's switches) are off until you turn them on.
  Claude Code's adds Sightglass as its status line, which then receives the plan's limits
  after each response; Codex's asks the `codex` command every 5 minutes. Without them the
  limits come from each tool's own files.
- The public address lookup and the privileged helper are off until chosen in Settings.

### Not checked by hand

- The adapter for Apple's `container` runtime is tested against recorded output only; the
  runtime is not installed on my Mac.
- The optional privileged helper was not installed for this release.

## [0.1.0-beta.1] - 2026-11-29

The first pre-release, for testing on Apple silicon Macs with macOS 27. It is signed ad hoc,
not by Apple: Sightglass has no Apple Developer membership, so the first launch needs one
approval in System Settings (see Install below). It was built locally on my Mac.

### Known gaps

- **Own cost, measured over five minutes each on my M3 Pro** (`docs/overhead.md`):
  menu bar only in Efficient mode (the default) 0.50% of one core and 21 MB, at its 0.5%
  budget; main window 3.38% and 59 MB, within 5%; one CPU panel pinned 4.37% and 94 MB,
  **over its 2% budget**. Balanced mode with only the menu bar costs 2.18%.
- Not yet checked by hand in the running app: Lens, Open at Login, the update check, the
  permission prompts and alert notifications on screen. Each is covered by tests.
- No accessibility pass yet; no Homebrew tap published.

### Build from source

```bash
git clone https://github.com/lvlohammadi/sightglass.git
cd sightglass
scripts/make-app.sh            # build/Sightglass.app, signed ad hoc and checked
```

A copy built on your own Mac opens without the approval step. Needs the Swift 6.4
toolchain (Xcode 27.2 or its Command Line Tools).

### Added

- **Engine.** Samplers for CPU (per core and cluster), GPU, memory (including compression,
  swap and pressure), disk activity and space, network interfaces, battery, system power,
  temperatures and fan speed, read only. Rates are computed over measured elapsed time from
  a monotonic clock, and a reading that cannot be trusted is unavailable, never zero.
- **Attribution.** Every readable process has exactly one owner: an app with its helpers,
  a container runtime, a coding-agent session or a local model server. A remainder row
  makes the owners add up to the machine's measured total. The same processes can be
  sliced by git worktree.
- **Menu bar app.** One combined item by default, and an item with a full panel for each
  module: CPU and GPU, Memory, Network, Disk, Power and heat. Panels can be pinned as small
  floating windows. A main window with an overview and detail views. Settings for which
  items show, the menu bar refresh (1, 2 or 5 s) and a glyph-only item.
- **History in memory.** An hour of vitals at one-second resolution, and history by owner
  in the CPU panel (stacked hour, playhead, activity strips).
- **Command-line tool.** `sightglass vitals`, `top` (by owner, by worktree or by process),
  `ports`, `net`, `worktrees`, `agents`, `containers`, `units`, `deps`, `caches`,
  `toolchains` and `ai`, each with `--json`.
- **Developer module.** Git worktrees with their branch, changes, size and what runs in
  them; coding-agent sessions; containers per runtime with statistics computed as
  `docker stats` computes them; units of work (builds, tests, installs).
- **Packages and toolchains module.** Package managers, shared caches, project dependency
  folders and toolchain versions, sized exactly, with each tool's own clean-up command
  shown and never run.
- **Network module.** Per-app and per-site traffic, router and internet quality, speed
  test, link details, tunnel detection and the public address lookup (off by default).
- **AI module.** Local model servers (Ollama, LM Studio, llama.cpp, MLX), coding-tool
  usage and limits read from local files after opt-in, and provider status pages (off by
  default).
- **History on disk.** The app records an exact, tiered SQLite history of vitals and
  per-owner use while it runs. The window's Timeline, Apps and Insights areas read it, as
  do `sightglass insights` and `sightglass why`. Rewind replays the last hour, Receipts sum
  up finished work, Battery impact estimates each app's cost in battery time, and Share a
  moment saves a PNG or JSON.
- **Performance modes.** Efficient (default), Balanced and Detailed decide what is read and
  how often; Efficient reads little more than the menu bar shows until a panel opens.
- **Alerts.** Rules set in the Alerts area are checked once a minute against recorded
  history and arrive as notifications.
- **Window areas.** Developer, Packages, AI and Network areas and panels.
- **Verification.** `sightglass-verify`, an independent check of the figures against the
  system's own tools, and `scripts/accuracy-check.sh` against `top(1)`. Results are in
  `docs/accuracy-audit.md`.
- **Overhead.** `scripts/measure-overhead.sh` and the measured cost of the app itself in
  `docs/overhead.md`.
- **App shell.** A single-instance guard; start at login through the system's login-item
  service, off by default; a first-run screen with the menu bar choice and every outbound
  connection's switch; Location and Notifications asked at the moment of need; a guide for
  Allow in the Menu Bar; pinned panels that remember their place; Lens for the app in
  front; search with a global shortcut; a daily update check against GitHub releases
  that never downloads anything; quit and restart in the item's menu.
- **Settings window.** Sections in a sidebar (General, Menu bar, Appearance, Performance,
  Privacy, Notifications, History, About) that fit the window down to its minimum size;
  an update rate per module, history retention and storage cap, and export and import
  of settings. Reduce Transparency forces the solid theme, Increase Contrast strengthens
  lines and secondary text, and Reduce Motion holds the menu bar glyph's wave still.
- **Privileged helper (optional).** A root launchd daemon, installed and removed only from
  Settings › Privacy through macOS's administrator prompt, that answers one read-only
  question: the counters of processes owned by root and other accounts. With it, WindowServer
  and the kernel are measured instead of being left in the unreadable remainder.
- **Localisation.** A String Catalog (`Sources/SightglassUI/Resources/Localizable.xcstrings`) kept in step with
  the sources by `scripts/update-strings.sh` and compiled into the bundle.
- **Release tooling.** An app icon in the system's layered format with light, dark and
  tinted appearances; `scripts/make-app.sh` builds a signed, checked bundle with usage
  descriptions and the hardened runtime; continuous integration on GitHub Actions;
  `scripts/release.sh` with a dry run; a Homebrew formula that builds from source.

### Changed

- The menu bar item is rasterised once per change and redrawn only when what it shows
  changes; the default menu bar refresh is 2 s.
- Panels use under 30 MB instead of 190 MB, and the overview's CPU fell from 14% to 3% of
  one core.
- Disk sizes are shown in decimal units, as Finder shows them.

### Fixed

- The menu bar item drew at half size with upside-down text.
- Flows were lost when the network statistics framework reused a source's address.
- Unavailable readings were shown as zero in some sums; partial sums are now marked.

[Unreleased]: https://github.com/lvlohammadi/sightglass/compare/v1.0.2...main
[1.0.2]: https://github.com/lvlohammadi/sightglass/releases/tag/v1.0.2
[1.0.1]: https://github.com/lvlohammadi/sightglass/releases/tag/v1.0.1
[1.0.0]: https://github.com/lvlohammadi/sightglass/releases/tag/v1.0.0
[0.1.0-beta.2]: https://github.com/lvlohammadi/sightglass/releases/tag/v0.1.0-beta.2
[0.1.0-beta.1]: https://github.com/lvlohammadi/sightglass/releases/tag/v0.1.0-beta.1
