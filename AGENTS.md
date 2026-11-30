# Sightglass: guide for AI agents

Sightglass is a native macOS menu bar monitor that answers "what is using my Mac, and why":
vitals (CPU, GPU, memory, disk, network, power, temperatures) attributed to apps, coding
agents, container runtimes, model servers and git worktrees. Apple silicon, macOS 27, Swift 6.4.
The repository is public (github.com/lvlohammadi/sightglass); releases are pre-releases built
with `scripts/release.sh`.

## Layout

| Target | Owns |
|---|---|
| `Sources/SightglassEngine` | Samplers behind protocols, the `Sampler` actor, `PerformancePolicy`, attribution, formatting rules, figure definitions (`FigureDefinition.all`), the live-snapshot exchange with the CLI, demo sources. **No UI imports.** |
| `Sources/CSightglassPrivate` | C declarations for private system interfaces (read-only SMC, HID sensors, IOReport, responsible process). |
| `Sources/SightglassHistory` | The SQLite history: recorder, tiers, queries, receipts, baselines. `SightglassHistoryBench` benchmarks it. |
| `Sources/SightglassNetwork` | Per-app and per-site traffic (NetworkStatistics flows), link details, quality probes, speed test, tunnels, the `net` command. |
| `Sources/SightglassDeveloper` | Worktrees, coding agents, containers (Docker-compatible and Apple `container`), ports, work units, the `worktrees`/`agents`/`containers`/`units` commands. |
| `Sources/SightglassPackages` | Dependency folders, shared caches, toolchains, app updates; sizes with a saved, validated scan cache. |
| `Sources/SightglassAI` | Local model servers, coding-tool usage and limits, provider status, the `ai` command. |
| `Sources/SightglassInsights` | Findings from recorded history, `why` cause chains, alert rules. |
| `Sources/SightglassHelperKit`, `Sources/sightglass-helper` | The optional privileged helper: a read-only root daemon for other accounts' processes. Installed only by the owner. |
| `Sources/SightglassCLI`, `Sources/sightglass` | The `sightglass` command-line tool: `vitals`, `top`, `ports`, `history`, `receipt`, `serve --metrics`, and the dispatch to every module's commands. |
| `Sources/SightglassUI` | Status items, panels, main window, Settings, view models, design tokens (`Design/Tokens.swift`), the String Catalog, the gallery and `--render`. |
| `Sources/SightglassApp` | The app's entry point only. |
| `Tests/*` | Swift Testing suites, one per target. |
| `Verification/` | A separate package: `sightglass-verify`, the acceptance test for numbers against macOS's own tools. |
| `Packaging/` | Info.plist, entitlements, app icon, the helper's launchd files, the Homebrew formula. |
| `scripts/` | Build, test, measurement, release and string tools (see Commands). |
| `docs/` | `PRD.md` (scope and decisions), `DESIGN.md` (design spec), `ARCHITECTURE.md` (modules, data flow, definitions of every number), `capabilities.md` (what each private source does on which Mac), `overhead.md` (measured own cost), `accuracy-audit.md` (verifier results), `ROADMAP.md`. |

## Commands (Xcode 27 or the Command Line Tools; there is no Xcode project)

```bash
swift build                              # debug build of everything; must have zero warnings
swift build -c release                   # release build
./scripts/test.sh                        # all tests (retries one known toolchain flake)
./scripts/test.sh --filter Attribution   # one suite
./scripts/test.sh --tsan                 # Thread Sanitizer run
scripts/update-strings.sh                # bring the String Catalog up to date; CI runs it with --check
scripts/make-app.sh --no-launch          # build/Sightglass.app, ad-hoc signed, not launched
make render                              # every panel and window area as PNG, off screen, from live data
.build/debug/SightglassApp --render <dir> --gallery   # also every menu bar style, theme and density
.build/debug/SightglassApp --render <dir> --demo      # the same from the fixed demo data set (no real figures)
scripts/readme-screenshots.sh            # the README images, from the demo data set
.build/debug/sightglass vitals | top | ports | history | net | ai | why … [--json]
.build/debug/sightglass serve --metrics --port <n>    # Prometheus text on 127.0.0.1, only while it runs
swift build -c release --product sightglass && (cd Verification && swift run -c release sightglass-verify)   # accuracy (about 10 min)
scripts/measure-overhead.sh --pid <pid> <seconds> [label]   # a running copy's own CPU and memory
scripts/accuracy-check.sh 5              # per-process CPU and memory against top(1)
scripts/check-paths.sh build/Sightglass.app   # no home-folder paths in a built bundle
scripts/release.sh --dry-run             # release checks and build; it never tags or publishes
```

`vitals` and `top` read the sample the running app shows (`LiveSnapshotExchange`) and say so;
`--sample` makes them sample on their own.

## Rules that are never broken

