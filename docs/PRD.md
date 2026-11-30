# macOS system monitor: product requirements and feature set

Date: 2026-11-28. Status: accepted; implementation under way.
Name: **Sightglass** (chosen 2026-11-28; a sight glass is the window on a machine that shows the level inside).

## Decisions

Every decision here is the author's, made either before writing or while writing; any of them can be revisited in an issue. Section 18 lists the decisions taken after this document was accepted, with their dates. A claim marked **(verify in M0)** rests on undocumented system behaviour and had to be confirmed on real hardware before it was promised; `docs/capabilities.md` records the results.

---

## 1. Intent

Build an open-source system monitor for the current macOS that answers a question existing monitors do not: **what is using my Mac, and why**. It covers the classic vitals (CPU, GPU, memory, disk, network, battery, temperatures) and joins them with things developers run all day: containers, listening ports, git worktrees, coding agents, local AI models, coding-tool quotas, and internet quality.

The author's bar: significantly better than every existing open-source monitor, judged on aesthetics, productivity, precision, speed, and developer and AI tooling. It is a native macOS application, released publicly from the author's personal GitHub.

### Why this shape

A benchmark of 14 open-source monitors and the main paid ones (appendix A) found:

- The classic monitor is crowded. Stats has 43.7k stars and weekly releases, and four new Swift monitors launched in 2026. All chase the same sensors and lag every new chip.
- Hardware monitors, container stats, port tools, AI quota trackers and internet-quality tools are all separate apps. No product joins them.
- History is short: 24 hours in Stats and AirStats. A history-window request has been open in Stats since 2022.
- Few tools are honest about bad readings. On macOS 27 several show CPU power as 0 W.
- No project publishes independent numbers for its own overhead.
- Stats does not accept outside pull requests.

The author chose **attribution-first** for the first release (section 5).

## 2. Who it is for

1. **Developers on Apple silicon Macs** who run containers, dev servers, several worktrees and coding agents at once, and need to know which of them is eating the machine. This is the primary user.
2. **Power users** who want an accurate, good-looking replacement for the menu bar monitor they have now.
3. **Contributors**, who need a codebase that is modular and testable enough to add a metric or an integration without touching the rest.

## 3. Goals, non-goals, anti-goals

### Goals

- **G1. Attribution.** Every resource (CPU, GPU where measurable, memory, disk I/O, network, energy) can be broken down by app, with helper processes folded into their parent app, and by developer grouping: container, worktree, agent session, model server.
- **G2. History.** Everything is recorded continuously and can be scrubbed back, so "what made the fans spin at 14:20?" has an answer.
- **G3. Findings, not only graphs.** The app states plain conclusions with evidence, for example "Memory pressure began when Simulator launched; swap has grown 6 GB since."
- **G4. Precision.** Every number has a defined source, unit and sampling window, and one of three states: measured, estimated, or unavailable. A reading that cannot be trusted is shown as unavailable, never as zero.
- **G5. Live.** Values update at least once a second by default and feel continuous.
- **G6. Low overhead.** The app works inside a published budget for its own CPU, memory and energy use (section 9) and reports its own cost in the UI.
- **G7. Native beauty.** It looks and behaves like a first-class macOS 27 app.
- **G8. Developer and AI views** that are useful enough to replace separate tools for containers, ports, worktrees, local models and coding-tool quotas.
- **G9. Open.** MIT licence, open to contributions, no telemetry, no project-run server.

### Non-goals for the first release

- Fan control. This is permanent, not only for the first release: temperatures are enough. Fan speed is shown read-only beside them because it comes from the same source at no extra cost.
- Bluetooth device batteries.
- Desktop widgets and Control Center controls.
- Disk health (S.M.A.R.T.).
- Weather, clocks, calendars, astronomy.
- Cleaner, uninstaller, or disk benchmark features.
- Kubernetes views, remote machines, multi-Mac sync.
- Mac App Store distribution.
- Intel Macs and any macOS before 27.

Section 13 lists which of these are planned for later.

### Anti-goals

These make the product a failure even if it works:

- A fabricated or silently wrong number anywhere.
- The monitor showing up as a noticeable consumer in its own attribution list.
- Sending any data off the machine without an explicit opt-in.
- A menu bar item that changes width and shifts its neighbours.
- A look that reads as a web dashboard in a window rather than a Mac app.
- Requiring an admin password to be useful.

## 4. Constraints

From research on the current platform (appendix B). Items marked verified were checked against Apple or project sources on 2026-11-28.

