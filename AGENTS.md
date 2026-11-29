# Sightglass: guide for AI agents

Sightglass is a native macOS menu bar monitor that answers "what is using my Mac, and why":
vitals (CPU, GPU, memory, disk, network, power, temperatures) attributed to apps, coding
agents, container runtimes, model servers and git worktrees. Apple silicon, macOS 27, Swift 6.4.

## Layout

| Target | Owns |
|---|---|
| `Sources/SightglassEngine` | Samplers behind protocols, the `Sampler` actor, attribution, formatting rules, figure definitions. **No UI imports.** |
| `Sources/CSightglassPrivate` | C declarations for private system interfaces (read-only SMC, HID sensors, IOReport, responsible process). |
| `Sources/SightglassCLI`, `Sources/sightglass` | The `sightglass` command-line tool. |
| `Sources/SightglassUI` | Status items, panels, main window, view models, design tokens (`Design/Tokens.swift`). |
| `Sources/SightglassApp` | The app's entry point only. |
| `Tests/*` | Swift Testing suites, one per target. |
| `scripts/` | `make-app.sh`, `test.sh`, `measure-overhead.sh`, `accuracy-check.sh`. |
| `docs/` | `PRD.md` (scope), `DESIGN.md` (design spec), `ARCHITECTURE.md` (modules, data flow, definitions of every number), `capabilities.md`, `overhead.md` (measured own cost), `accuracy-audit.md` (the verifier's results), `ROADMAP.md`. |

Modules owned by other contributors arrive as their own targets (`SightglassHistory`,
`SightglassDeveloper`, `SightglassPackages`, `SightglassNetwork`); consume them through
their protocols and do not duplicate their work.

## Commands (no Xcode project; Xcode or the Command Line Tools both work)

```bash
swift build                              # debug build of everything
swift build -c release                   # release build
./scripts/test.sh                        # all tests (retries one known toolchain flake)
./scripts/test.sh --filter Attribution   # one suite
./scripts/test.sh --tsan                 # Thread Sanitizer run (144 tests, no races on 2026-11-29)
make app                                 # build/Sightglass.app, ad-hoc signed
open build/Sightglass.app --args --open cpu --pin   # launch with a panel open and pinned
swift build --product SightglassApp && .build/debug/SightglassApp --render /tmp/shots  # PNGs of every panel and the menu bar items
.build/release/sightglass vitals | top | ports [--json]
scripts/measure-overhead.sh 300 "label"  # the running app's own CPU and memory
scripts/accuracy-check.sh 5              # per-process CPU and memory against top(1)
```

## Rules that are never broken

1. **Menu bar first.** Every module is fully usable from its own status item and panel; the main window is never required.
2. **Three value states.** Every figure is a `Reading`: measured, estimated (shown with ≈) or unavailable (a dash with a reason). An unavailable reading is never shown or encoded as 0.
3. **One owner per process.** Rows plus the remainder row add up to the machine's measured total.
4. **Rates over measured elapsed time** from a monotonic clock, never the nominal interval. Round only at display, half up; never sum rounded values.
5. **Units:** memory binary (Activity Monitor), disk space decimal (Finder), rates decimal. Every figure is defined once in `FigureDefinition.all` and listed in `docs/ARCHITECTURE.md`.
6. **No telemetry and no network call** that `docs/PRD.md` does not list; every listed one is off by default.
7. **Nothing writes to hardware.** The SMC reader only sends read and key-info commands.
8. **Clean-up only through the tools' own commands**, shown before running, with confirmation; never delete anything by itself.
9. **The engine has no UI imports.** Views never call system interfaces directly.
10. **The budget wins.** Menu bar only: 0.5% of one core and 80 MB; one panel open: 2% and 120 MB (`docs/overhead.md` has the measured figures and what macOS itself costs).

## How to add things

**A metric source**
1. Add the raw counter type and a protocol in `Samplers/Sources.swift`; the source returns cumulative counters, never rates.
2. Implement `System…Source` in `Samplers/System/`. Anything that fails returns `.unavailable` with a reason a person can read.
3. Add a pure calculator that turns two readings and the elapsed time into `Reading`s; test it with edge cases (first sample, reset, zero interval).
4. Wire it into `EngineSources` and the right tier in `Sampler`; add its figure to `FigureDefinition.all` and to `docs/ARCHITECTURE.md`.
5. Add a row to `docs/capabilities.md` with what was measured on which Mac.

**An integration adapter** (container runtime, package manager, model server, coding tool)
1. Define a protocol; the real adapter reads local files or sockets, read-only.
2. Add a fixture double that replays captured output; tests never touch the real home folder.
3. An integration that is not installed costs nothing: detect it once, then stop.

**A panel**
1. Follow `docs/DESIGN.md` section 7.1 (header, hero, graph, breakdown, facts, owners, footer) and section 12 (at most one sentence of prose: the finding).
2. Build it on `PanelFrame`; take every colour, radius and type size from `Tokens`.
3. Graphs are shapes (`Sparkline`, `SeriesLine`), never a SwiftUI `Canvas` (90 MB of GPU memory) and never a looping animation (it re-renders the panel every frame).
4. Put formatting in a tested view-model function, not in the view body.
5. Render it with `--render`, look at it in light and dark, and go through the checklist in `docs/DESIGN.md` section 14.

## Testing expectations

- Swift Testing (`import Testing`). Pure logic first; system sources get a live test that checks only what must hold on any supported Mac.
- Invariants get randomised tests with a fixed seed (see `PanelPlacementTests`, `BandedRankingTests`, `RemainderTests`).
- Anything long-lived gets a soak test with simulated time (`SoakTests`).
- `swift build` must finish with zero warnings.

## Definition of done

A screen is done when every item of `docs/DESIGN.md` section 14 holds, the tests pass,
`swift build` has no warnings, and the change is described with real command output.

## Never commit

Build output (`.build/`, `build/`), screenshots the README does not use, scratch files,
working notes or plans, spike code, design canvas sources, secrets, anything from another
project, or files generated by a tool.
