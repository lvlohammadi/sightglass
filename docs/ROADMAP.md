# Roadmap

Milestones from `docs/PRD.md` section 12, what is blocked, and what comes next.

## Done

| Milestone | Scope | State |
|---|---|---|
| M0 Hardware spike | Which data sources work on macOS 27 and what they cost | Done: `docs/capabilities.md` |
| M1 Engine and vitals | Engine, menu bar items, panels for every vitals module, command-line tool | Done; numbers checked by `sightglass-verify` (the result at the 1.0.0 commit and every failure are in `docs/accuracy-audit.md`) |
| M2 Attribution and history | Owners, remainder, SQLite history, Timeline, Apps, Insights | Done: recording in the app, Timeline, Apps and Insights areas, Rewind, Receipts, Battery impact, Share |
| M3 Developer | Worktrees, agents, containers, ports, packages and toolchains | Done in the app (Developer and Packages areas and panel) and the CLI |
| M4 AI | Local models, coding-tool usage, provider status | Done in the app (AI area and panel) and the CLI; provider status pages are polled only when their switch is on (off by default) |
| M5 Network | Per-app and per-site traffic, quality, speed test, Wi-Fi | Done in the app (Network area and panel) and the CLI |
| M6 Release | Alerts, export, accessibility pass, published overhead figures, Homebrew tap | Done: alerts with notifications, Share and Timeline export, overhead figures, accessibility labels, localisation, the release script and the Homebrew tap (`lvlohammadi/tap`) |

**1.0.0 shipped on 2026-11-30.** It includes everything below since 0.1.0-beta.2 (details in
`CHANGELOG.md`):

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

**Unreleased, after 1.0.2:** remove any linked worktree from the panel, its context
menu or the Developer window, with or without its branch (`git branch -d` only); Settings ›
Developer (sections, order, rows, hidden clean worktrees, stale age, agent wait threshold);
ahead and behind, last commit, stale marks, build and test outcomes, and agent wait times in
the Developer panel (`CHANGELOG.md`).

## Blocked

- **Desktop widgets and Control Center controls.** The extension must run in the App Sandbox,
  so it can only show data the app hands it. Handing it data needs an App Group, which macOS 15
  and later grant only to a signature with a Team ID; a Team ID needs a paid Apple Developer
  membership, which I do not have (`docs/capabilities.md`).
- **Notarised releases.** Also need that membership. Releases are signed ad hoc; building from
  source avoids the approval a download needs.
- **A second language.** Needs translation and review by a fluent speaker
  (`docs/localisation.md`).

## Next

- **CPU panel own cost.** Pinned on screen, it is over its 2% budget; the cost is SwiftUI
  rendering the per-second figures. The options are drawing those parts as one layer each, or
  a slower panel refresh in Efficient mode (a policy decision) (`docs/overhead.md`).
- **Accuracy.** The two checks that fail under load and reproduce: the P-cluster frequency
  reads about 6.6% above the load's own cycles (G4), and the history keeps about 84% of a
  short-lived child's CPU time. Fix the GPU utilisation window (G1); re-test the VPN reading
  (D2) (`docs/accuracy-audit.md`).
- **Background recording cost.** Measure per-app network recording and the quality probe
  when switched on, and lower their cadence or batch size where it pays.
- **Golden files** for the other subcommands. They cover seven today (`vitals`, `top`,
  `serve --metrics`, `net`, `ai`, `insights`, `why`); the rest print from inside the command
  functions and need a pure renderer first.
- **Other chips.** Verify the private sources on chips other than the M3 Pro, so their
  figures stop being marked as estimates.
- **Checks by hand** not done yet: the optional helper installed (protocol 3, including its
  network counts); Apple's `container` runtime; the Shortcuts actions seen in the Shortcuts
  app; device batteries with a real Bluetooth device; drive health on an external drive;
  settings sync between two Macs; llama.cpp, vLLM and Ollama servers; the Claude Code
  status-line path; trackpad pan and pinch; Lens and alert notifications arriving on screen.
