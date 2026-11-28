# M0 Hardware Spike and M1 Engine, Vitals, CLI and App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prove which data sources work on the owner's Mac (M0), then ship a UI-free engine, an attribution layer, a command-line tool and a menu bar app with panel and main window that show live, real values (M1).

**Architecture:** One SwiftPM package. `SightglassEngine` has no UI imports: raw counters come from small source protocols, a `Sampler` actor turns them into rates over measured elapsed time and publishes one coalesced `Snapshot` per tick. The command-line tool and the app are thin clients of that actor. Private system interfaces are declared in one C target and every one of them is capability-checked at start-up.

**Tech Stack:** Swift 6.4 (language mode 6, strict concurrency), SwiftPM only (no Xcode), Swift Testing, SwiftUI + AppKit (`NSStatusItem`, `NSPanel`), Canvas for live graphs, system `libsqlite3` later, no third-party dependencies.

**Spec:** [docs/PRD.md](../PRD.md) (sections 7.1, 7.2, 8, 9, 11, 18) and the design sources in `design/` (`meridian.css`, `Main.dc.html`, `MenuBar.dc.html`, `Overview.dc.html`, `CPU.dc.html`).

**Execution note.** The owner pre-approved proceeding without review, so this plan is executed immediately after it is written. Decisions taken on the way are appended under "Decisions log" at the end.

## Global Constraints

- macOS 27.0 or later, Apple silicon only. `platforms: [.macOS(.v27)]`, `swift-tools-version: 6.4`.
- No Xcode: everything must build with `swift build` and test with `swift test` from the command-line tools.
- `SightglassEngine` imports no AppKit and no SwiftUI.
- No `sudo`, no privileged helper, no third-party dependencies, no outbound network call.
- A reading that cannot be trusted is `.unavailable(reason)` and renders as a dash (`—`), never as `0`.
- Estimated values are marked with `≈` and second-level text colour.
- Rates divide by measured elapsed time from a monotonic clock, never by the nominal interval.
- Sampling tiers: vitals every 1 s; per-process every 2 s while a view shows it and every 5 s otherwise; slow items (disk space, battery, thermal sensors) every 10 to 60 s.
- Budget, menu bar only: at most 0.5% of one core averaged over 5 minutes, at most 80 MB.
- One owner per process. Precedence: container runtime, model server, agent session, app (helpers folded in).
- Worktree is an overlay slice with a "not in a worktree" remainder; it never adds rows to the owner list.
- Menu bar item: fixed width, 22 pt high, 7 pt corner, 12 pt semibold tabular digits, 10 pt labels; combined form is 188 pt (8 + 16 + 40 + 40 + 58 + 3 gaps of 6 + 8).
- Colours, radii, type sizes and motion come from `design/meridian.css`. `design/` is read-only.
- Respect Reduce Motion; every graph and the menu bar item carry VoiceOver labels.
- Per-owner CPU uses the Activity Monitor convention (100% = one core); system CPU uses 100% = all cores. Both are labelled.

## Review Focus

1. **A counter goes backwards** (interface reset, 32-bit wrap, pid reuse): the rate for that interval is unavailable, never negative or huge. Test in Task 2 (`CounterRate`) and Task 6 (pid reuse keyed by start time).
2. **First sample has no predecessor**: every rate is unavailable until the second sample; nothing shows `0`. Test in Task 4 (`Sampler` first snapshot).
3. **A process vanishes or refuses access between listing and reading**: it is skipped and counted as unattributed in the coverage figure; the sweep never throws. Test in Task 6.
4. **The Mac sleeps or the sampler stalls**: elapsed time is the real gap; a gap longer than five nominal intervals drops the baseline instead of averaging across it. Test in Task 4.
5. **Zero elapsed time or zero total ticks**: no division by zero, result is unavailable. Test in Task 2 and Task 3.

---

## File Structure

```
Package.swift
Makefile
Sources/
  CSightglassPrivate/            C declarations for private system functions (only if M0 shows they work)
  SightglassEngine/
    Core/        Reading, MonotonicClock, RingBuffer, CounterRate, Format
    Model/       Vitals, Snapshot, Owner types
    Samplers/    one file per source: protocol + system implementation + pure calculator
    Attribution/ ProcessIdentity, OwnerClassifier, OwnerAggregator, WorktreeResolver, TopN, StableRanking
    Engine/      SamplingPlan, Sampler (actor), VitalsHistory
  sightglass/                    command-line tool
  SightglassApp/
    Design/      Tokens.swift (from meridian.css)
    Components/  Sparkline, ReadingText, Card, Bar, Chip, OwnerRow, Glyph
    MenuBar/     StatusItemController, StatusItemView
    Panel/       PanelController, PanelView
    Window/      MainWindowController, Sidebar, OverviewView, CPUDetailView, MemoryDetailView
    AppModel.swift, AppDelegate.swift, main.swift
Tests/SightglassEngineTests/
scripts/        make-app.sh, measure-overhead.sh, accuracy-check.sh
Spikes/         quarantined M0 code: separate packages, never built by the root package
docs/           capabilities.md, overhead.md, accuracy.md, screenshots/
```

