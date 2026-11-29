# Security

## Supported versions

Sightglass has not had a release yet. Once it has, fixes go into the latest release only.

## Reporting a problem

Please report security problems privately, not in a public issue: use **Report a
vulnerability** on the repository's Security tab (GitHub private vulnerability
reporting). Include what you found, how to reproduce it, and the version
(`sightglass --version`). You will get an answer within a week; there is no bounty.

## What Sightglass does that matters for security

- It runs as you, with no administrator rights and no privileged helper. It reads the
  process table, IOKit services and the System Management Controller (read-only
  commands only) through unprivileged calls.
- It is not sandboxed, because the process table and the SMC are not readable from the
  sandbox. It is signed ad hoc with the hardened runtime and one entitlement (Location,
  for the Wi-Fi network name); see `Packaging/Sightglass.entitlements`.
- It reads files of other developer tools (git, Docker's socket, coding-tool logs and
  settings) read-only. Credentials of other tools are read only after a per-tool opt-in
  and are never stored or sent anywhere except to that tool's own service.
- It makes no network connection unless a feature that needs one is turned on; the
  README's privacy section lists them.
- Clean-up actions run only the tools' own commands, shown in full and confirmed first.

Releases are ad-hoc signed and not notarised, so macOS cannot vouch for a downloaded
copy. Each release lists SHA-256 checksums; building from source avoids trusting a
binary at all.
