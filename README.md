# Sightglass

A macOS menu bar monitor that answers one question: **what is using this Mac, and why.**
It shows CPU, GPU, memory, disk, network, power and temperatures, and attributes them to
apps, container runtimes, coding-agent sessions, local model servers and git worktrees.

<p>
  <img src="docs/screenshots/overview-dark.png" width="400" alt="The overview panel in dark mode: CPU, memory, GPU and network tiles, then the owners using the Mac now">
  <img src="docs/screenshots/memory-light.png" width="400" alt="The memory panel in light mode: used memory, its composition, swap and compression">
</p>
<img src="docs/screenshots/menubar.png" width="400" alt="The combined menu bar item: the Sightglass glyph, CPU 17%, memory 76%, download 32 KB/s">

> **Status: pre-release 0.1.0-beta.2** (signed ad hoc, not by Apple; see Install).
> Everything below works on the owner's M3 Pro with macOS 27.2. [What works on which
> hardware](docs/capabilities.md) · [Roadmap](docs/ROADMAP.md) · [Changelog](CHANGELOG.md)

## What it does today

- **Menu bar first.** One combined item by default (the glyph and three values you
  choose). Each module can also have its own item with a full panel: CPU and GPU, Memory,
  Network, Disk, Power and heat. Right-click any item for **Show in menu bar**. A panel can
  be pinned as a small floating window. The main window is optional.
- **One owner per process.** An app with its helpers, a container runtime, a coding-agent
  session or a model server. A remainder row makes the rows add up to the machine's total.