---

### Task 1 (M0): Hardware spike and capability table

**Files:**
- Create: `Spikes/hardware/` and `Spikes/process/` (separate SwiftPM packages), each with `FINDINGS.md`
- Create: `docs/capabilities.md`

- [ ] **Step 1:** Probe system-level sources in `Spikes/hardware`: `host_processor_info`, `host_statistics64`, `vm.swapusage`, memory-pressure sysctl and dispatch source, `getifaddrs` and `NET_RT_IFLIST2`, `IOPSCopyPowerSourcesInfo` and `AppleSmartBattery`, IOAccelerator `PerformanceStatistics`, HID temperature events, SMC keys and fans, IOReport groups (which energy counters advance), thermal pressure, volume space, block-storage statistics. Record cost per sample over at least 200 iterations.
- [ ] **Step 2:** Probe per-process and developer sources in `Spikes/process`: process list, `proc_pid_rusage` (newest version; time units; coverage), full-sweep cost, accuracy against `top`, working directory, responsible process, arguments, listening ports, per-process network, unprivileged ICMP, Docker-compatible sockets, coding-tool local files (key names only).
- [ ] **Step 3:** Write `docs/capabilities.md`: one table `Source | Works | Cost per sample | Notes`, then the consequences for the product (what becomes "unavailable").
- [ ] **Step 4:** Amend the PRD-derived assumptions in later tasks where M0 contradicts them; note each change in the Decisions log.
- [ ] **Step 5:** Commit `Spikes/` (quarantined, with a README saying it is throwaway) and `docs/capabilities.md`; push.

Done when: every source in the task brief has a row backed by output seen on this Mac.

---

### Task 2: Engine core value types

**Files:**
- Create: `Sources/SightglassEngine/Core/Reading.swift`, `MonotonicClock.swift`, `RingBuffer.swift`, `CounterRate.swift`, `Format.swift`
- Test: `Tests/SightglassEngineTests/ReadingTests.swift`, `RingBufferTests.swift`, `CounterRateTests.swift`, `FormatTests.swift`

**Interfaces (produced):**

```swift
public enum Reading<Value: Sendable>: Sendable {
    case measured(Value), estimated(Value), unavailable(String)   // reason shown on hover
    public var value: Value? { get }
    public var isAvailable: Bool { get }
    public func map<T>(_ f: (Value) -> T) -> Reading<T>
}   // Equatable, Codable when Value is: {"state":"measured","value":23.1} / {"state":"unavailable","reason":"…"}

public struct MonotonicTime: Sendable, Comparable, Hashable { public var nanoseconds: UInt64
    public func seconds(since earlier: MonotonicTime) -> Double }
public protocol EngineClock: Sendable { func now() -> MonotonicTime }
public struct SystemClock: EngineClock   // clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); does not tick during sleep

public struct RingBuffer<Element: Sendable>: Sendable {
    public init(capacity: Int); public mutating func append(_ e: Element)
    public var elements: [Element] { get }   // oldest first
    public var last: Element? { get }; public var count: Int { get }; public let capacity: Int }

public enum CounterRate {
    /// nil when elapsed <= 0 or the counter went backwards.
    public static func perSecond(previous: UInt64, current: UInt64, elapsedSeconds: Double) -> Double?
}

public enum Format {   // UI-free text used by both the CLI and the app
    public static func percent(_ fraction: Double) -> String          // 0.234 -> "23"
    public static func bytes(_ b: UInt64) -> (value: String, unit: String)   // 6_549_825_126 -> ("6.1","GB")
    public static func rate(bytesPerSecond: Double) -> (value: String, unit: String) // -> ("4.2","MB/s")
    public static func duration(seconds: Double) -> String            // 18_600 -> "5 h 10 m"
}
```