1. **Platform.** macOS 27.0 or later, Apple silicon only, Swift 6.4, Xcode 27.2 (verified: macOS 27 does not run on Intel).
2. **No sandbox, no App Store.** Sensors, container sockets and per-app network data are unreachable from a sandboxed app (verified for container sockets; verify in M0 for the rest). The standard way to ship such an app is a Developer ID signed, notarised build.
3. **No Apple Developer Program membership, ever (2026-11-29).** Sightglass is signed ad hoc and built from source; there is no Developer ID signature and no notarisation.
4. **Private interfaces.** Frequencies, temperatures, fan speeds, component power, GPU statistics and per-app network rest on undocumented interfaces that change per chip and per macOS release. Each such metric needs capability detection at start-up, an unavailable state, and a fast patch-release path.
5. **Component power is degraded on macOS 27.** Community reports say CPU, Neural Engine and memory power counters no longer advance for ordinary apps; GPU power still does. Treat component power as best-effort (verify in M0).
6. **No exact per-app GPU figure exists.** Show system GPU load beside an app's energy and memory, labelled as correlation.
7. **Other users' and system-owned processes** expose full detail only to root. An optional privileged helper covers them; the app must be useful without it.
8. **Permissions.** The Wi-Fi network name needs Location permission. A public IP lookup discloses the IP to a third party. Both are opt-in.
9. **Menu bar.** The system setting "Allow in the Menu Bar" has the final say on visibility, and macOS 27 adds an overflow control. Do not depend on programmatic highlight or occlusion state of the status item (verified as broken in 27.2).
10. **Liquid Glass** is mandatory for apps built with the macOS 27 SDK (verified).
11. **No backend.** The project runs no server. Anything that leaves the machine goes to a third party the user picked.

## 5. Approaches considered

### First-release shape

| | Attribution-first | Classic-first | Developer-only companion |
|---|---|---|---|
| First release | Core vitals, attribution with history, developer view, AI view, internet quality | Match Stats and iStat Menus module by module, then add developer and AI views | Developer and AI views only, no hardware monitoring |
| Strength | Wins where no one competes | Familiar checklist | Smallest build |
| Cost | Does not tick every iStat box on day one | Nothing distinctive at launch; most effort goes into per-chip sensor upkeep | The user still needs Stats beside it |

**Chosen: attribution-first.** The developer-only shape was dropped because it is not a replacement for the monitor the author uses today.

### How it is built

| | One process with a UI-free engine | Background recorder plus separate UI app | Non-Swift core with Swift UI |
|---|---|---|---|
| Idea | A single menu bar app holds the engine; the same engine package backs the command-line tool and the optional helper | A launch agent samples and stores; the app is only a viewer over XPC | Rust or C core for sampling, Swift for UI |
| Strength | Lowest overhead and least to go wrong; the lightest app in the benchmark is single-process | Recording survives a UI crash | Reuses existing open-source samplers |
| Cost | Recording stops if the app is quit | Two processes, an IPC protocol, harder updates | Works against the author's wish to use the newest Swift |

**Chosen: one process.** A menu bar app runs from login anyway, so it is the recorder. The engine has no UI imports, so moving it into a separate agent later is a packaging change, not a rewrite.

## 6. Product shape

### Surfaces

1. **Menu bar item.** (See section 18, item 10: every module can also have its own item and full panel.) Default is one combined item: a health glyph plus one or two values the user picks. It has a fixed width and stays visually quiet until something needs attention. Users can add separate items per module.
2. **Panel.** Opens from the menu bar item. Shows an overview of vitals, the top consumers right now, current findings, and compact sections for the developer, AI and network views. Each section opens its detail.
3. **Main window.** The professional surface, with these areas: Overview, Timeline, Apps, Developer, AI, Network, Insights.
4. **Notifications.** Alerts from rules the user sets and from high-severity findings.
5. **Command-line tool and local JSON output**, reading from the running app.
6. **Settings.**

### Sketches

Panel:

```
┌──────────────────────────────────────────────┐
│ CPU 23%   GPU 8%   MEM 71%   ↓4.2 ↑0.3 MB/s  │
│ ▁▂▃▅▃▂▁▂▃▂   pressure: normal   62°C         │
├──────────────────────────────────────────────┤
│ Using your Mac now                           │
│  Docker            38% CPU   6.1 GB   12 W   │
│  Xcode             21% CPU   4.8 GB    7 W   │
│  Claude Code (3)    9% CPU   2.2 GB    3 W   │
├──────────────────────────────────────────────┤
│ ● Swap grew 6 GB since Simulator launched    │
├──────────────────────────────────────────────┤
│ Containers 5 · Ports 7 · Worktrees 5 (38 GB) │
│ Models: qwen 14 GB loaded · Claude 62% used  │
│ Internet: 18 ms · 0% loss · good             │
└──────────────────────────────────────────────┘
```

Worktrees in the Developer area:

```
Worktrees                                 5 total · 38 GB
api / feat-search     ● 2 agents · node :3000    CPU 41%   3.9 GB
api / fix-login       ● 1 agent                  CPU  6%   1.2 GB
web / redesign        ○ idle 4 days · merged     —        11.4 GB   ← safe to remove
```

Timeline: a horizontal time axis with stacked lanes for CPU, memory, energy, network and temperature. Dragging a playhead updates a ranked list of what was using each resource at that moment, and findings appear as markers on the axis.

## 7. Feature set

Each feature is tagged **R1** (first public release, 1.0) or **Later**.

### 7.1 Core vitals (R1)

| Module | What it shows |
|---|---|
| CPU | Total and per-core use; efficiency and performance clusters shown separately; cluster frequency where available; load average; top apps |
| GPU | Utilisation; GPU memory where available; apps correlated with GPU load, labelled as correlation |
| Memory | App, wired, compressed and cached memory; pressure level; swap used and its growth rate; top apps by footprint |
| Disk | Space per volume including purgeable space; read and write rates; top apps by I/O; projected time until full |
| Network | Throughput per interface; top apps by traffic (verify in M0) |
| Battery and power | Charge, health, cycle count, adapter wattage, time remaining, total system power; component power as best-effort |
| Thermal | Temperatures and fan speeds, read-only, with per-chip detection; system thermal pressure state |
| System | Uptime, macOS version, chip, the monitor's own cost |

