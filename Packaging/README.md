# Packaging

Everything that turns the Swift package into a Mac app and a Homebrew formula.
`scripts/make-app.sh` uses all of it; nothing in here is generated.

| File | What it is |
|---|---|
| `Info.plist` | Template for the bundle's `Info.plist`. `make-app.sh` fills in the version (from `Sources/SightglassEngine/Version.swift`), the build number (the commit count) and the commit. |
| `Sightglass.entitlements` | The one entitlement the hardened runtime needs (Location, for the Wi-Fi network name), with the reasons. |
| `AppIcon.icon` | The app icon: an Icon Composer document (SVG layers and `icon.json`). |
| `flatten-icon.swift` | Draws a flat `.icns` from `AppIcon.icon` on Macs without Xcode. |
| `sightglass.rb` | The Homebrew formula, building from source. |
| `helper/install-helper.sh`, `helper/remove-helper.sh` | Install and remove the optional privileged helper (copied into the bundle; run as root through the administrator prompt in Settings › Privacy). |

## The icon

The mark is the Sightglass glyph from `docs/DESIGN.md` section 5, a ring with a liquid
line, set as the window of a sight glass. Layers, front to back:

1. `ring.svg`: the glyph's circle (radius 8.5 in its 24-unit box becomes 330 on the
   1024 canvas; the 1.6 stroke keeps its ratio at 62), rendered as glass.
2. `surface.svg` and `liquid.svg`: the glyph's wave
   (`M4 13.5c2.7-2.2 5.3-2.2 8 0s5.3 2.2 8 0`) at the same scale, as the liquid's top
   edge and as the liquid itself, clipped to the inside of the ring. The liquid's blue is
   the app's accent (`#0A6CFF`) rising to `#62D0FF`.
3. `roundel.svg`: a translucent glass disc behind them, the window itself.

The background is a slate gradient in the light appearance and near-black in dark. In
the tinted appearances the liquid turns white and the disc nearly clear, so the liquid
still reads in a single tint.

With Xcode, `actool` compiles the document into `Assets.car` (the layered icon macOS 27
shows, with light, dark, tinted and clear appearances) and `AppIcon.icns` (the small
sizes). With the Command Line Tools only, `flatten-icon.swift` draws the light appearance
at every size into `AppIcon.icns`.

After changing it, `make icon` renders every appearance and size to `build/icon`. Look at
16 pt and 512 pt before committing.

## Homebrew

`sightglass.rb` builds the app and the command-line tool from the release's source
archive with `scripts/make-app.sh`, installs `Sightglass.app` in its keg and links
`sightglass` into Homebrew's `bin`. It needs no download beyond the source: the package
has no dependencies.

It is published through the tap at
[github.com/lvlohammadi/homebrew-tap](https://github.com/lvlohammadi/homebrew-tap)
(`Formula/sightglass.rb`); users run `brew install lvlohammadi/tap/sightglass`. It is a
formula, not a cask: Sightglass is signed ad hoc and not notarised, and since Homebrew 5 a
cask of the prebuilt zip would arrive quarantined with no `--no-quarantine` to avoid it. A
copy built on the user's Mac carries no quarantine flag.

`Packaging/sightglass.rb` is the formula's one source; the tap holds an exact copy. On each
release, after the tag is pushed, `scripts/release.sh` prints the line that writes the tag's
url, sha256 and BUILD_NUMBER into this file and copies it unchanged to the tap:

```bash
scripts/update-tap.sh X.Y.Z BUILD_NUMBER            # downloads the tag's archive, updates this file, copies it to the tap, pushes the tap
scripts/update-tap.sh X.Y.Z BUILD_NUMBER --dry-run  # shows the change, pushes nothing
scripts/update-tap.sh --check                       # fails if the tap's formula differs from this file
```

Commit the updated `Packaging/sightglass.rb` here too. Never edit the tap's copy by hand.

## The privileged helper

`sightglass-helper` runs as root under launchd and answers one request: the counters of
the processes the installing user cannot read (root's and other accounts'). It is
optional; the app works without it.

It is a plain launchd daemon, not `SMAppService.daemon`, because `SMAppService` daemons
are tied to a Team ID that an ad-hoc signature does not have. Registration is refused
("Operation not permitted"), or the job breaks at the first update with a launch
constraint violation. A plain daemon in `/Library/LaunchDaemons`, installed by you with an
administrator password, needs no certificate.

- Install: Settings › Privacy › Install…, or `sudo "/Applications/Sightglass.app/Contents/Resources/helper/install-helper.sh" "$(id -u)"`.
- Remove: Settings › Privacy › Remove…, or `sudo …/remove-helper.sh`.
- It writes only its socket, `/var/run/io.github.lvlohammadi.sightglass.helper.socket`
  (owned by the installing user, mode 0600).
- It answers only that user, running code signed with Sightglass's identifiers.
- It speaks a versioned JSON protocol (`Sources/SightglassHelperKit`).
- After an app update that changes the protocol version, Settings offers Update….
