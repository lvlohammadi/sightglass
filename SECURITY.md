# Security

## Supported versions

| Version | Supported |
|---|---|
| 1.0.x | Yes: fixes go into the latest 1.0 release |
| 0.1.0 pre-releases (beta.1, beta.2) | No: update to 1.0 |

## Reporting a problem

Please report security problems privately, not in a public issue: use **Report a
vulnerability** on the repository's Security tab (GitHub private vulnerability
reporting). Include what you found, how to reproduce it, and the version
(`sightglass --version`). You will get an answer within a week; there is no bounty.

## What Sightglass does that matters for security

- It runs as you, with no administrator rights. It reads the process table, IOKit
  services and the System Management Controller (read-only commands only) through
  unprivileged calls.
- An optional privileged helper exists, installed only when you choose to (Settings › Privacy,
  with macOS's administrator prompt, or `sudo`). It runs as root, answers one read-only
  request over a Unix socket owned by the installing user (mode 0600), checks the caller's
  user id and code-signing identifier (an ad-hoc signature has no team to check, so the
  user id is the real barrier), and writes nothing but its socket. It has not yet been
  installed by the project itself; its protocol and checks are covered by unit tests
  (`Sources/SightglassHelperKit`, `Packaging/README.md`).
- It is not sandboxed, because the process table and the SMC are not readable from the
  sandbox. It is signed ad hoc with the hardened runtime and one entitlement (Location,
  for the Wi-Fi network name); see `Packaging/Sightglass.entitlements`.
- It reads files of other developer tools (git, Docker's socket, coding-tool logs and
  settings) read-only, whenever a view that shows them is open. Turning on Claude Code's
  live limits adds Sightglass as Claude Code's status line in its settings file (and
  turning it off removes it); Codex's live limits run the `codex` command. Neither sends
  anything to a server run by the project.
- Its log (errors and state changes, subsystem `io.github.lvlohammadi.sightglass`) holds no
  measurements, names, paths or addresses in clear.
- One connection is on by default: a daily check of GitHub's release list for a newer
  version (it downloads nothing). Every other connection needs its feature turned on; the
  wiki's Privacy and permissions page lists each one with its switch.
- Clean-up actions run only the tools' own commands, shown in full and confirmed first.

Releases are ad-hoc signed and not notarised, so macOS cannot vouch for a downloaded
copy. Each release lists SHA-256 checksums; building from source avoids trusting a
binary at all.