### 7.2 Attribution engine (R1)

- **Entities.**
  - App: the user-visible application, with its helpers, renderers and XPC services folded in.
  - Container runtime, and containers within it.
  - Agent session: a running coding agent such as Claude Code or Codex, with its child processes.
  - Model server: Ollama, LM Studio, or an MLX server.
  - Worktree: every process whose working directory is inside it.
- **One owner per process.** Every process has exactly one owner, so the main list sums to the total and nothing is counted twice. Precedence: container runtime, then model server, then agent session, then app. An agent started in a terminal therefore appears as its own row, not inside the terminal app's row.
- **Worktree is an overlay.** It is a second way to slice the same processes, shown as its own list with a "not in a worktree" remainder. It never adds rows to the main list.
- **Containers** are a breakdown inside their runtime's row, using the runtime's own figures.
- **Per-entity measures.** CPU time, memory footprint, disk bytes read and written, network bytes in and out, energy. All are computed as deltas over measured elapsed time.
- **Stable presentation.** Lists do not reorder on every sample; an entity keeps its row until its rank changes for several samples.
- **Coverage statement.** The UI says how much of the total is attributed and how much is hidden without the privileged helper.

### 7.3 History and Timeline (R1)

- Continuous recording to a local database while the app runs.
- System vitals thin with age: 1 second for the last hour, 10 seconds for 24 hours, 1 minute for 7 days, 15 minutes for 90 days.
- Per-entity history is coarser: 5 seconds for the last hour, 1 minute for 24 hours, 5 minutes for 7 days, 1 hour for 90 days.
- Per-entity history keeps the top consumers per interval by owner and sums the rest as "other". Worktree totals are stored as their own series.
- A storage cap, 200 MB by default, user-adjustable; the oldest fine-grained data is dropped first.
- Timeline view with scrubbing, zoom, and jump-to-finding.
- Export of a selected time range as JSON or CSV.

### 7.4 Insights (R1)

Findings come from deterministic rules. Each one names the entity, gives the numbers, and links to the stretch of the Timeline that supports it. First set:

- Sustained high CPU from one app or group.
- Memory pressure onset, tied to the launch or growth that preceded it.
- Swap growth.
- Steady footprint growth that suggests a leak.
- Thermal throttling, with the top energy users in that window.
- Battery drain, ranked by energy.
- A disk filling, with the projected date.
- One app dominating network traffic.
- Idle cost: a container, model or worktree that holds memory or disk but has done nothing for a set time.
- Connectivity drops and periods of poor internet quality.

Phrasing by an on-device language model is optional and off by default. Findings stay reproducible and traceable: the rule's sentence is the record, a worded one is shown only when it keeps every number and name, it is marked as generated, and alerts and notifications never use it.

### 7.5 Developer view (R1)

**Containers**

- Runtimes: Docker Desktop, OrbStack, Colima, Rancher Desktop and Podman through the Docker-compatible API, found by probing known socket paths. Apple's `container` tool through a separate adapter (R1 if M0 confirms a stable machine-readable interface, otherwise Later).
- Per container: state, image, uptime, CPU, memory against limit, network, block I/O, published ports. Containers are grouped by Compose project.
- The runtime's virtual machine is shown as the host-side cost, with containers as its breakdown.
- Actions: start, stop, restart, copy ID, open logs in the terminal.

**Listening ports**

- Port, protocol, owning process, and its app, worktree or container.
- Actions: open in browser, copy URL, quit the owning process (with confirmation).

**Worktrees**

- Repositories come from folders the user adds, plus automatic discovery from the working directories of running processes.
- Per worktree: branch, uncommitted change count, ahead and behind, last commit age, whether the branch is merged into the default branch, size on disk (computed lazily at low priority and cached).
- Live activity: agent sessions, dev servers, ports and containers started from it, with their CPU and memory.
- Actions: open in editor, terminal or Finder; remove a worktree. Removal asks for confirmation, shows what will be deleted, and refuses a worktree with uncommitted changes unless the user explicitly overrides.

**Agent sessions**

- Running coding agents with their worktree, uptime, CPU, memory and energy, including child processes.

### 7.6 AI view (R1)

**Local models**

- Ollama, LM Studio, and OpenAI-compatible local servers such as MLX; default local ports are probed and the user can add endpoints.
- Per server: loaded models, size, memory held, time until unload where the server reports it, the server process's footprint and energy, and system GPU load alongside.
- Tokens per second cannot be observed passively. An on-demand test the user starts measures it (verify in M0).

**Coding-tool usage**

- First providers: Claude Code, Codex, Cursor. Each is an isolated adapter, so one breaking does not affect the others.
- Shows usage against the current limit window and a countdown to reset.
- Data comes from local files first. Where a tool writes its limit window and reset time locally, that is used as is (verify in M0 for each of the three tools).
- Where local files hold only usage logs, the default view shows an estimate from those logs, marked as estimated, with no limit or countdown.
- **Open decision.** Exact limits and reset times may only be available by asking the vendor with the tool's stored sign-in. That means a keychain prompt, an undocumented endpoint, and possible exposure under the vendor's terms. Recommended: allow it as a per-provider opt-in with a plain explanation of what is read and where it is sent; never on by default. If the author declines, the feature stays at the estimate.
- Every figure shows its age; a failed refresh shows "stale since", not the old number as if current.

