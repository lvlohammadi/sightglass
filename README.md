# Sightglass

[![CI](https://github.com/lvlohammadi/sightglass/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/lvlohammadi/sightglass/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/lvlohammadi/sightglass?label=release)](https://github.com/lvlohammadi/sightglass/releases/latest)
[![Licence: MIT](https://img.shields.io/github/license/lvlohammadi/sightglass)](LICENSE)

A macOS menu bar monitor that answers one question: **what is using this Mac, and why.**

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.jpg">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.jpg">
    <img src="docs/screenshots/hero-light.jpg" width="720" alt="Sightglass: the This Mac panel open under its menu bar item, with the CPU, memory, developer and AI panels behind it">
  </picture>
</p>

Sightglass shows CPU, GPU, memory, disk, network, power and temperatures in the menu bar,
and attributes them to apps, container runtimes, coding-agent sessions, local model servers
and git worktrees. A reading it cannot trust is a dash with the reason, never a zero.

**Version 1.0.3.** Apple silicon, macOS 27 or later.

### Known limitations in 1.0

- **Not signed by Apple.** There is no Developer ID (no paid Apple Developer membership), so
  the app is signed ad hoc and the first open needs one approval in System Settings, as
  described under Install.
- **Verified on one chip.** Every figure was checked against macOS's own tools on an M3 Pro.
  On other chips, figures from private sources (cluster frequency, GPU power, temperatures)
  are marked as estimates (≈) until they are verified there.
- **Background recording is off by default.** Per-app network usage and internet quality are
  recorded only while a Network panel or window is open, unless you turn on "Record network
  usage in the background" or "Record internet quality in the background" (Settings ›
  History). With them off, the Network traffic alert rule, Transferred in receipts and quality
  drops on the Timeline cover only those minutes.
- **On-device phrasing is off by default**: finding text is written by fixed rules unless you
  turn on the on-device model.
- **Never tried by hand**: the optional privileged helper (protocol 3; never installed, its
  protocol and checks have unit tests); the adapter for Apple's `container` runtime (recorded
  command output only); llama.cpp, vLLM and Ollama figures (fixtures and mock servers only);
  the Shortcuts actions seen in the Shortcuts app; device battery levels with a real Bluetooth
  device; drive health on an external drive; settings sync between two Macs; Claude Code's
  live limits through its status-line path; trackpad pan and pinch on graphs; Lens and alert
  notifications arriving on screen. Kubernetes and App Store updates were verified live;
  settings sync, the Shortcuts actions, Open at Login and the update check were verified as
  far as one Mac allows.
- **Not built**: desktop widgets and Control Center controls (they need an App Group, which
  needs a Team ID from a paid Apple Developer membership,
  [docs/capabilities.md](docs/capabilities.md)); per-process network for other accounts in
  the helper (it needs the network statistics source to run as root); Cursor's exact plan
  limits (Cursor writes none locally).
- **Own CPU cost is over budget; memory is within.** Measured at 1.0.2 on a Mac in use (load
  3.3–4.1): menu bar only 0.56% of one core and 23–38 MB (budget 0.5%, 80 MB); CPU panel pinned
  3.03% and 45 MB (budget 2%, 120 MB); main window on Overview 11.2% and 122 MB (budget 5%,
  200 MB; 8.2% on a quiet Mac before the release). The pinned panel's cost is SwiftUI's
  rendering of its per-second sections; the window's is the Overview's per-second update and
  a floor of about 4.3% that remains with its content hidden and is not yet broken down. The cost with background network recording on is not measured
  ([docs/overhead.md](docs/overhead.md)).
- **Accuracy**: 270 of 273 verifier checks pass at 1.0.3, on a Mac in use. Failing, under
  load: the efficiency cores' frequency (17 of 23 rounds inside ±5%), and two checks whose
  compared rounds are all inside tolerance but some rounds lack a value (the memory child's
  footprint, 23 of 30; loopback per app, 21 of 30)
  ([docs/accuracy-audit.md](docs/accuracy-audit.md)).

## Install

### Homebrew

```bash
brew install lvlohammadi/tap/sightglass
```

Builds Sightglass from its tagged source (about two minutes; the Xcode Command Line Tools
are enough). Link the app into Applications to find it in Spotlight:
`ln -sf "$(brew --prefix)/opt/sightglass/Sightglass.app" /Applications/Sightglass.app`.
That is a symbolic link into Homebrew's Cellar, not a copy: it follows `brew upgrade`.

### Download

In Terminal:

```bash
curl -fLO https://github.com/lvlohammadi/sightglass/releases/download/v1.0.0/Sightglass-1.0.0.zip
ditto -x -k Sightglass-1.0.0.zip /Applications
open /Applications/Sightglass.app
```

A copy downloaded with `curl` carries no quarantine flag, so macOS opens it without asking.

From a browser instead: download `Sightglass-1.0.0.zip` from the
[release page](https://github.com/lvlohammadi/sightglass/releases/tag/v1.0.0),
open it and move **Sightglass** to Applications. The first time you open it:

1. macOS says it could not verify the app. Click **Done**.
2. Open **System Settings › Privacy & Security**, scroll to the message about Sightglass,
   click **Open Anyway** and confirm.

That is needed once per downloaded version: Sightglass is not signed by Apple or notarised,
because that needs a paid Apple Developer membership, which I do not have. If macOS says the
app "is damaged and can't be opened", see
[Troubleshooting and FAQ](https://github.com/lvlohammadi/sightglass/wiki/Troubleshooting-and-FAQ#macos-says-the-app-is-damaged-cannot-be-opened-or-could-not-be-verified).
The release page lists SHA-256 checksums (`SHA256SUMS.txt`).

### Build from source

With the Swift 6.4 toolchain (the Xcode Command Line Tools are enough):

```bash
git clone https://github.com/lvlohammadi/sightglass.git && cd sightglass
make app
cp -R build/Sightglass.app /Applications/
```

A copy built on your own Mac opens without any prompt.

Every route, updating and uninstalling: [Installation](https://github.com/lvlohammadi/sightglass/wiki/Installation).

## What it does

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/modules-dark.jpg">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/modules-light.jpg">
    <img src="docs/screenshots/modules-light.jpg" width="720" alt="Every module panel side by side: Network, Disk, CPU and GPU, Memory, Power and heat, Developer and AI">
  </picture>
</p>

**Menu bar.** One combined item by default, or one item per module: CPU and GPU, Memory,
Network, Disk, Power and heat, Developer, AI. Each opens a full panel that can be pinned as
a floating window.

**Panels.** The main figure, a live graph with history, the breakdown, and who is using
it: one owner per process, with a remainder row so the rows add up to the machine's total.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/window-dark.jpg">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/window-light.jpg">
    <img src="docs/screenshots/window-light.jpg" width="720" alt="The main window: the Overview area with history graphs and the owners using the Mac">
  </picture>
</p>

**History.** Recorded to a local SQLite file while the app runs. A playhead and a stretch
selection on every graph, Rewind for the last hour, the usual range for this Mac, Receipts
for builds and agent sessions, internet quality and its drops, export as JSON or CSV.

**Insights and alerts.** Findings from recorded history, a "Why" chain of measured facts
for a slow, hot or draining Mac, and alert rules that arrive as notifications.

**Developer.** Git worktrees, coding-agent sessions, containers per runtime, Kubernetes pods
on a local cluster, listening ports, builds and tests as units of work, package caches and
toolchains, and app updates from Homebrew, the App Store, each app's own feed and macOS. Every
clean-up, prune or update uses the tool's own command, shown and confirmed before it runs.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/developer-ai-dark.jpg">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/developer-ai-light.jpg">
    <img src="docs/screenshots/developer-ai-light.jpg" width="720" alt="The Developer area with worktrees, agent sessions and containers, beside the Developer and AI panels">
  </picture>
</p>

**AI.** Local model servers and their models (with generation speed for llama.cpp and vLLM),
coding-tool usage read from each tool's own files or OpenCode's own command after a per-tool
opt-in, provider status pages (off by default).

**Network.** Traffic per app and per site, router and internet quality, a speed test when
you ask for one.

**Mac app.** Lens (⌃⌥⌘L) for the app in front, Search (⌃⌥⌘K), Shortcuts and Spotlight
actions, Bluetooth device batteries, the internal SSD's health, settings sync through a folder
you choose, start at login, light and dark, Reduce Transparency, Increase Contrast and Reduce
Motion honoured.

<p align="center">
  <img src="docs/screenshots/styles.jpg" width="720" alt="The same panel in the available styles: glass and solid themes, palettes and graph styles">
</p>

**Command line.** `sightglass vitals`, `top`, `ports`, `history`, `why`, `updates` and more,
each with `--json`, and `serve --metrics` for Prometheus on 127.0.0.1: [Command-line tool](https://github.com/lvlohammadi/sightglass/wiki/Command-line-tool).

## Privacy

- No telemetry, analytics or crash upload, and no server run by the project.
- History stays on this Mac, in a local SQLite file. Site names from network traffic never leave it.
- One connection is on by default: once a day Sightglass asks `api.github.com` whether a
  newer release exists. It downloads and installs nothing; it shows what is new and opens
  the release page. The first-run screen and Settings have its switch.
- Every other connection happens only for a feature you turn on: the public address lookup
  (to a service you choose), provider status pages, coding-tool limits after a
  per-tool opt-in, and app update checks, one switch per source (Homebrew, App Store with
  bundle identifiers only, each app's own feed, macOS). The speed test runs only when you
  start it.
- Local model servers and Kubernetes clusters are queried on this Mac only; a remote
  Kubernetes context is named and left alone. Credentials of other tools are read only after
  opt-in and are never stored.
- Settings sync (off by default) writes to a folder you choose; Sightglass itself sends
  nothing.
- Permissions are asked when a feature first needs them, each with its reason and a "Not
  now": Location only to show the Wi-Fi network's name, Notifications for alerts, and
  Local Network to measure how quickly the router answers.
- Nothing is written to hardware: temperatures and fans are read only.
- The optional privileged helper (Settings › Privacy) runs as root only after you install it
  with an administrator password. It answers two read-only questions (other accounts' process
  counters and listening ports), only to your copy of Sightglass, and is removed from the same place.
- Every connection and its switch: [Privacy and permissions](https://github.com/lvlohammadi/sightglass/wiki/Privacy-and-permissions).

## Own cost and accuracy

Measured on an M3 Pro with `scripts/measure-overhead.sh`, five minutes per run, 1.0.2, default
settings, the measured copy recording to its own history file, **on a Mac in use** (loads
3.3–4.1 at the start of each run):

| Configuration | Runs | CPU, share of one core | Memory, peak | Budget | Verdict |
|---|---|---|---|---|---|
| Menu bar only | 2 | 0.56% (0.51%, 0.62%) | 23–38 MB | 0.5%, 80 MB | **CPU over** |
| CPU panel pinned | 1 | 3.03% | 45 MB | 2%, 120 MB | **CPU over** |
| Main window (Overview) | 1 | 11.2% | 122 MB | 5%, 200 MB | **CPU over** |

The window measured 8.2% on a quiet Mac with the same fixes. The 1.0.0 figures were measured
while another copy of the app recorded the same history file and were replaced in 1.0.1.

Method and every run: [docs/overhead.md](docs/overhead.md).

Accuracy: the independent verifier (`sightglass-verify`) compares the figures with the
system's own tools. At 1.0.3, on a Mac in use, it passed 270 of 273 checks; the failing ones,
all under load, are the efficiency cores' frequency and two checks with rounds that lack a
value (the memory child's footprint, loopback per app).
[docs/accuracy-audit.md](docs/accuracy-audit.md) has every check.

## Documentation

The [wiki](https://github.com/lvlohammadi/sightglass/wiki) covers every panel, setting and
command: [Quick start](https://github.com/lvlohammadi/sightglass/wiki/Quick-start) ·
[Menu bar](https://github.com/lvlohammadi/sightglass/wiki/Menu-bar) ·
[Settings reference](https://github.com/lvlohammadi/sightglass/wiki/Settings-reference) ·
[Accuracy](https://github.com/lvlohammadi/sightglass/wiki/Accuracy) ·
[Troubleshooting and FAQ](https://github.com/lvlohammadi/sightglass/wiki/Troubleshooting-and-FAQ) ·
[Building from source and contributing](https://github.com/lvlohammadi/sightglass/wiki/Building-from-source-and-contributing).

Release notes: [CHANGELOG.md](CHANGELOG.md). Security reports: [SECURITY.md](SECURITY.md).
Contributing: [CONTRIBUTING.md](CONTRIBUTING.md) and the
[code of conduct](CODE_OF_CONDUCT.md).

## Uninstall

Quit Sightglass, delete the app (and `brew uninstall sightglass` for a Homebrew install), then
`rm -rf ~/Library/Application\ Support/Sightglass && defaults delete io.github.lvlohammadi.sightglass`
to remove its history and settings. If you turned on the optional helper or Claude Code's
live limits, undo them first:
[Installation › Uninstalling](https://github.com/lvlohammadi/sightglass/wiki/Installation#uninstalling).

## Licence

MIT. See [LICENSE](LICENSE).

The app icon is original to this project. Product names, logos and app icons that Sightglass
shows (for apps on your Mac, container runtimes and coding tools) belong to their owners;
showing them implies no endorsement.