- [ ] **Step 1:** Write the failing tests. Key assertions:
  - `Reading.unavailable("x").value == nil`; `Reading.measured(2).map { $0 * 2 } == .measured(4)`; `.estimated` survives `map`; JSON round-trip of all three states.
  - `RingBuffer(capacity: 3)` after appending 1…5 has `elements == [3, 4, 5]`, `count == 3`, `last == 5`.
  - `CounterRate.perSecond(previous: 100, current: 300, elapsedSeconds: 2) == 100`; backwards counter → `nil`; `elapsedSeconds: 0` → `nil`; negative elapsed → `nil`.
  - `Format.bytes(18 * 1_073_741_824) == ("18", "GB")`; `Format.bytes(6_549_825_126).value == "6.1"`; `Format.rate(bytesPerSecond: 4_404_019) == ("4.2", "MB/s")`; `Format.duration(seconds: 18_600) == "5 h 10 m"`; `Format.percent(0.234) == "23"`.
- [ ] **Step 2:** `swift test` fails to compile (types missing).
- [ ] **Step 3:** Implement. Binary units (1 GB = 2^30) for memory to match Activity Monitor; decimal (10^6) for network rates to match the design's MB/s.
- [ ] **Step 4:** `swift test` passes.
- [ ] **Step 5:** Commit.

---

### Task 3: Vitals models, source protocols and pure calculators

**Files:**
- Create: `Sources/SightglassEngine/Model/Vitals.swift`, `Model/Snapshot.swift`
- Create: `Sources/SightglassEngine/Samplers/CPU.swift`, `Memory.swift`, `Network.swift`, `GPU.swift`, `Disk.swift`, `Battery.swift`, `Thermal.swift`, `MachineInfo.swift`
- Test: `Tests/SightglassEngineTests/CPUCalculatorTests.swift`, `MemoryCalculatorTests.swift`, `NetworkCalculatorTests.swift`

**Interfaces (produced):** each sampler file holds a raw counter struct, a `…Source` protocol (`Sendable`, one synchronous `read()` that throws or returns `nil` when unavailable), a `System…Source` implementation using the recipe from the M0 findings, and a pure calculator.

```swift
public struct CoreTicks: Sendable, Equatable { public var user, system, idle, nice: UInt64 }
public enum CoreKind: String, Sendable, Codable { case performance, efficiency }
public protocol CPUSource: Sendable { func readCoreTicks() throws -> [CoreTicks]; var coreKinds: [CoreKind] { get } }
public struct CPUVitals: Sendable, Codable, Equatable {
    public var total, user, system: Reading<Double>          // fraction of all cores, 0...1
    public var cores: [CoreUsage]                            // index, kind, usage: Reading<Double>
    public var performanceAverage, efficiencyAverage: Reading<Double>
    public var loadAverage: [Double]                         // 1, 5, 15 min
}
public enum CPUCalculator { public static func vitals(previous: [CoreTicks]?, current: [CoreTicks], kinds: [CoreKind], load: [Double]) -> CPUVitals }

public struct MemoryCounters: Sendable, Equatable { pageSize, total, free, active, inactive, wired, compressed, purgeable, external, internalPages, speculative: UInt64; swapUsed, swapTotal: UInt64; pressureLevel: Int? }
public enum MemoryPressure: String, Sendable, Codable { case normal, warning, critical }
public struct MemoryVitals: Sendable, Codable, Equatable {
    public var totalBytes: UInt64
    public var usedBytes, appBytes, wiredBytes, compressedBytes, cachedBytes, freeBytes: Reading<UInt64>
    public var usedFraction: Reading<Double>
    public var pressure: Reading<MemoryPressure>
    public var swapUsedBytes, swapTotalBytes: Reading<UInt64>
    public var swapGrowthBytesPerSecond: Reading<Double>
}
public struct InterfaceCounters: Sendable, Equatable { name: String; displayName: String?; isPrimary: Bool; rxBytes, txBytes: UInt64 }
public struct NetworkVitals: Sendable, Codable, Equatable { interfaces: [InterfaceRate]; downBytesPerSecond, upBytesPerSecond: Reading<Double>; primaryName: String? }
public struct GPUVitals { utilization: Reading<Double>; memoryInUseBytes: Reading<UInt64> }
public struct DiskVitals { volumes: [VolumeSpace]; readBytesPerSecond, writeBytesPerSecond: Reading<Double> }
public struct BatteryVitals { isPresent: Bool; chargeFraction: Reading<Double>; isCharging: Reading<Bool>; timeRemainingSeconds: Reading<Double>; cycleCount: Reading<Int>; healthFraction: Reading<Double>; adapterWatts: Reading<Double>; systemPowerWatts: Reading<Double> }
public struct ThermalVitals { cpuTemperatureCelsius: Reading<Double>; sensors: [TemperatureSensor]; fans: [Fan]; pressure: Reading<ThermalPressure> }
public struct MachineInfo { model, chip, osVersion: String; memoryBytes: UInt64; performanceCores, efficiencyCores: Int; bootTime: Date }
```