**Provider status**

- Reads public status pages for the AI providers the user enables, only while the AI view is enabled.
- An incident adds a badge to the AI section and can raise a notification.

### 7.7 Network and internet quality (R1)

- Continuous light probe of latency, jitter and packet loss to the router and to one public target, roughly one probe every five seconds, paused on battery saver.
- A plain quality rating derived from those numbers, with the numbers always visible.
- DNS lookup time.
- On-demand speed and responsiveness test using the system's own tool. It is never run automatically because it loads the connection.
- Wi-Fi: signal, noise, channel, band, link rate. The network name appears only after the user grants Location permission.
- Local addresses, router, DNS servers, and a VPN indicator labelled as a best guess.
- Public IP with location and network operator, opt-in, from a third-party lookup the user chooses from a short list or supplies as a URL.
- A log of connectivity drops on the Timeline.

### 7.8 Alerts (R1)

- Rules on any metric or entity: threshold, duration, and quiet hours.
- Delivered as system notifications, and visible as markers on the Timeline.

### 7.9 Command line and local data (R1)

- A command-line tool that prints current vitals, the attribution list, and history ranges as text or JSON.
- It reads from the running app; it does not sample on its own.
- A Prometheus-format endpoint is **Later**.

### 7.10 Settings and customisation (R1)

- Which modules are on, their update rate, and what the menu bar shows.
- History retention and storage cap.
- Privacy page listing every outbound connection the app can make, each with its own switch, all off by default except update checks.
- Install and remove for the optional privileged helper.
- Export and import of settings as a file.

## 8. Experience principles

- **Native first.** Liquid Glass materials, system typography, standard window and toolbar behaviour, light and dark appearance.
- **Colour means attention.** Neutral by default; colour marks what needs a look.
- **Numbers that sit still.** Tabular digits, fixed-width items, values that ease between samples, lists that resist reordering.
- **Three states everywhere.** Measured, estimated (marked), unavailable (a dash and a reason on hover).
- **Evidence one step away.** Every finding and every total opens what it is made of.
- **Keyboard-complete** main window, including search across apps, containers, ports and worktrees.
- **Accessible.** VoiceOver descriptions for graphs, Reduce Motion and Increase Contrast respected.
- **English at launch**, with all text localisable and layouts that work right-to-left.

### Screens for the design phase

The design is produced with Claude Code. Its form: a design system (colour, type, spacing, materials, motion) plus high-fidelity screens the author reviews in a browser, then carried into SwiftUI. Engine work in M1 runs in parallel with it; M1 interface work starts once the menu bar item and panel designs are approved.

The design phase must cover: the menu bar item in its combined and separate forms and all three value states; the panel; each main-window area (Overview, Timeline, Apps, Developer with its four parts, AI with its three parts, Network, Insights); an entity detail view; alert rule editing; settings including the privacy page; first-run and permission prompts; the helper install flow; empty, loading, stale and unavailable states for every module.

## 9. Performance and precision budgets

All figures are and are targets to confirm or adjust after M0. There is no independent baseline in the field; the only published comparison is one vendor's test (appendix A).

| Situation | CPU, share of one core, 5-minute average | Memory |
|---|---|---|
| Menu bar only, default modules, recording on | at most 0.5% | at most 80 MB |
| Panel open | at most 2% | at most 120 MB |
| Main window open on Timeline | at most 5% | at most 200 MB |

Further requirements:

- **Sampling tiers.** Fast vitals every 1 second (0.5 to 5 seconds selectable). Per-process attribution every 2 seconds while a view shows it and every 5 seconds otherwise. Slow items such as disk space, battery health and worktree state every 10 to 60 seconds. Worktree disk size and speed tests only on demand or at low priority.
- **Always recorded.** The recorder needs system vitals, per-owner attribution, worktree totals and the internet-quality probe. These run whenever the app runs.
- **Readers stop when unused.** Everything else is read only while a visible view or an alert rule needs it: Wi-Fi detail, container statistics when no runtime is up, model servers when none is found, worktree git state, coding-tool usage.
- **The budget wins.** If M0 shows that recording does not fit the budget, history resolution and the number of entities kept per interval give way first. The budget is raised only by a deliberate decision.
- **Adaptive.** Rates drop on battery saver and under thermal pressure.
- **Self-measurement.** The app measures its own CPU, memory and energy and shows them. Each release publishes these figures with the method used.
- **Timing.** Rates use measured elapsed time from a monotonic clock, never the nominal interval.
- **Accuracy checks.** Per-app CPU and memory agree with a reference tool sampled over the same window to within 2 percentage points and 5% respectively. The test suite replays recorded fixtures per chip family.
- **Chip support claim.** The only hardware on hand is a MacBook Pro with an M3 Pro (Mac15,6, 18 GB, macOS 27.2.1). A chip family counts as verified once fixtures captured on it pass the accuracy checks. On any other chip, private-source readings carry a "detected, not verified" mark. The command-line tool includes a fixture-capture command so owners of other chips can contribute; 1.0 claims verification only for families with fixtures.
- **Start-up.** The menu bar item shows live values within 1 second of launch.

