# Sightglass

A macOS system monitor that answers one question: **what is using my Mac, and why**.

Sightglass lives in the menu bar. It shows the classic vitals (CPU, GPU, memory,
disk, network, battery, temperatures) and attributes them to the things that
actually run on a developer's machine: apps with their helper processes folded
in, container runtimes, coding-agent sessions, local model servers and git
worktrees. A reading that cannot be trusted is shown as unavailable (a dash),
never as zero.

> **Status: early development (0.1.0-dev).** Nothing is released yet. The engine,
> the command-line tool and the menu bar app with per-module panels work on the
> owner's M3 Pro; history on disk, the Timeline, and the Developer, AI and Network
> quality areas are not built yet. The requirements are in [docs/PRD.md](docs/PRD.md);
> what works on which hardware is in [docs/capabilities.md](docs/capabilities.md);
> the measured cost of the app itself is in [docs/overhead.md](docs/overhead.md).

![The CPU panel, opened from its own menu bar item](docs/screenshots/panel-cpu-dark.png)

## Menu bar first

Everything is usable from the menu bar. The default is one combined item (a health
glyph and three values you choose) that opens the overview panel. Every module can
also have its own item and full panel: CPU and GPU, Memory, Network, Disk, and Power
and heat. Right-click any item and use **Show in menu bar**, or open **Settings…**.

Each panel has the same frame: the main figure, a live graph with Live and 1 h ranges,
the breakdown, who is using it (one owner per process: app with its helpers, container
runtime, coding-agent session, model server), and a pin button that keeps the panel
open as a small floating window. The main window is optional.

A reading that cannot be trusted shows a dash with the reason on hover. Estimates
carry a ≈. Per-app CPU is a share of one core (100% is one core fully busy), as in
Activity Monitor.

## Requirements

- Apple silicon Mac
- macOS 27 or later
- Swift 6.4 toolchain (the Xcode Command Line Tools are enough; Xcode 27.2 also works)

## Build and run

```bash
swift build -c release      # engine, command-line tool and app executable
./scripts/test.sh           # unit tests (Swift Testing); retries one known toolchain hiccup
make app                    # wraps the app into build/Sightglass.app (ad-hoc signed)
make run                    # builds the bundle and launches it
make render                 # renders every panel to docs/screenshots from live data
```

The bundle is signed ad hoc, not with a Developer ID. A copy built on your own Mac
opens normally; a copy downloaded from elsewhere has to be approved once in System
Settings › Privacy & Security.

If your menu bar is full, macOS may hide new items behind the notch or the overflow
control. Hold ⌘ and drag other items out of the way, or launch with a panel open:

```bash
open build/Sightglass.app --args --open cpu
```

The command-line tool is built at `.build/release/sightglass`:

```bash
.build/release/sightglass vitals          # current vitals
.build/release/sightglass top             # who is using the Mac, one owner per process
.build/release/sightglass ports --json    # listening ports and their owners
.build/release/sightglass top --worktrees # the same processes sliced by git worktree
.build/release/sightglass top --processes # per process, for comparison with top(1)
```

The tool samples on its own over a measured window (two samples, one or two seconds
apart). Reading from the running app over a local socket is planned.

## Layout

| Path | What it holds |
|---|---|
| `Sources/SightglassEngine` | Samplers, attribution, history. No UI imports. |
| `Sources/sightglass` | Command-line tool on the same engine. |
| `Sources/CSightglassPrivate` | C declarations for the few private system interfaces used (read-only SMC, HID sensors, responsible process). |
| `Sources/SightglassCLI` | Argument parsing and text output for the tool, testable apart from it. |
| `Sources/SightglassApp` | Menu bar items, panels and main window (SwiftUI + AppKit). |
| `Tests/` | Unit tests. |
| `design/` | Design canvas sources and tokens. Read-only for code changes. |
| `docs/` | Requirements, plans, capability table, overhead measurements. |
| `scripts/` | Bundle, test, overhead and accuracy scripts. |
| `Spikes/` | Throwaway M0 hardware-spike code, kept as evidence; never built by the package. |

## Principles

- No telemetry, no analytics, no project-run server. Every outbound connection is
  opt-in and listed in Settings.
- No admin password needed to be useful.
- The monitor measures and shows its own cost.

## Licence

MIT. See [LICENSE](LICENSE).