- [ ] **Step 1:** Failing calculator tests. Key assertions:
  - CPU: previous ticks `nil` → `total == .unavailable(…)` and every core unavailable (Review Focus 2). Two cores, deltas (user 50, system 25, idle 25) and (0, 0, 100) → core usages `0.75` and `0.0`, `total == .measured(0.375)`, `user == .measured(0.25)`. Zero total delta on a core → that core unavailable (Review Focus 5). A core whose ticks went backwards → unavailable.
  - Memory: with the M0 formula, fixture counters produce `used = app + wired + compressed`, `cached = purgeable + external`, and `usedFraction` within 1e-9 of `used / total`; `pressureLevel: nil` → `pressure == .unavailable`; level 1/2/4 → normal/warning/critical.
  - Network: per-interface rate over `elapsedSeconds: 2`; an interface missing from the previous sample is unavailable; a backwards counter is unavailable; totals sum only measured interfaces and are unavailable when none is.
- [ ] **Step 2:** Run, see them fail.
- [ ] **Step 3:** Implement models and calculators, then the `System…Source` types from the M0 recipes. A source that M0 marked "does not work" returns `.unavailable` with the reason from `docs/capabilities.md` instead of being called.
- [ ] **Step 4:** Add one smoke test per system source: the call returns without throwing on this Mac and satisfies a sanity bound (12 cores; memory total equals `hw.memsize`; at least one interface).
- [ ] **Step 5:** `swift test` passes. Commit.

---

### Task 4: Sampler actor, tiers, history and self-measurement

**Files:**
- Create: `Sources/SightglassEngine/Engine/SamplingPlan.swift`, `Engine/Sampler.swift`, `Engine/VitalsHistory.swift`, `Samplers/SelfCost.swift`
- Test: `Tests/SightglassEngineTests/SamplerTests.swift`, `SamplingPlanTests.swift`

**Interfaces (produced):**

```swift
public struct SamplingPlan: Sendable, Equatable {
    public var vitalsInterval: Double = 1            // 0.5...5
    public var processIntervalActive: Double = 2
    public var processIntervalIdle: Double = 5
    public var slowInterval: Double = 30
    public static let `default`: SamplingPlan
    /// Which tiers are due at `now`, given when each last ran.
    public func due(now: MonotonicTime, last: TierTimes, processViewActive: Bool) -> TierSet
}
public struct Sources: Sendable { cpu, memory, network, gpu, disk, battery, thermal, processes, selfCost … ; public static func system() -> Sources }
public struct Snapshot: Sendable, Codable {
    public var sequence: UInt64; public var timestamp: Date; public var uptime: MonotonicTime
    public var machine: MachineInfo
    public var cpu: CPUVitals; public var memory: MemoryVitals; public var network: NetworkVitals
    public var gpu: GPUVitals; public var disk: DiskVitals; public var battery: BatteryVitals; public var thermal: ThermalVitals
    public var attribution: Attribution?            // nil until the first process tier completes two sweeps
    public var selfCost: SelfCost                   // cpuFractionOfOneCore, footprintBytes, energyWatts
}
public actor Sampler {
    public init(sources: Sources = .system(), clock: any EngineClock = SystemClock(), plan: SamplingPlan = .default)
    public func start(); public func stop()
    public func snapshots() -> AsyncStream<Snapshot>           // newest-only buffering
    public func sampleOnce() -> Snapshot                        // used by tests and the CLI
    public func setProcessViewActive(_ active: Bool)
    public func history() -> VitalsHistory                      // ring buffers, 300 points per series
}
```

- [ ] **Step 1:** Failing tests with stub sources and a manual clock:
  - First `sampleOnce()` → `cpu.total` unavailable, `network.downBytesPerSecond` unavailable (Review Focus 2). Second call 1 s later with stub ticks → measured value equal to the hand-computed fraction.
  - Elapsed time comes from the clock: stub counters advance by 2 000 bytes, clock advances 2 s, nominal interval is 1 s → rate is `1 000`, not `2 000`.
  - A clock gap of 60 s with a 1 s plan → rates are unavailable for that tick and measured again on the next (Review Focus 4).
  - `SamplingPlan.due`: at t = 0 all tiers are due; at t = 1 s only vitals; the process tier is due at 2 s when active and at 5 s when idle; the slow tier at 30 s.
  - `history()` keeps at most 300 points and the newest value equals the latest snapshot's.
  - `snapshots()` delivers increasing `sequence` numbers and drops old ones when the consumer is slow.
- [ ] **Step 2:** Run, see them fail.
- [ ] **Step 3:** Implement. One `Task` owned by the actor sleeps on `ContinuousClock` with 10% tolerance until the next deadline. Each tick reads only the tiers that are due and publishes one snapshot. Self cost comes from the process source reading its own pid.
- [ ] **Step 4:** `swift test` passes. Commit and push (milestone a).

