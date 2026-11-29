# SightglassPackages

The packages and toolchains module. It finds every package manager, shared cache, dependency folder
and runtime version on the Mac, measures them so the numbers equal `du`, and proposes safe clean-up.
It reads; it changes something only when a caller passes a confirmed proposal to `CleanupExecutor`.

## Public API

```swift
let scanner = PackagesScanner()                       // MachineEnvironment.current(), all adapters
let found = await scanner.detect()                    // tools, caches, toolchains (no sizes)
let (caches, _) = await scanner.caches()              // shared caches and stores, measured
let (toolchains, _) = await scanner.toolchains()      // runtime versions with last use, measured
let deps = await scanner.dependencies(roots: nil)     // dependency folders under ~ (or chosen roots)
let jobs = await scanner.runningJobs()                // pnpm install, cargo build… running now

let sizes = SizeScanner(cache: ScanCache.load(from: url))   // background priority, cancellable, cached
let result = await sizes.measure(["/path/a", "/path/b"])    // RootMeasurement per root
result.reports      // SizeReport: allocatedBytes, kilobytes (= du -sk), exclusiveBytes, cloneSharedBytes…
result.combined     // CombinedUsage: each file once across roots (= du -skc)

let planner = CleanupPlanner()
let proposal = planner.propose(folder: folder, root: "/Users/me/Developer")   // or cache:, toolchain:
CleanupExecutor().execute(proposal, confirmedPreview: proposal.preview, dryRun: true)
```

The command line exposes the same data: `sightglass deps`, `sightglass caches`,
`sightglass toolchains`, each with `--json`.

## Ecosystems

One adapter per ecosystem (`EcosystemAdapter`), all in `Adapters.all`:

| Adapter | Tools | Caches and stores | Toolchains |
|---|---|---|---|
| JavaScript | node, npm, pnpm, Yarn, Corepack, Bun, Deno | npm `_cacache`, npx, pnpm stores (each layout), pnpm metadata, Yarn classic and Berry, Bun, Deno, Corepack, node-gyp, nvm downloads, Prisma engines | nvm, fnm, Volta, mise, asdf |
| Python | python3, pip, pipx, uv, Poetry, pyenv, Conda | pip, pipx apps, uv, Poetry, Conda `pkgs` | python.org frameworks, pyenv, uv |
| Rust | cargo, rustup | Cargo registry and git, rustup toolchains and downloads | rustup toolchains |
| Go | go | module cache, build cache | GOROOT, toolchains Go downloaded |
| Java and Kotlin | gradle, mvn | Gradle caches, distributions, JDKs; Maven repository; Kotlin/Native | JDKs, SDKMAN, Gradle wrapper distributions |
| Ruby | ruby, gem, bundle | user gems, Bundler cache | rbenv, rvm, chruby |
| PHP | composer, php | Composer cache and global packages | |
| .NET | dotnet | NuGet packages | .NET SDKs |
| Swift and Apple | swift, pod | SwiftPM caches, CocoaPods cache and spec repos, DerivedData and its module cache, the command-line Clang module cache, Xcode caches, device support (iOS, watchOS, tvOS, visionOS, macOS), archives, component downloads, simulator devices (with a device count), test clones, simulator caches and runtime images | every Xcode bundle with a working `xcodebuild`, swift.org toolchains |
| Homebrew | brew | download cache, Cellar, Caskroom | runtime formulae (node, python@, go, openjdk…) |
| Test browsers | | Playwright, Puppeteer | one per browser build |

Detection reads files and environment variables. A tool runs only for `--version`, from `/`, with a
five-second timeout and with update checks, telemetry and downloads switched off
(`SystemCommandRunner.quietVariables`). A missing ecosystem costs a few `stat` calls.

## How sizes are measured

`DiskUsage.measure` walks with `fts` in physical mode, as `/usr/bin/du` does:

