# Changelog

All notable changes to Sightglass are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). `scripts/release.sh` copies the section of the
version being released into the release notes.

## [Unreleased]

Nothing has been released yet. This is what exists on `main`.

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
- **History store.** An exact, tiered SQLite history of vitals and per-owner use, with
  baselines, receipts and replay (not yet used by the app).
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
- **Localisation.** A String Catalog (`Packaging/Localizable.xcstrings`) kept in step with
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

[Unreleased]: https://github.com/lvlohammadi/sightglass/commits/main