- **Honest figures.** A reading that cannot be trusted is a dash with the reason on hover,
  never a zero. Estimates carry ≈. Rates use measured elapsed time. Per-app CPU is a share
  of one core, as in Activity Monitor. Every figure is defined in
  [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- **History.** An hour in memory, and everything recorded to a local SQLite file while the
  app runs (how finely depends on the performance mode). The window's Timeline, Apps and
  Insights areas read it; Rewind replays the last hour, Receipts sum up finished builds and
  agent sessions, Battery impact estimates what each app costs in battery time, and Share a
  moment saves a PNG or JSON of a stretch. Every panel's graphs take a playhead and a
  stretch selection, and show the processes recorded at a past moment. `sightglass insights` and `sightglass why` read
  the same file.
- **Performance modes.** Efficient (the default) reads what the menu bar shows and little
  else until a panel opens; Balanced and Detailed read more. Measured costs are in
  [docs/overhead.md](docs/overhead.md).
- **Alerts.** Rules you set in the Alerts area are checked once a minute against recorded
  history and arrive as notifications.
- **Developer, Packages, AI and Network** areas in the window and panels: worktrees,
  agents, containers and builds; package caches and toolchains; local model servers and
  coding-tool usage; per-app and per-site traffic and connection quality.
- **Behaves like a Mac app.** One screen on first run, then nothing. Lens (⌃⌥⌘L) shows a
  card for the app in front: its CPU, memory, energy and network, its last hour, and
  whether now is usual for it. Search (⌃⌥⌘K, or ⌘K in the window) finds apps, processes,
  containers, ports, worktrees, models, findings and actions, keyboard only. Both
  shortcuts can be changed and need no Accessibility permission. Pinned panels float and
  come back where you left them. Start at login, quit and restart are in the item's menu;
  a second launch brings the running copy forward.
- **A command-line tool** for everything above and for modules that are not in the app
  yet: worktrees, coding agents, containers, package caches, toolchains, network quality,
  local models and coding-tool usage.

Everything above is on `main` and covered by tests; how much of it was checked by hand in
the running app is listed in the [roadmap](docs/ROADMAP.md). Not built yet: a
published Homebrew tap.

## Install

Requires an Apple silicon Mac with macOS 27 or later.

**Build from source** (recommended; a copy built on your own Mac opens without any
prompt). You need the Swift 6.4 toolchain: the Xcode Command Line Tools are enough, and
Xcode 27.2 adds the layered app icon.

```bash
git clone https://github.com/lvlohammadi/sightglass.git
cd sightglass
make app                       # build/Sightglass.app, signed and checked
cp -R build/Sightglass.app /Applications/
```

**Homebrew** builds the same way, from the owner's tap once it is published with the
first release:

```bash
brew install lvlohammadi/tap/sightglass
```

**Download** a build from the [releases page](https://github.com/lvlohammadi/sightglass/releases)
(none yet). Sightglass is signed ad hoc and not notarised: it has no Apple Developer ID, by
choice. The first time you open a downloaded copy:

1. Open Sightglass. macOS says it could not verify the app. Click **Done**.
2. Open **System Settings › Privacy & Security**, scroll down to the message about
   Sightglass, click **Open Anyway** and confirm with your password or Touch ID.

This is needed once per downloaded version. If you prefer the terminal, removing the
quarantine attribute does the same: `xattr -dr com.apple.quarantine /Applications/Sightglass.app`.
Because each build has its own ad-hoc identity, macOS may ask again for permissions such
as Location after an update.

If your menu bar is full, macOS may hide new items behind the notch. Hold ⌘ and drag
other items aside, or launch with a panel open: `open /Applications/Sightglass.app --args --open cpu`.

## Command-line tool

`make app` puts the tool inside the bundle at `Sightglass.app/Contents/Helpers/sightglass`;
`swift build -c release` builds it at `.build/release/sightglass`. Homebrew links it into
your path. Real output on the owner's Mac:

```text
$ sightglass vitals
Sightglass 0.1.0-beta.2 · MacBook Pro · M3 Pro · 18 GB · macOS 27.2.1 · up 1 d 0 h

CPU       20%   user 11%  system 9%   load 3.07 5.38 7.51
          performance 12%  efficiency 27%   5 performance + 6 efficiency cores
Memory    82%   14.7 GB of 18 GB   pressure normal   swap 3.7 GB
          app 6.2 GB  wired 3.9 GB  compressed 4.6 GB  cached 2.6 GB
GPU       57%   1.4 GB in use
Network   ↓ 4.2 KB/s  ↑ 2.7 KB/s   Wi-Fi (en0)
Disk      58.7 GB free of 494 GB   read 1 MB/s  write 1.9 MB/s
Power     16.5 W   battery 88% · ≈2 h 40 m left   adapter —   health 93% · 212 cycles
Thermal   67 °C   fans 2,320 · 2,495 rpm   state nominal
Itself    7 MB (this command, not the app)

Rates measured over 1.00 s. — unavailable, never shown as zero. ≈ estimated.
```

```text
$ sightglass top --count 6
OWNER                  KIND                 CPU     MEM   ENERGY     DISK R    DISK W  PROCS  TOP PROCESS
Claude Code            agent ×7           59.4%  2.5 GB    1.6 W  12.4 MB/s  250 KB/s     42  swift-package
Docker                 container runtime  22.2%  4.6 GB   390 mW   7.4 KB/s   44 KB/s     11  com.apple.Virtualizatio…
Claude                 app                 6.5%  2.4 GB    43 mW     0 KB/s    0 KB/s     36  Claude Helper
ControlCenter          app                 5.5%   58 MB    15 mW     0 KB/s    0 KB/s      1  ControlCenter
macOS                  macOS               2.4%  2.4 GB     5 mW   200 KB/s    0 KB/s    240  mdworker_shared
Spotify                app                 2.4%    1 GB     3 mW     0 KB/s    0 KB/s      9  Spotify Helper (Rendere…
Other                  other               6.1%  7.8 GB    18 mW   3.8 MB/s  1.9 KB/s    138
System (not readable)  remainder          ≈145%       —  ≈14.5 W          —         —    195

busy 249% (2.49 cores) · 42% of CPU activity attributed · 672 processes, 195 not readable without elevated access · window 2.21 s
CPU is a share of one core (100% = one core busy). Rows plus the remainder add up to the machine's total.
Energy per row is CPU energy; the remainder's power includes display, GPU and memory.
```

Other commands: `ports`, `net`, `worktrees`, `agents`, `containers`, `units`, `deps`,
`caches`, `toolchains` and `ai`. Every command takes `--json` and `--help`.

## Privacy

- No telemetry, analytics or crash upload, and no server run by the project.
- History stays in memory on this Mac. Site names from network traffic never leave it.
- One connection is on by default: once a day Sightglass asks `api.github.com` whether a
  newer release exists. It downloads and installs nothing; it shows what is new and opens
  the release page. The first-run screen and Settings have its switch.
- Every other connection happens only for a feature you turn on: the public address lookup
  (to a service you choose), provider status pages, coding-tool limits after a
  per-tool opt-in, and app update checks, one switch per source (Homebrew, App Store with
  bundle identifiers only, each app's own feed, macOS). The speed test runs only when you
  start it.
- Local model servers are found on this Mac only. Credentials of other tools are read
  only after opt-in and are never stored.
- Permissions are asked when a feature first needs them, each with its reason and a "Not
  now": Location only to show the Wi-Fi network's name, Notifications for alerts, and
  Local Network to measure how quickly the router answers.
- Nothing is written to hardware: temperatures and fans are read only.
- The optional privileged helper (Settings › Privacy) runs as root only after you install it
  with an administrator password. It answers one read-only question, only to your copy of
  Sightglass, and is removed from the same place.

## What it costs

Measured on the owner's M3 Pro with `scripts/measure-overhead.sh`; method and every run
are in [docs/overhead.md](docs/overhead.md).

| Configuration (2026-11-29) | CPU, share of one core | Memory footprint |
|---|---|---|
| Menu bar only, 2 s refresh | 1.67% | 20 MB |
| CPU panel open and pinned | 2.81% | 34 MB |
| Main window open | 3.6 to 4.1% | 50 to 56 MB |

On macOS 27.2 AppKit spends about 12 ms redrawing a menu bar item each time it changes,
so any item that shows a value every second costs about 1% of a core before sampling
anything. Settings offers a 5 s refresh and a glyph-only item (0.38%).

## Build and develop

```bash
swift build                    # debug build of everything
./scripts/test.sh              # unit tests (Swift Testing)
make app                       # build/Sightglass.app
make run                       # build and launch it
make render                    # every panel as PNG, light and dark, to build/screenshots
```

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to contribute;
[AGENTS.md](AGENTS.md) has the rules every change keeps and how to add a metric, an
integration or a panel. Requirements are in [docs/PRD.md](docs/PRD.md) and the design in
[docs/DESIGN.md](docs/DESIGN.md). Report security problems as described in
[SECURITY.md](SECURITY.md).

## Licence

MIT. See [LICENSE](LICENSE).
