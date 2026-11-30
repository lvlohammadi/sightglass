# Roadmap

Milestones from `docs/PRD.md` section 12 and their state.

| Milestone | Scope | State |
|---|---|---|
| M0 Hardware spike | Which data sources work on macOS 27 and what they cost | Done: `docs/capabilities.md` |
| M1 Engine and vitals | Engine, menu bar items, panels for every vitals module, command-line tool | Done; numbers checked by `sightglass-verify` (240 of 243 checks at `6ab6552`; the three failures are explained in `docs/accuracy-audit.md`) |
| M2 Attribution and history | Owners, remainder, SQLite history, Timeline, Apps, Insights | Done: recording in the app, Timeline, Apps and Insights areas, Rewind, Receipts, Battery impact, Share |
| M3 Developer | Worktrees, agents, containers, ports, packages and toolchains | Done in the app (Developer and Packages areas and panel) and the CLI |
| M4 AI | Local models, coding-tool usage, provider status | Done in the app (AI area and panel) and the CLI; provider status pages are polled only when their switch is on (off by default) |
| M5 Network | Per-app and per-site traffic, quality, speed test, Wi-Fi | Done in the app (Network area and panel) and the CLI |
| M6 Release | Alerts, export, accessibility pass, published overhead figures, Homebrew tap | Alerts with notifications, Share and Timeline export, overhead figures, accessibility labels, localisation, the release script and the Homebrew tap (`lvlohammadi/tap`) done |

Checked by hand in the running app (build 148, 2026-11-29, before 0.1.0-beta.1): a second
launch hands over to the first; a pinned panel comes back after a relaunch; first run appears
on a clean preferences domain; search opens from `--search` (its results are checked by
`SearchActionTests`). Not checked by hand: Lens, Open at Login, the Claude Code status-line
path, the permission prompts, alert notifications arriving on screen.

Own cost (`docs/overhead.md`): the menu bar alone is within budget in Efficient (0.21% of one
core) and Balanced (0.75%) at 0.1.0-beta.2. The CPU panel pinned on screen is the open
question: its figure ranged from 1.86% to 3.46% across runs on a busy Mac, against a 2%
budget, and it is being re-measured on a quiet Mac with three runs per build.

Nothing is deferred past the first release. The adapter for Apple's `container` runtime is on
`main`, tested against recorded command output (the runtime is not installed on my
Mac). The optional privileged helper is on `main` (installed only when you choose to, from Settings or with `sudo`);
it was not installed or checked by hand for this release.

Releases are ad-hoc signed and not notarised, because both need a paid Apple Developer
membership, which I do not have. Building from source avoids the approval a download needs.