## 10. Privacy and security

- No telemetry, analytics or crash upload.
- No project-run server.
- Outbound connections are limited to: update checks, provider status pages, the user's chosen IP lookup, coding-tool usage endpoints, and app update checks (one switch per source: Homebrew, the App Store lookup, apps' own feeds, macOS's software update). Each is switchable; all but update checks start off.
- Probes go to the router and a public target the user can change or turn off.
- History stays on the machine, in the user's Library folder.
- Credentials for other tools are read only after per-provider opt-in and are never stored by the app.
- The privileged helper is optional, does the minimum (reading process data for other users, nothing destructive), accepts connections only from the signed app, and can be removed from Settings.
- Destructive actions (quitting a process, stopping a container, removing a worktree) always confirm and say what will happen.

## 11. Technical decisions

All are.

- **Language and UI.** Swift 6.4 with strict concurrency. SwiftUI for views; AppKit status items for the menu bar, for control over fixed-width custom drawing.
- **Structure.** One Xcode project with Swift packages:
  - Engine: samplers, attribution, store, insights. No UI imports.
  - Integrations: container runtimes, git, AI adapters, network probes. Each behind a protocol with a recorded-fixture test double.
  - App: menu bar, panel, main window, settings.
  - CLI.
  - Helper: the optional privileged daemon.
- **Sampling.** One sampler actor off the main thread publishes a coalesced snapshot; the UI commits at most once per tick. One shared subscription to the system's performance counters.
- **Storage.** Fixed ring buffers in memory for live data; SQLite for history. Not SwiftData, which is a poor fit for time series.
- **Graphs.** Canvas or Core Graphics for the menu bar and live graphs; Swift Charts for history views.
- **Dependencies.** As few as possible. Sparkle for updates is expected.
- **Distribution (2026-11-29).** Ad-hoc signing and building from source only; no Developer ID signature and no notarisation, because both need a paid Apple Developer membership. Releases are an ad-hoc signed build attached to GitHub releases plus a Homebrew formula in the author's own tap that builds from source. Costs, to verify before the first pre-release: each user approves a downloaded copy once in System Settings under Privacy and Security; system permissions such as Location may be asked again after each update; the privileged helper may not be installable at all.
- **Helper.** Registered through the system's service-management API and reached over XPC. Without a Developer ID it may not be installable; the app works without it and says so in Settings.
- **Licence.** MIT.
- **Repository.** Public on the author's personal GitHub, with contribution guide, issue templates, and a documented way to add a metric or an integration.

## 12. Milestones

Each milestone gets its own implementation plan. Public pre-releases start at M1 so the signing and update path is proven early.

Capacity is the author working with Claude Code. No date is fixed: milestones ship when their "done when" holds. If R1 must shrink, cut in this order: the Apple `container` adapter, the Cursor usage adapter, alert rules beyond simple thresholds, Wi-Fi and IP detail. Attribution, history and the Timeline are never cut.

| | Scope | Done when |
|---|---|---|
| **M0. Hardware spike** (throwaway code) | On my M3 Pro MacBook Pro under macOS 27.2.1, test every source marked "verify in M0": performance counters, temperature and fan readers, per-app network, helper folding, working-directory lookup, unprivileged ping, container sockets, Apple `container` output, what Claude Code, Codex and Cursor write locally about limits and resets, the new menu bar API, and sampling cost | A capability table exists; this document's feature set and budgets are confirmed or amended |
| **Design phase** | Design system and every screen in section 8 | Owner approves the designs |
| **M1. Engine and vitals** | Engine package, core vitals, menu bar item, panel, settings basics, release build on the chosen route, updater | 0.1 pre-release installs and updates cleanly by the chosen route; budgets met for menu-bar-only |
| **M2. Attribution and history** | Entities, per-app measures, recording, Timeline, Apps area, Insights, optional helper | 0.2: "what used the machine at time T" is answerable |
| **M3. Developer view** | Containers, ports, worktrees, agent sessions | 0.3 |
| **M4. AI view** | Local models, coding-tool usage, provider status | 0.4 |
| **M5. Network** | Quality probe, speed test, Wi-Fi, IP, drop log | 0.5 |
| **M6. Release** | Alerts, command-line tool, export, accessibility pass, published overhead figures, Homebrew tap formula that builds from source, documentation | 1.0 public release |

## 13. Later

In rough priority order: desktop widgets and Control Center controls; Bluetooth batteries; disk health; Prometheus endpoint; more coding-tool providers; Shortcuts and Spotlight actions; Kubernetes context and pods; more languages; settings sync.

## 14. Success measures

- Budgets in section 9 met and published for every release.
- Accuracy checks in section 9 pass on each supported chip family.
- No reading shown as zero when its source is unavailable.
- From a notification or a memory of "it was slow at 14:20", the user reaches the responsible app in three interactions or fewer.
- A developer can see, without opening another tool: which container, worktree or agent is using the machine; which ports are open and who owns them; which models are loaded; how much coding-tool quota is left.
- A new metric or integration can be added without changing the engine's core.

## 15. Risks