---

### Task 5: Process source

**Files:**
- Create: `Sources/SightglassEngine/Samplers/Processes.swift`
- Test: `Tests/SightglassEngineTests/ProcessSourceTests.swift`

**Interfaces (produced):**

```swift
public struct ProcessCounters: Sendable, Equatable {
    public var pid, parentPid: Int32; public var responsiblePid: Int32?
    public var uid: UInt32; public var startTime: UInt64            // identity = (pid, startTime)
    public var name: String; public var executablePath: String?; public var arguments: [String]?; public var workingDirectory: String?
    public var cpuTimeNanoseconds, footprintBytes, diskBytesRead, diskBytesWritten, energyNanojoules, wakeups: UInt64
    public var threadCount: Int?
}
public struct ProcessSweep: Sendable { public var processes: [ProcessCounters]; public var totalCount: Int; public var unreadableCount: Int }
public protocol ProcessSource: Sendable { func sweep() -> ProcessSweep }
public final class SystemProcessSource: ProcessSource   // caches static identity per (pid, startTime)
```

- [ ] **Step 1:** Failing tests against the live system: the sweep contains our own pid with a non-empty name, `cpuTimeNanoseconds > 0` and `footprintBytes > 1_000_000`; `totalCount >= processes.count + unreadableCount`; a child process started by the test (`/bin/sleep 5`) appears with `parentPid == getpid()`, the right executable path and the test's working directory; a pid that does not exist is absent and the sweep does not throw (Review Focus 3).
- [ ] **Step 2:** Run, see them fail.
- [ ] **Step 3:** Implement from the M0 recipe (process list, `proc_pid_rusage`, bsdinfo, path, arguments, working directory, responsible pid). Static identity is cached and refreshed only for new `(pid, startTime)` pairs.
- [ ] **Step 4:** Pass. Commit.

---

### Task 6: Attribution

**Files:**
- Create: `Sources/SightglassEngine/Attribution/OwnerClassifier.swift`, `OwnerAggregator.swift`, `WorktreeResolver.swift`, `TopN.swift`, `StableRanking.swift`, `Model/Owners.swift`
- Test: `Tests/SightglassEngineTests/OwnerClassifierTests.swift`, `OwnerAggregatorTests.swift`, `WorktreeResolverTests.swift`, `TopNTests.swift`, `StableRankingTests.swift`

**Interfaces (produced):**

```swift
public enum OwnerKind: String, Sendable, Codable, CaseIterable { case containerRuntime, modelServer, agentSession, app, system }
public struct OwnerID: Sendable, Hashable, Codable { public var kind: OwnerKind; public var key: String }
public struct Owner: Sendable, Hashable, Codable { public var id: OwnerID; public var name: String; public var bundlePath: String? }
public struct OwnerClassifier: Sendable {
    public init(bundleNames: any BundleNameResolving = SystemBundleNames())
    /// Exactly one owner per process.
    public func classify(_ processes: [ProcessCounters]) -> [Int32: Owner]
}
public struct OwnerUsage: Sendable, Codable, Identifiable {
    public var owner: Owner; public var processCount: Int; public var sessionCount: Int
    public var cpu: Reading<Double>                 // share of ONE core
    public var memoryBytes: UInt64
    public var energyWatts, diskReadBytesPerSecond, diskWriteBytesPerSecond, wakeupsPerSecond: Reading<Double>
    public var networkBytesPerSecond: Reading<Double>
    public var threadCount: Int; public var topProcessName: String
}
public struct WorktreeUsage: Sendable, Codable, Identifiable { public var path, repository, branch: String?; cpu, memoryBytes, processCount … }   // path == nil is "Not in a worktree"
public struct Attribution: Sendable, Codable {
    public var owners: [OwnerUsage]; public var worktrees: [WorktreeUsage]
    public var totalProcessCount, unreadableProcessCount: Int
    public var attributedCPUFraction: Reading<Double>     // coverage statement
    public var elapsedSeconds: Double
}
public struct OwnerAggregator: Sendable {
    public mutating func aggregate(sweep: ProcessSweep, at time: MonotonicTime, systemCPU: Reading<Double>, coreCount: Int) -> Attribution?
}
public struct WorktreeResolver: Sendable { public init(files: any FileProbing = SystemFileProbe()); public mutating func worktree(for directory: String) -> WorktreeRef? }
public enum TopN { public static func top(_ owners: [OwnerUsage], count: Int) -> (top: [OwnerUsage], other: OwnerUsage?) }
public struct StableRanking<Key: Hashable & Sendable>: Sendable { public init(patience: Int = 3); public mutating func order(_ ranked: [Key]) -> [Key] }
```

