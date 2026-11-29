# Roadmap

Milestones from `docs/PRD.md` section 12 and their state.

| Milestone | Scope | State |
|---|---|---|
| M0 Hardware spike | Which data sources work on macOS 27 and what they cost | Done: `docs/capabilities.md` |
| M1 Engine and vitals | Engine, menu bar items, panels for every vitals module, command-line tool | Done; numbers checked by `sightglass-verify` (242 of 243 checks, `docs/accuracy-audit.md`) |
| M2 Attribution and history | Owners, remainder, SQLite history, Timeline, Apps, Insights | Done: recording in the app, Timeline, Apps and Insights areas, Rewind, Receipts, Battery impact, Share |
| M3 Developer | Worktrees, agents, containers, ports, packages and toolchains | Done in the app (Developer and Packages areas and panel) and the CLI |
| M4 AI | Local models, coding-tool usage, provider status | Done in the app (AI area and panel) and the CLI; provider status pages are not polled by the app |
| M5 Network | Per-app and per-site traffic, quality, speed test, Wi-Fi | Done in the app (Network area and panel) and the CLI |
| M6 Release | Alerts, export, accessibility pass, published overhead figures, Homebrew tap | Alerts with notifications, Share and Timeline export, overhead figures, accessibility labels, localisation and the release script done; a published Homebrew tap not done |

Checked by hand in the running app (build 148, 2026-11-29): a second launch hands over to the
first; a pinned panel comes back after a relaunch; first run appears on a clean preferences
domain; search opens from `--search` (its results are checked by `SearchActionTests`).
Own cost is over budget in all three measured states (`docs/overhead.md`). Not checked by
hand: Lens, Open at Login, the update check, the permission prompts, alert notifications
arriving on screen.

Nothing is deferred past the first release. The adapter for Apple's `container` runtime is on
`main`, tested against recorded command output (the runtime is not installed on the owner's
Mac). The optional privileged helper is on `main` (installed only by the owner, from Settings or with `sudo`);
it was not installed or checked by hand for this release.

Releases are ad-hoc signed and built from source; there is no Developer ID route.