1. **Menu bar first.** Every module is fully usable from its own status item and panel; the main window is never required.
2. **Three value states.** Every figure is a `Reading`: measured, estimated (shown with ≈) or unavailable (a dash with a reason). An unavailable reading is never shown, encoded or exported as 0.
3. **One owner per process.** Rows plus the remainder row add up to the machine's measured total, in the app and in every command's text and JSON.
4. **Rates over measured elapsed time** from a monotonic clock, never the nominal interval. Round only at display, half up; never sum rounded values.
5. **Units:** memory binary (Activity Monitor), disk space decimal (Finder), rates decimal. Every figure is defined once in `FigureDefinition.all` and listed in `docs/ARCHITECTURE.md` (a test keeps the two equal).
6. **No telemetry.** Every outbound connection is listed in `docs/PRD.md` and in Settings › Privacy (`OutboundConnections`). All are off by default except the daily update check (api.github.com), which the user can turn off. The command-line tool asks for the same consent: a connection needs an explicit flag (`--online`) and names the host it contacts.
7. **Nothing writes to hardware.** The SMC reader only sends read and key-info commands. The helper is read-only.
8. **Clean-up only through the tools' own commands**, shown before running, with confirmation; never delete anything by itself.
9. **The engine has no UI imports.** Views never call system interfaces directly.
10. **The budget wins** (PRD section 9): menu bar only 0.5% of one core and 80 MB; one panel open 2% and 120 MB; the main window 5% and 200 MB. Costly reads (cluster frequency, GPU power, per-connection network) run only while a view shows them.
11. **No trace of the owner's employer or work projects**, anywhere: code, tests, fixtures, docs, commit messages, pull requests, release notes, measurement tables. Use `example.com` hosts and neutral folder names; describe work folders neutrally ("12 project folders").
12. **Nothing on the owner's screen for checks.** Build with `make-app.sh --no-launch`; look at views with `--render` (off screen). A cost measurement that needs an open panel or window uses one renamed copy, announced first, started by path and stopped by its pid.
13. **Never stop a Sightglass process you did not start.** The owner's copy runs from `~/Applications/Sightglass.app`. Stop only by the pid you launched; never `pkill Sightglass`.
14. **Measure on a quiet Mac.** Cost figures vary with load by more than most changes are worth: record the load average, run three times per build, and say when the Mac was busy.
15. **History is never rewritten** on `main` and nothing is force-pushed. Work on a branch, open a pull request, and let the owner or the supervising session merge.

## How to add things

**A metric source**
1. Add the raw counter type and a protocol in `Samplers/Sources.swift`; the source returns cumulative counters, never rates.
2. Implement `System…Source` in `Samplers/System/`. Anything that fails returns `.unavailable` with a reason a person can read.
3. Add a pure calculator that turns two readings and the elapsed time into `Reading`s; test it with edge cases (first sample, reset, zero interval, a sleep gap).
4. Wire it into `EngineSources` and the right feed in `Sampler`; a costly read gets a viewer count (`setFrequencyActive`, `setGPUPowerActive`). Add its figure to `FigureDefinition.all`, then `SIGHTGLASS_WRITE_DEFINITIONS=1 swift test --filter DefinitionsTests` updates `docs/ARCHITECTURE.md`.
5. Add a row to `docs/capabilities.md` with what was measured on which Mac, and a reference it was checked against.

**An integration adapter** (container runtime, package manager, model server, coding tool)
1. Define a protocol; the real adapter reads local files, sockets or the tool's own command line, read-only.
2. Add a fixture double that replays captured output; tests never touch the real home folder.
3. An integration that is not installed costs nothing: detect it once, then stop.

**A command-line option**
1. Bad values fail with one line and exit 64 (`CLIUsage.error`): an unknown value, a folder that does not exist, an unreadable file. Never fall back to a default silently.
2. Text uses `~` for the home folder and the shared formatters (`Format`) for every figure.
3. `--json` output carries `source` when the figures could come from more than one place.

**A panel**
1. Follow `docs/DESIGN.md` section 7.1 (header, hero, graph, breakdown, facts, owners, footer) and section 12 (at most one sentence of prose: the finding).
2. Build it on `PanelFrame`; take every colour, radius and type size from `Tokens`.
3. Graphs are shapes (`Sparkline`, `SeriesLine`), never a SwiftUI `Canvas` (90 MB of GPU memory) and never a looping animation (it re-renders the panel every frame). Sections that change every second compare their displayed values (`Equatable` views, `.equatable()`).
4. Put formatting in a tested view-model function, not in the view body. Every user-visible string goes through the String Catalog.
5. Render it with `--render` (add a `GalleryEntries` entry), look at it in light and dark, and go through the checklist in `docs/DESIGN.md` section 14.

## Testing expectations

- Swift Testing (`import Testing`). Pure logic first; system sources get a live test that checks only what must hold on any supported Mac.
- CI runs on hosted runners with few cores and no GPU, battery or SMC sensors: hardware-dependent tests use fixtures, and timing budgets are relaxed when `CI=true`.
- Invariants get randomised tests with a fixed seed (see `PanelPlacementTests`, `BandedRankingTests`, `RemainderTests`).
- Anything long-lived gets a soak test with simulated time (`SoakTests`).
- A full `swift test` passes and `swift build` has zero warnings before anything is pushed.

## Definition of done

A screen is done when every item of `docs/DESIGN.md` section 14 holds, the tests pass,
`swift build` has no warnings, the String Catalog is current, and the change is described with
real command output.

## Never commit

Build output (`.build/`, `build/`), screenshots the README does not use, scratch files,
working notes or plans, spike code, design canvas sources (they live outside the repository),
secrets, anything from another project, or files generated by a tool.