- [ ] **Step 1:** Failing tests. Key assertions:
  - Classifier, one owner each: a Docker Desktop helper → `containerRuntime`; `ollama serve` started from a terminal → `modelServer` named "Ollama"; `claude` under `zsh` under Terminal → `agentSession` "Claude Code", and its `node` and `git` children get the same owner, not Terminal; a browser renderer whose responsible pid is the browser → `app` with the browser's name; `ollama` started by an agent → `modelServer` (precedence); an unbundled daemon → `system`. `classify` returns an entry for every input pid.
  - Aggregator: two sweeps 2 s apart where a process burns 1 s of CPU time → that owner's `cpu == .measured(0.5)`; first sweep returns `nil`; a pid reused with a different `startTime` and a smaller cumulative counter does not produce a negative or huge value (Review Focus 1); a process that started inside the interval counts its whole CPU time; owners' memory sums to the sum of the processes' footprints; the sum of owners' CPU equals the sum over processes (nothing counted twice).
  - Worktree resolver with a fake file probe: a directory inside a repository resolves to its root, repository name and branch from `HEAD`; a linked worktree (`.git` is a file with `gitdir:`) resolves to its own root and the main repository's name; `/` and a non-repository directory resolve to `nil`; lookups are cached (the probe is not called twice for the same directory).
  - `TopN.top(count: 3)` over five owners returns three plus an "other" whose CPU and memory are the sums of the rest; with three or fewer owners `other == nil`.
  - `StableRanking(patience: 3)`: a swap seen for two samples keeps the old order, the third applies it; new keys are appended in rank order; removed keys disappear at once.
- [ ] **Step 2:** Run, see them fail.
- [ ] **Step 3:** Implement. Recognition patterns for runtimes, model servers and agents come from the M0 findings and live in one table at the top of `OwnerClassifier.swift`.
- [ ] **Step 4:** Wire the process tier into `Sampler` (`Snapshot.attribution`). Pass. Commit and push (milestone b).

---

### Task 7: Listening ports

**Files:**
- Create: `Sources/SightglassEngine/Samplers/Ports.swift`
- Test: `Tests/SightglassEngineTests/PortScannerTests.swift`

**Interfaces (produced):** `public struct ListeningPort: Sendable, Codable, Hashable { port: UInt16; proto: String ("tcp"/"udp"); address: String; pid: Int32; processName: String; owner: Owner? }`, `public protocol PortSource: Sendable { func listeningPorts() -> [ListeningPort] }`, `SystemPortSource`.

- [ ] **Step 1:** Failing test: the test opens a TCP listener on `127.0.0.1` port 0, reads the assigned port, and `SystemPortSource().listeningPorts()` contains that port with `pid == getpid()` and `proto == "tcp"`; after closing the socket a second scan does not contain it.
- [ ] **Step 2 to 4:** Fail, implement from the M0 recipe, pass. Commit.

---

### Task 8: Command-line tool

**Files:**
- Create: `Sources/sightglass/main.swift`, `Arguments.swift`, `Commands.swift`, `TextTable.swift`
- Modify: `Package.swift` (executable target `sightglass`)
- Test: `Tests/SightglassEngineTests/CLIFormattingTests.swift` (table and argument parsing live in a small `SightglassCLIKit` target so they can be tested)

**Behaviour:**
- `sightglass vitals [--json] [--interval <seconds>]`: two samples `interval` apart (default 1), prints CPU, memory, GPU, network, disk, battery, thermal and the tool's own cost.
- `sightglass top [--json] [--count <n>] [--by cpu|memory|energy] [--worktrees]`: two process sweeps `interval` apart (default 2), one row per owner, a coverage line at the end.
- `sightglass ports [--json]`: listening ports with owner.
- `--help`, `--version`. Unknown command or flag → usage on stderr and exit code 64.
- Unavailable readings print `—` in text and `{"state":"unavailable","reason":…}` in JSON; estimated values are prefixed `≈`.
- PRD 7.9 says the tool reads from the running app. Until the local socket exists the tool samples by itself; this is recorded in the Decisions log and the socket is a follow-up task.

- [ ] **Step 1:** Failing tests: `Arguments.parse(["top", "--json", "--count", "5"])` yields command `.top`, `json == true`, `count == 5`; `["bogus"]` throws a usage error; `TextTable` right-aligns numeric columns and pads to the widest cell; a `Reading.unavailable` cell renders `—`.
- [ ] **Step 2 to 4:** Fail, implement, pass.
- [ ] **Step 5:** Run all three commands on this Mac, with and without `--json`; pipe JSON through `python3 -m json.tool` to prove it parses. Commit and push (milestone c).

