# Roadmap

Milestones from `docs/PRD.md` section 12 and their state.

| Milestone | Scope | State |
|---|---|---|
| M0 Hardware spike | Which data sources work on macOS 27 and what they cost | Done: `docs/capabilities.md` |
| M1 Engine and vitals | Engine, menu bar items, panels for every vitals module, command-line tool | In progress: engine, CLI, menu bar items and panels work; history interaction and benchmarks under way |
| M2 Attribution and history | Owners, remainder, SQLite history, Timeline, Apps, Insights | Attribution done; history store in progress in its own module |
| M3 Developer | Worktrees, agents, containers, ports, packages and toolchains | Ports in the CLI; the rest in progress in their own modules |
| M4 AI | Local models, coding-tool usage, provider status | Not started |
| M5 Network | Per-app and per-site traffic, quality, speed test, Wi-Fi | In progress in its own module |
| M6 Release | Alerts, export, accessibility pass, published overhead figures, Homebrew tap | Not started |

Releases are ad-hoc signed and built from source; there is no Developer ID route.