- every entry adds `st_blocks` (512-byte units); the kilobyte figure is the total rounded up once;
- a non-directory with more than one link counts once per walk (device and inode);
- symbolic links count as links and are never followed, the root included;
- an unreadable directory adds nothing and is reported;
- other volumes are not entered (like `du -x`), and skipped mount points are listed.

So `SizeReport.kilobytes` equals `du -sk <folder>`, and `CombinedUsage.kilobytes` equals
`du -skc <roots…>` for disjoint roots. A root nested in another is left out of the combined total;
plain `du` would count it twice.

On top of `du`'s figure, each report says what removing the folder alone would free
(`exclusiveBytes`): files with one link minus the blocks APFS shares with a clone
(`ATTR_CMNEXT_PRIVATESIZE`, read with one `getattrlistbulk` per directory), plus hard-linked files
whose every link is inside. pnpm and Bun clone packages from their store on APFS, so a 700 MB
`node_modules` can free under 1 MB. Blocks shared by two clones inside the same folder count as
shared, so `exclusiveBytes` is a lower bound in that case; APFS local snapshots can also keep freed
blocks.

## Scanning without hurting the machine

`SizeScanner` and `DependencyFinder` run on one serial background-QoS queue with throttled disk I/O
(`IOPOL_THROTTLE`). Walks check a cancellation flag every 512 entries; cancelling the calling task
stops the walk, and partial results are marked incomplete and never cached. Roots are chosen by the
caller; `/` and non-local volumes are refused.

A cached root is reused only when its fingerprint (root inode and modification time, and the name,
type, size, inode and modification time of every direct child) is unchanged and, where the
file-system event log can be read, no event touched it since its walk began. Save the cache with
`ScanCache.save(to:)`; nothing is written unless the caller asks.

## Cost, and doing nothing when not asked

Nothing in the module runs on its own: no timer, no file-system watcher, no background task.
Creating a `PackagesScanner` or `SizeScanner` reads nothing; each method does its work when called
and returns. The event log is read only during `SizeScanner.measure`, through a stream that is
stopped before the call returns. A view that is closed therefore costs nothing; the app decides when
to call (on demand, as `docs/ARCHITECTURE.md` describes for package scans).

Measured on the reference Mac (M3 Pro, 1395 folders, 13.2 M entries under the home folder): a full
first scan takes about 16 minutes at background priority (842 s of it measuring, 15,600 entries per
second, peak footprint 28 MB, 59 MB with JSON output); a rescan with the saved cache, when little
changed, measures in 79 s and finishes in about 3 minutes, most of it the folder search and last-use
evidence.

## Last used

`LastUsedResolver` takes the first available evidence, in order: a process running in the project
(measured as now), the newest modification outside the dependency folder, git activity (HEAD, index,
reflog, worktrees included), then the access time of the folder, which is marked estimated.

## Clean-up

- Shared caches only through the tool's own command (`ToolCommand`), shown in full before it runs.
  Commands that may reach the network are not offered (Maven purge, `npx playwright uninstall`).
- Project folders only when a lockfile or manifest can rebuild them, never while a process has its
  working directory in the project, its executable in the folder, or a file open in it; the folder
  must be a real directory (not a link) whose resolved path lies strictly inside the selected root.
- `CleanupExecutor.execute` runs only when `confirmedPreview` equals the proposal's preview, checks
  every guard again, refuses folders with another volume or an unreadable part inside, and moves to
  the Trash by default. Deletion unlinks entry by entry and never follows links. A dry run changes
  nothing.

Tests run clean-up only on temporary fixtures, with tool commands sent to a recording fake.

## Adding an ecosystem

Write a type that conforms to `EcosystemAdapter`, use the `MachineEnvironment` helpers (`location`,
`cache`, `tool`, `versionFolders`, `packageVersion`, `homebrewVersion`), add it to `Adapters.all`,
add dependency-folder rules to `DependencyRules.all` and job patterns to `RunningJobDetector`, and
cover it in `AdapterTests` with a fixture.