---

### Task 9: Design tokens and shared components

**Files:**
- Create: `Sources/SightglassApp/Design/Tokens.swift`, `Components/Sparkline.swift`, `ReadingText.swift`, `Card.swift`, `Bar.swift`, `Chip.swift`, `Glyph.swift`, `OwnerRow.swift`
- Modify: `Package.swift` (executable target `SightglassApp`)

**Decisions:**
- `Tokens.swift` mirrors `meridian.css` one to one: every `--name` becomes a dynamic colour with the dark and light values from the file; radii `xs 6, sm 9, md 14, lg 20, xl 26`; type sizes `h1 26/700, h2 17/650→semibold, h3 13/600, cap 11/600 uppercase +0.045em, sm 11.5, big 30/650, mid 20/650, mono 12`; motion `ease = cubic-bezier(.3,.7,.3,1)`, bar width 0.9 s, value cross-fade 0.18 s, hover 0.2 s, pulse 1.8 s.
- `Sparkline` draws with `Canvas`: area at 15 to 18% opacity under a 1.6 pt line with round joins, in the series colour; it takes `[Double?]` and breaks the line at `nil` (unavailable samples leave a gap, they are never drawn as zero).
- `ReadingText` renders the three states: measured in `t1`; estimated with a leading `≈` in `t2`; unavailable as `—` in `t3` with the reason as tooltip and VoiceOver value "unavailable: reason".
- The glyph (ring with a liquid line) is drawn from the SVG path in the design: circle r 8.5 in a 24 box and the wave `M4 13.5c2.7-2.2 5.3-2.2 8 0s5.3 2.2 8 0`; notice state adds the amber dot at (19, 6) r 3; paused state is a dashed ring with a pause mark.
- Animations are wrapped in one helper that returns `nil` when Reduce Motion is on.

- [ ] **Step 1:** Implement tokens and components. **Step 2:** `swift build` is clean under strict concurrency. **Step 3:** Commit.

---

### Task 10: Menu bar item and panel

**Files:**
- Create: `Sources/SightglassApp/main.swift`, `AppDelegate.swift`, `AppModel.swift`, `MenuBar/StatusItemController.swift`, `MenuBar/StatusItemView.swift`, `Panel/PanelController.swift`, `Panel/PanelView.swift`

**Decisions:**
- AppKit lifecycle (`NSApplication` + delegate), activation policy `.accessory`.
- `NSStatusItem(withLength: 188)` with a custom `NSView` that draws glyph + three fixed columns (16, 40, 40, 58 with 6 pt gaps, 8 pt padding) using 12 pt semibold monospaced-digit system font and 10 pt medium labels; values right-aligned in their columns; a longer value shortens its unit, never the column. Default values: CPU, MEM, download rate.
- Unavailable value → `—`. Attention colour only on the value that needs it (memory pressure warning or critical → warn or crit colour and the notice glyph).
- Accessibility: the button's label is one sentence, "CPU 23 percent, memory 71 percent, download 4.2 megabytes per second."
- Click toggles the panel; right-click shows Open Sightglass, Pause recording, Quit.
- Panel: borderless non-activating `NSPanel`, 420 pt wide, 24 pt corner, Liquid Glass background, anchored under the item, dismissed by clicking outside or Escape. Content follows `Main.dc.html`: header ("This Mac" + status line), 2 × 2 vitals cards (CPU, Memory, GPU, Network) with sparklines, secondary row (temperature, power, battery, free disk), "Using your Mac now" top three owners with bars, footer with the app's own cost. The Developer, AI and Internet rows appear once those areas exist; until then they are left out, not faked.
- `AppModel` is `@MainActor @Observable`; it consumes `Sampler.snapshots()` and commits once per tick. While the panel or window is visible it calls `setProcessViewActive(true)` and pulls `history()`; otherwise it only updates the status item.

- [ ] **Step 1:** Implement. **Step 2:** `swift build`. **Step 3:** Launch the executable, confirm the item appears and values change (log the rendered strings with `--debug-status`). **Step 4:** Commit.

---

### Task 11: Main window with Overview, CPU and Memory detail

**Files:**
- Create: `Sources/SightglassApp/Window/MainWindowController.swift`, `MainWindowView.swift`, `Sidebar.swift`, `OverviewView.swift`, `CPUDetailView.swift`, `MemoryDetailView.swift`, `OwnersTable.swift`

