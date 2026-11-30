Read [AGENTS.md](AGENTS.md): it is the guide for every AI agent working in this repository.

The rules agents have broken before, in short (AGENTS.md has all of them):
- No employer or work-project names anywhere; `example.com` hosts and neutral folder names in samples.
- Nothing on the owner's screen for checks: `scripts/make-app.sh --no-launch`, `--render` for views.
- Never stop a Sightglass process you did not start; stop your own copy by its pid.
- Measure cost on a quiet Mac, three runs per build, with the load average.
- An unavailable reading is a dash with a reason, never 0, in the app, the CLI and every export.
- Branch, pull request, full `swift test`, zero warnings, `scripts/update-strings.sh --check`; never rewrite `main`.
