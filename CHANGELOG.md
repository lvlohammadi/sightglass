# Changelog

All notable changes to Sightglass are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). `scripts/release.sh` copies the section of the
version being released into the release notes.

## [Unreleased]

- **OpenCode** joins the coding tools: token use as OpenCode counts it, from its documented `opencode stats --json` (run with `--standalone`, so no background service is left running), after the same per-tool consent. OpenCode has no plan limit of its own, so the limit is a dash with that reason.
- **Local models**: generation speed and context in use for llama.cpp's server (with `--metrics`) and vLLM, from their documented `/metrics` page, and each model's loaded context length. Unload stays Ollama-only, the one server with a documented unload request; it is now tested.

- **AI provider incidents are badged outside the AI panel**: the AI menu bar item adds "!" in the warning tone, and the Overview panel's AI row shows an Incident chip, while provider status (off by default) reports an incident or degraded service.

### Added

- **Shortcuts and Spotlight actions**: Get Mac Vitals, Who Is Using the Mac, Open Sightglass
  Panel, Rewind the Mac (a moment of the last hour, in the Timeline) and Show App Updates, with
  Spotlight phrases. They answer from what the running app already measures.
- **Device batteries**: connected Bluetooth keyboards, mice, trackpads and headphones (left,
  right and case), as a panel block and an optional Power panel section (off by default). Read
  without any permission, once a minute and only while shown; a device that reports no level
  shows a dash with the reason.
- **Drive health** in the Disk panel: the internal SSD's own NVMe health log (wear, spare,
  temperature, hours powered on, data written, unsafe shutdowns, media errors and any critical
  warning), read without administrator rights every ten minutes while shown.
- **Settings sync through a folder** (Settings › General › Sync, off by default): settings are
  written to `Sightglass Settings.plist` in a folder you choose, such as one a sync service
  shares between your Macs, and read back when another Mac changes it. No iCloud entitlement
  and nothing sent by Sightglass; settings from another Mac take effect after a restart.
- **Localisation groundwork**: the engine's and modules' "unavailable" reasons (195) are now in
  the String Catalog, looked up in the app bundle from the app and from the command-line tool.
  What is not localisable yet, and why there is no second language, is in
  `docs/localisation.md`.
- **App updates** in Packages › Updates: installed apps and packages with a newer version, from
  Homebrew (`brew outdated`), the App Store (looked up by bundle identifier), each app's own
  update feed (Sparkle) and macOS (`softwareupdate --list`). Each row shows the installed and
  available version, the source, the size when known and when it was checked; a version that
  cannot be read is a dash with the reason, and a downgrade is never shown as an update.
  Updating goes through the source's own way, after the exact command or page is shown:
  `brew upgrade` with its output, the App Store page (or `mas upgrade`), the app's own updater,
  Software Update. Running apps are flagged first. Off until you turn a source on: each has its
  own switch in Settings › Privacy › Connections, with the hosts it contacts. Checks run at
  most every six hours and on demand, never on battery in Efficient mode unless you ask, and
  can post a notification (off by default). The Developer panel shows a row when updates exist.
- `sightglass updates` (`--json`, `--source`, `--online`) lists them with the command or page
  for each; it never runs them.

- Shortcuts for Search and Lens can be changed in Settings › General, with a message when
  the other shortcut or another app already uses a combination, and a reset.
- When every Sightglass item is hidden from the menu bar, a short guide says how to bring
  it back, once.
- A log of errors and state changes (subsystem `io.github.lvlohammadi.sightglass`), and
  **Copy diagnostics** in Settings › About for bug reports.

- `CODE_OF_CONDUCT.md` (Contributor Covenant 2.1), a beta-status section and an uninstall
  line in the README.

### Fixed

- Releases no longer include a `-dSYMs.zip`: the debug symbols carried the build machine's
  home-folder path. The two pre-releases had theirs removed. Source paths are now written as
  `Sources/…` in the binaries, and `scripts/release.sh` and CI fail if `strings` finds a
  home-folder path in the app (`scripts/check-paths.sh`).
- The Homebrew formula has one source, `Packaging/sightglass.rb`; `scripts/update-tap.sh`
  copies it unchanged to the tap and `--check` reports any difference.
- Settings › Performance showed own-cost figures from before 0.1.0-beta.2; it now shows the
  beta.2 figures with the release they were measured at, from one table that
  `docs/overhead.md` names.

### Changed

- **Coding-tool files are read only after you allow it, per tool.** The AI view asks once on each tool's card; until you answer, the card shows a dash and no file of that tool is opened. Change it later in Settings › Privacy › Coding tools. `sightglass ai usage` still reads on request.
- **One switch per connection.** "AI provider status pages" in Settings › Privacy and first run is the same stored value as the AI panel's Provider status switch; "Coding-tool limits" is now "Codex live limits", the same value as the Codex card's Live limits switch. Claude Code's live limits (no connection of Sightglass's own) are under Settings › Privacy › Coding tools.
- **The AI menu bar item has its own figure**: the used share of the limit nearest to running out when one is known and current, else the number of running coding agents, else the glyph alone. It was a CPU placeholder. It uses the same per-module figure mechanism as the Developer item.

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

[Unreleased]: https://github.com/lvlohammadi/sightglass/compare/v0.1.0-beta.2...main
[0.1.0-beta.2]: https://github.com/lvlohammadi/sightglass/releases/tag/v0.1.0-beta.2
[0.1.0-beta.1]: https://github.com/lvlohammadi/sightglass/releases/tag/v0.1.0-beta.1