**Decisions:**
- Window 1360 × 900 default, minimum 980 × 640, full-size content view with a 228 pt glass sidebar (areas from the design; areas that do not exist yet are shown disabled with "Later", never as empty fake pages) and a "Recording / own cost" card at the bottom.
- Overview: six vitals cards (CPU, GPU, Memory, Disk, Network, Power) in an adaptive grid with min width 190; "Using your Mac now" table (Owner, CPU with bar, Memory, Energy, Disk, Network) with By owner / By worktree segmented control and the coverage line; Cores card (12 bars, performance in `cpu` colour, efficiency in `mem` colour).
- CPU detail: header stats (Total, User, System, Idle, Load 1·5·15, Processes · threads, Uptime), 150 pt stacked user/system graph, per-core cards with sparklines, "Who is using the CPU" table, "Power and heat" list with dashes and reasons for unavailable rows.
- Memory detail: composition bar (app, wired, compressed, cached, free), pressure and swap, top owners by footprint.
- Row order uses `StableRanking`.
- Every graph has an accessibility label that states the series and its current value.

- [ ] **Step 1:** Implement. **Step 2:** `swift build`. **Step 3:** Launch, open the window from the panel, confirm values change. **Step 4:** Commit and push (milestone d).

---

### Task 12: App bundle, run target, verification documents

**Files:**
- Create: `scripts/make-app.sh`, `scripts/measure-overhead.sh`, `scripts/accuracy-check.sh`, `docs/overhead.md`, `docs/accuracy.md`, `docs/screenshots/`
- Modify: `Makefile`, `README.md`

**Decisions:**
- `make-app.sh`: `swift build -c release`, assemble `build/Sightglass.app/Contents/{MacOS,Resources}`, write `Info.plist` (`CFBundleIdentifier` `io.github.lvlohammadi.sightglass`, `LSUIElement` true, `LSMinimumSystemVersion` 27.0, `CFBundleShortVersionString` from `SightglassVersion`), copy the CLI into `Contents/Helpers/`, `codesign --force -s - build/Sightglass.app`, then `codesign --verify`.
- `measure-overhead.sh <seconds>`: samples the app's CPU time and footprint from outside (`ps -o cputime,rss` and `footprint` where available) at start and end, prints average CPU as a share of one core and peak memory.
- `accuracy-check.sh`: runs `sightglass top --json --interval 5` and `top -l 2 -s 5` over the same window and prints per-app differences.
- The app accepts `--snapshot <dir>`: after live data arrives it renders the panel and window views to PNG files without needing Screen Recording permission.

- [ ] **Step 1:** Write scripts. **Step 2:** `make app`, launch, confirm it stays running for 5 minutes. **Step 3:** Record overhead and accuracy in `docs/`. **Step 4:** Clean-clone check: `git clone` into a temporary folder, `swift build`, `swift test`. **Step 5:** Commit and push (milestone e).

---

## Amendment, 2026-11-28: menu bar first

The owner changed the interface requirement after this plan was written (PRD §18 item 10). Tasks 10 and 11 are replaced by:

- **Task 10a: module items and panels.** One `NSStatusItem` per enabled module (CPU, Memory, Network, Disk, Power and heat; Developer and AI once their engines exist), each opening its own panel built on a shared `ModulePanel` frame: header (title, subtitle, pin, open in window), main figure, live graph, breakdown, "who is using it", actions, range control. Pinning turns the panel into a small floating window that stays open. CPU and Memory first, from `design/PanelCPU.dc.html` and `design/PanelMemory.dc.html`; then Network, Disk, Power from their panel designs.
- **Task 10b: combined item and overview panel**, from `design/Main.dc.html` and `design/MenuBar.dc.html`. Default on; which items show and their order are settings.
- **Task 11: main window**, secondary. Overview, CPU and Memory views; nothing in the app may require it.

## Decisions log

Appended during execution.

- 2026-11-28. `swift test` works with the command-line tools alone (Swift Testing, library version 2403). XCTest is not used.
- 2026-11-28. The tools version must be 6.4 for `.macOS(.v27)`.
- 2026-11-28. Swift Testing's macro plugin intermittently fails to resolve with the Command Line Tools; `scripts/test.sh` retries on that one error only.
- 2026-11-28. M0: 11 cores (6E + 5P); interface counters from `IFMIB_IFDATA`; temperatures, fans and live system power from a read-only SMC reader; HID only for the SSD sensor. See `docs/capabilities.md`.
- 2026-11-28. The command-line tool samples by itself (two samples over a measured window) instead of reading from the running app; the local socket is a follow-up. PRD 7.9 says it should read from the app.
- 2026-11-28. Per-owner CPU uses the Activity Monitor convention (100% = one core); the coverage line compares it with busy cores from the tick counters over the same window.
