# Sightglass

A macOS system monitor that answers one question: **what is using my Mac, and why**.

Sightglass lives in the menu bar. It shows the classic vitals (CPU, GPU, memory,
disk, network, battery, temperatures) and attributes them to the things that
actually run on a developer's machine: apps with their helper processes folded
in, container runtimes, coding-agent sessions, local model servers and git
worktrees. A reading that cannot be trusted is shown as unavailable (a dash),
never as zero.

> **Status: early development.** Nothing is released yet. The requirements are
> in [docs/PRD.md](docs/PRD.md); what works on which hardware is recorded in
> [docs/capabilities.md](docs/capabilities.md).

## Requirements

- Apple silicon Mac
- macOS 27 or later
- Swift 6.4 toolchain (the Xcode Command Line Tools are enough; Xcode itself is not needed)

## Build and run

```bash
swift build -c release      # engine, command-line tool and app executable
swift test                  # unit tests (Swift Testing)
make app                    # wraps the app into build/Sightglass.app (ad-hoc signed)
make run                    # builds the bundle and launches it
```

The command-line tool is built at `.build/release/sightglass`:

```bash
.build/release/sightglass vitals          # current vitals
.build/release/sightglass top             # who is using the Mac, one owner per process
.build/release/sightglass ports --json    # listening ports and their owners
```

## Layout

| Path | What it holds |
|---|---|
| `Sources/SightglassEngine` | Samplers, attribution, history. No UI imports. |
| `Sources/sightglass` | Command-line tool on the same engine. |
| `Sources/SightglassApp` | Menu bar item, panel and main window (SwiftUI + AppKit). |
| `Tests/` | Unit tests. |
| `design/` | Design canvas sources and tokens. Read-only for code changes. |
| `docs/` | Requirements, plans, capability table, overhead measurements. |
| `scripts/` | Bundle and measurement scripts. |

## Principles

- No telemetry, no analytics, no project-run server. Every outbound connection is
  opt-in and listed in Settings.
- No admin password needed to be useful.
- The monitor measures and shows its own cost.

## Licence

MIT. See [LICENSE](LICENSE).