| Risk | Response |
|---|---|
| A macOS update or new chip breaks a private source | Capability detection, unavailable state, per-chip fixtures, quick patch releases |
| Component power stays unavailable on macOS 27 | Total system power and per-app energy still work; component power is marked best-effort |
| Coding-tool vendors change formats or endpoints | Isolated adapters, stale state, local files preferred |
| Per-app network turns out unreliable | M0 decides; fallback is per-interface totals plus the helper |
| Scope is large for one release | Milestones ship as pre-releases; each is useful alone |
| Recording cost exceeds budget | M0 measures; tiers and top-N limits are adjustable |
| Releasing without notarisation puts off non-developer users and blocks the helper | Accepted by the author: building from source and approving once in System Settings are documented in the README |
| Menu bar behaviour in macOS 27 keeps changing | Avoid the known-broken calls; keep the status item code small and isolated |

## 16. Open items

No item is open. Decided:

1. ~~The product name~~: Sightglass.
2. ~~Release route~~: decided 2026-11-29, ad-hoc signing and building from source only; pre-releases on GitHub through `scripts/release.sh`.
3. ~~Coding tools' stored sign-ins~~: never read. Exact limits come from each tool itself, per tool and off by default ("Live limits"): Claude Code passes them to Sightglass as its status line, and the installed `codex` command reports Codex's.
4. ~~Location and repository~~: `~/Developer/sightglass`, github.com/lvlohammadi/sightglass.

## 17. Left to the builder

- Exact private interfaces and keys per chip, within the M0 findings.
- The SQLite access layer and schema.
- The IPC between the app and the command-line tool.
- How helper processes are folded into their parent app.
- Probe targets and default thresholds for findings and the quality rating.
- CI layout and release automation.
- Test fixture format.

---

## 18. Addendum, 2026-11-28: decisions after acceptance

Decisions taken after this document was accepted, in the order they were made.

1. **Name.** Sightglass. The glyph is a ring with a liquid line. A search found no Mac monitor of that name; a trademark check has not been done.
2. **Fan control is permanently out.** Temperatures and fan speed are read-only.
3. **Detail views added to R1 (asked for more detail).** CPU, Memory and Network each get a full detail view opened from Overview:
   - CPU: user and system split, load, per-core use and frequency, clusters, top owners with threads, CPU time and wakeups, power and heat.
   - Memory: composition (app, wired, compressed, cached, free), pressure and swap history, top owners with growth, leak suspects, what would free memory.
   - Network: interfaces, connections per owner with remote host, port and protocol, and per-interface throughput.
4. **Developer scope widened (widened on request).** Added to R1:
   - Worktree detail: process tree, ports, containers, disk breakdown, guarded removal.
   - Container detail: live statistics, limits, ports, mounts, log tail, processes inside.
   - Developer disk: reclaimable space in container images, volumes and build caches, and in per-project build folders.
   - Search across everything (⌘K) with actions.
   - A quick developer section in the menu bar panel.
   - Command-line tool output designed alongside the app.
