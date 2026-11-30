# Roadmap

Milestones from `docs/PRD.md` section 12, what is blocked, and what comes next.

## Done

| Milestone | Scope | State |
|---|---|---|
| M0 Hardware spike | Which data sources work on macOS 27 and what they cost | Done: `docs/capabilities.md` |
| M1 Engine and vitals | Engine, menu bar items, panels for every vitals module, command-line tool | Done; numbers checked by `sightglass-verify` (240 of 243 checks at `6ab6552`; the three failures are explained in `docs/accuracy-audit.md`) |
| M2 Attribution and history | Owners, remainder, SQLite history, Timeline, Apps, Insights | Done: recording in the app, Timeline, Apps and Insights areas, Rewind, Receipts, Battery impact, Share |
| M3 Developer | Worktrees, agents, containers, ports, packages and toolchains | Done in the app (Developer and Packages areas and panel) and the CLI |
| M4 AI | Local models, coding-tool usage, provider status | Done in the app (AI area and panel) and the CLI; provider status pages are polled only when their switch is on (off by default) |
| M5 Network | Per-app and per-site traffic, quality, speed test, Wi-Fi | Done in the app (Network area and panel) and the CLI |
| M6 Release | Alerts, export, accessibility pass, published overhead figures, Homebrew tap | Done: alerts with notifications, Share and Timeline export, overhead figures, accessibility labels, localisation, the release script and the Homebrew tap (`lvlohammadi/tap`) |

Since 0.1.0-beta.2, on `main` (details in `CHANGELOG.md`):

- App updates in Packages › Updates and `sightglass updates`, each source off until turned on.
- Internet quality recorded continuously, with drop markers and a poor-internet finding; owner
  history at any range; stretch summaries; network use by period.
- Per-app network on owners, GPU power, `serve --metrics`, `capture`, golden-output and replay
  tests, and the command-line faults from a hands-on check.
- Window: sidebar search field, back and forward, Disk and Power detail views, memory pressure
  bands, keyboard use with focus rings.
- Panels: unit hints, unmeasured rows hidden, pin on Overview, Retry and placeholder rows,
  hide and reorder for Network, Developer and AI sections.
- Developer: worktree removal with uncommitted changes, process trees, container processes,
  runtime prune, Kubernetes for local clusters, Disk panel cards.
- AI: one consent card, provider-incident badge, OpenCode, llama.cpp and vLLM speed.
- Helper protocol 2; estimates marked on chips other than the M3 Pro.
- Shortcuts and Spotlight actions, device batteries, drive health, settings sync through a
  folder, the engine's reasons in the String Catalog.

## Blocked

- **Desktop widgets and Control Center controls.** The extension must run in the App Sandbox,
  so it can only show data the app hands it. Handing it data needs an App Group, which macOS 15
  and later grant only to a signature with a Team ID; a Team ID needs a paid Apple Developer
  membership, which I do not have (`docs/capabilities.md`).
- **Notarised releases.** Also need that membership. Releases are signed ad hoc; building from
  source avoids the approval a download needs.
- **On-device phrasing of findings.** Not built: no model server was available to verify it.
- **A second language.** Needs translation and review by a fluent speaker
  (`docs/localisation.md`).

## Next

- **CPU panel own cost.** It measured between 1.86% and 3.46% of one core across runs on a busy
  Mac, against a 2% budget. Re-measure on a quiet Mac with three runs per build
  (`docs/overhead.md`).
- **Accuracy.** The quiet 30 + 30 verifier run for the newer checks; fix the GPU utilisation
  window (G1); confirm the P-cluster frequency reading (G4); re-test the VPN reading (D2)
  (`docs/accuracy-audit.md`).
- **Per-process network for other accounts** in the helper, which needs the network statistics
  source to run inside it as root.
- **Golden files** for the other subcommands. They cover seven today (`vitals`, `top`,
  `serve --metrics`, `net`, `ai`, `insights`, `why`); the rest print from inside the command
  functions and need a pure renderer first.
- **Checks by hand** not done yet: the optional helper installed; Apple's `container` runtime;
  Kubernetes on a local cluster; the Shortcuts actions in the Shortcuts app and Spotlight;
  device batteries with a real Bluetooth device; drive health on an external drive; settings
  sync between two Macs; llama.cpp, vLLM and Ollama servers; Lens, Open at Login, the Claude
  Code status-line path, the permission prompts, and alert notifications arriving on screen.