5. **Design.** Produced as a Claude Design canvas, "Sightglass Design". The specification in the repository is `docs/DESIGN.md`; the canvas's HTML sources are kept outside the repository (owner, 2026-11-28: the repository holds only product code, tests and documentation). The author accepts that the implementation may differ in detail from the canvas as long as it is executed to the same standard.
6. **Build tooling.** The app is built with Swift Package Manager and wrapped into an app bundle by `scripts/make-app.sh`; there is no Xcode project. Xcode 27.2 is installed since 2026-11-29 and adds the layered app icon, the String Catalog tool and Instruments; the Command Line Tools alone still build and test everything else.
7. **Repository.** `sightglass` under the author's GitHub account, created private and public since 2026-11-29 at the owner's request, with 0.1.0-beta.2 as its first public pre-release. Commits use the account's GitHub no-reply address, not a work address, and nothing in the repository names the owner's employer or work projects.
8. **Project location.** `~/Developer/sightglass`.
9. **Coding-tool exact limits.** The recommended default stands: per-tool opt-in, off by default.
10. **Menu bar first (2026-11-28).** Everything must be usable from the menu bar. So:
   - Each module can be its own menu bar item with its own full panel: CPU (with GPU), Memory, Network, Disk, Power and heat (battery, temperatures, fan speed read-only), Developer, AI. The combined item with the overview panel stays the default; the user picks which items show and in what order.
   - Every module panel has the same frame: a header with the title, a pin button that keeps the panel open as a small floating window, and a button that opens the same view in the main window; then the main figure, a live graph, the breakdown, "who is using it" (top owners), actions, and a range control.
   - The main window is secondary: nothing may require it.
   - Design: the panels of the "Sightglass Design" canvas, specified in `docs/DESIGN.md` sections 7 and 16 (the canvas's HTML sources are outside the repository).
   - Build order for the interface: per-module items and panels first (CPU and Memory first), then the combined overview panel, then the main window.
11. **M0 corrections (from `docs/capabilities.md`).** This Mac has 11 cores (6 efficiency, 5 performance), not 12. Interface byte counters come from the interface MIB because `getifaddrs` returns 32-bit, rounded values on macOS 27. System power and temperatures come from the SMC (read only); the battery gauge's power figure is a minute old and its temperature key is gone. CPU, Neural Engine and memory power stay unavailable, as section 4 expected.
12. **The menu-bar-only CPU budget cannot be met at a one-second refresh on macOS 27.2 (open).** A bare AppKit app that changes one status item once a second uses 1.17% of one core on my M3 Pro (measured 2026-11-29, `docs/overhead.md`): AppKit re-renders each status item into the menu bar's replicas on every change, about 12 ms of main-thread time. That alone is more than the 0.5% budget in section 9, before any sampling. Sightglass therefore keeps the one-second default (goal G5 and the design), adds a "Menu bar refresh" setting (1, 2 or 5 s) and the glyph-only form, and publishes the measured cost of each. The author should choose between raising the menu-bar-only budget (to about 2%) or changing the default refresh.
13. **Testing and benchmark standards.** Every pure calculation has unit tests with edge cases (rates over elapsed time, counter wrap and reset, zero and negative deltas, a process that exits between samples, clock jumps, sleep gaps). Every system source has a fixture test and a live test that can be skipped off this hardware. Attribution has randomised invariant tests with a fixed seed (owners plus the remainder add up to the total). A test fails if any unavailable reading is rendered as 0. The CLI has golden-output tests for text and JSON. View models, formatters and the menu bar item's fixed widths are tested without UI. Coverage is reported in `docs/coverage.md` (target 85% of engine lines); benchmarks in `docs/benchmarks.md`; the app's own cost in `docs/overhead.md`. A budget test fails when a tick or a source regresses past its threshold.
14. **Packages and toolchains.** A Developer area that finds every package manager, shared cache, project dependency folder and toolchain version installed, sizes them exactly (each file counted once across hard links and clones), and suggests clean-ups. Built by its own module (`SightglassPackages`); design in `docs/DESIGN.md` section 8.2. Requirements for clean-up:
   - Shared caches are cleaned only through the tool's own command (for example `pnpm store prune`, `npm cache clean --force`, `go clean -cache`, `brew cleanup`); the exact command is shown before it runs. A tool with no safe built-in prune is offered nothing.
   - A project folder is offered for removal only when a lockfile or manifest can rebuild it, never while a process is using it, and never source, lockfiles or anything outside the listed folder. Removal goes through a confirmation that lists the paths and total size; symlinks are resolved and anything leaving the selected root is refused.
   - Sightglass suggests and never deletes by itself. No clean-up runs in tests against the real home folder.
15. **Signature features.** The features in `docs/DESIGN.md` section 15 are part of R1: the living glyph, Rewind, Why, Normal for this Mac, Receipts, Lens, Battery impact and Share a moment. Every figure in them traces to a measurement; forecasts and inferences carry the estimate mark.
16. **Menu bar refresh in Efficient mode (2026-11-29).** In Efficient mode the menu bar items redraw at most every 3 seconds (a slower setting, 5 s, still applies). Balanced and Detailed keep the "Menu bar refresh" setting (2 s by default). An item is redrawn only when its built content differs from what it shows. Panels and the window still update every second.

## Appendix A. Benchmark summary

Collected 2026-11-28 from the GitHub API, project READMEs, source and issue trackers. "?" means not verified.

### Open-source projects

| Project | Stars | Activity | Stack | Notes |
|---|---|---|---|---|
| exelban/stats | 43.7k | weekly releases | Swift, AppKit | Widest module set; 24-hour history; fan control "legacy"; no outside pull requests; sensors lag each new chip |
| kennss/SiliconScope | 1.0k | active, new 2026 | SwiftUI | Session record and replay; workload verdicts; on-demand tokens-per-second test |
| byrencheema/airstats | 534 | active, new 2026 | Swift | Single process; lowest claimed overhead |
| farukkamcici/mectrics | 166 | 2026-09 | Swift | Adaptive sampling; fixed-width items; one quiet health badge |
| vladkens/macmon | 2.2k | active | Rust terminal | No sudo; JSON and Prometheus output |
| metaspartan/mactop | 1.7k | 2026-09 | Go terminal | Menu bar mode; ports layout |
| aristocratos/btop | 35.6k | active | C++ terminal | Cross-platform; Apple silicon GPU partial |
| Abdenasser/neohtop | 9.5k | active | Rust, Tauri | Process viewer; about 2 minutes of history |
| gao-sun/eul | 10.0k | stalled since 2021 | SwiftUI | No Apple silicon temperatures |
| yujitach/MenuMeters | 3.1k | maintained | Objective-C | Maintainer points users to Stats |
| iglance/iGlance | 2.5k | discontinued | Swift | |
| macmade/Hot | 3.1k | 2024 | Swift | Thermal only |
| tlkh/asitop | 4.6k | stalled | Python | Needs sudo |
| SwiftBar / xbar | 4.8k / 18.1k | 2026 / 2021 | Swift / Go | Script hosts; plugins for Docker stats and kube context |

### Neighbouring tools

- **AI quotas:** CodexBar (23.4k stars, 69 providers, reset countdowns, incident badges; complaints about keychain prompts, power drain and memory growth), OpenUsage, ClaudeBar.
- **Developer:** port-killer (5.2k), Gantry (per-container charts across Docker, OrbStack, Colima and Apple `container`), OrbStack's own menu (no stats).
- **Local models:** only hobby-scale tools; nothing mature shows loaded models in the menu bar.
- **Internet quality:** no open-source tool combines latency, jitter, loss, responsiveness, IP, VPN and Wi-Fi.
- **Paid:** iStat Menus 7.5 (one-time licence, about $12 to $15 per a third-party review), Sensei ($29 a year or $59 once), TG Pro ($20 list).

### Feature coverage

Y yes, P partial, N no, ? not verified.

| Area | Stats | SiliconScope | AirStats | macmon | mactop | iStat 7 | This product, R1 |
|---|---|---|---|---|---|---|---|
| CPU, memory, disk, network | Y | Y | Y | P | Y | Y | Y |
| GPU | Y | Y | Y | Y | Y | Y | Y |
| Temperatures and fan speed | Y | Y | P | P | Y | Y | Y, read-only |
| Fan control | P | ? | N | N | P | Y | Not planned |
| Bluetooth batteries | Y | ? | ? | N | N | Y | Later |
| Per-app attribution | P | Y | P | Y | Y | P | Y, with groupings |
| History | P, 24 h | Y, sessions | P, 24 h | P | P | Y | Y, 90 days |
| Alerts | Y | P | Y | N | N | Y | Y |
| Desktop widgets | Y | ? | Y | N | N | ? | Later |
| Containers, ports, worktrees | N | P | N | P | P | N | Y |
| AI: models, quotas, status | N | P | N | P | P | N | Y |
| Internet quality and IP | P | ? | P | N | N | P | Y |
| Command line or local data | P | P | ? | Y | Y | P | Y |

### Published overhead

One vendor-run test on one M3 Pro, panel closed: Stats 3.0.9 used 1.93% CPU and 145 MB; iStat Menus 0.116% and 64 MB; AirStats 0.046% and 11 MB (about 70 MB once warm). The author says the gap is not fully explained. No independent measurement exists.

### What users praise

- iStat Menus: one combined item; efficiency and performance cores styled apart; rules on every metric; settings export.
- Stats: free, no telemetry, fast support for new chips, per-module intervals.
- mectrics: fixed-width items; one health badge that stays quiet.
- ftop: values ease between samples; process list resists reordering; helpers fold into their app; sampling stops when hidden.
- SiliconScope: verdicts in plain words; colour only for attention; replay.
- CodexBar: reset countdowns instead of raw percentages.

### Key sources

- https://github.com/exelban/stats and its issues 3621, 1194, 2733
- https://github.com/kennss/SiliconScope
- https://github.com/byrencheema/airstats and https://airstats.app/benchmark
- https://github.com/farukkamcici/mectrics
- https://github.com/Nongfsq/ftop
- https://github.com/vladkens/macmon and its issue 76
- https://github.com/metaspartan/mactop
- https://github.com/steipete/CodexBar
- https://github.com/productdevbook/port-killer
- https://getgantry.github.io/index.html
- https://bjango.com/mac/istatmenus/

## Appendix B. Platform findings

V = verified against the cited source on 2026-11-28. U = from how existing tools work, to verify in M0.

| Topic | Finding | |
|---|---|---|
| macOS | 27 "Golden Gate", released 2026-09-14; 27.2.1 current; Apple silicon only | V |
| Toolchain | Xcode 27.2, Swift 6.4 | V |
| Liquid Glass | Automatic with the 27 SDK; the opt-out is ignored | V |
| Menu bar | New expanded-interface API on status items, undocumented; visibility governed by System Settings; highlight and occlusion signals broken in 27.2 | V |
| Swift Charts | No performance work since 2024; forum reports of high CPU under real-time updates | V |
| Component power | CPU, Neural Engine and memory energy counters frozen for ordinary apps on 27; GPU still advances; root does not help | V, community-reported |
| Battery temperature | No longer returned by the power-source API on 27 | V |
| Per-core CPU, memory, swap, interface throughput, purgeable space | Public APIs | U |
| Cluster frequency, GPU statistics | Private performance counters, no root | U |
| Temperatures, fan speed | Private sensor interfaces, keys differ per chip, no root to read | U |
| Per-process CPU, memory, disk, energy | Public for the user's own processes; other users' processes need root | V |
| Per-process network | Private interface used by the system's own tools, no root | U |
| Per-process GPU | Not available | V |
| Wi-Fi name | Needs Location permission; no bypass | V |
| Container sockets | Unreachable from the sandbox; paths differ per runtime; Apple `container` has no Docker socket | V |
| Ollama, LM Studio | Local HTTP endpoints list loaded models | V |
| Privileged helper | System service-management API plus XPC | V |
| Developer Program | $99 a year; no waiver for individuals | V |

Key sources:

- https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes
- https://developer.apple.com/documentation/xcode-release-notes/xcode-27_2-release-notes
- https://developer.apple.com/documentation/appkit/nsstatusitem
- https://developer.apple.com/forums/thread/836113
- https://developer.apple.com/forums/thread/788364
- https://developer.apple.com/forums/thread/732431
- https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/resource.h
- https://raw.githubusercontent.com/vladkens/macmon/main/readme.md
- https://docs.ollama.com/api/ps
- https://lmstudio.ai/docs/developer/rest
- https://github.com/apple/container
- https://developer.apple.com/support/fee-waiver
