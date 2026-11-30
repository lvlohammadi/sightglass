# SightglassInsights

Findings, alert rules, "why" cause chains, "normal for this Mac" marks and battery impact
(PRD 7.4, 7.8, 18.15; DESIGN 15.3, 15.4, 15.7), as fixed rules over recorded history. It reads
history only through `HistoryQuerying`, samples nothing, holds no timer, and reads nothing when
nothing is asked of it.

```swift
let engine = InsightsEngine(history: reader)                 // any HistoryQuerying
let report = try await engine.evaluate(.allFindings, at: Date())
var ledger = FindingLedger()                                 // persist it; Codable
let findings = ledger.apply(report.findings, at: report.evaluatedAt)
ledger.dismiss(id, at: Date())

let chain = try await Why.chain(.hot, context: RuleContext(history: reader, now: Date()))
var machine = AlertMachine()                                 // persist per rule
let fired = try await AlertEvaluator.evaluate(rule, history: reader, at: Date(), machine: &machine)
let week = try await AlertEvaluator.backtest(rule, history: reader, in: lastSevenDays)
```

## Rules

Defaults live in `InsightThresholds`; every rule looks back `lookback` (1 h) unless stated.
A stretch ("run") is contiguous one-minute steps, each at least half covered by samples; the
last step is cut at the evaluation time, so a bucket still filling never claims time that has
not passed. A
recorded gap of a minute or more (sleep, pause, not running, stall) ends a run; a wall-clock
change does not, and run lengths are sums of recorded step widths, so a clock jump never
stretches them. One missing step with no recorded gap is jitter.

| Rule | Fires when | Names | Severity |
|---|---|---|---|
| `sustained-cpu` | one owner above 80% of a core in every minute for ≥ 10 min | owner, average, busiest minute, share of busy CPU (≈) | warning |
| `memory-pressure` | pressure ≥ warning in a minute; pauses under 5 min join one episode | onset (only after a recorded calm minute), launches of owners holding ≥ 512 MB at onset and the largest owner growth ≥ 512 MB in the 10 min before. "Before", never "because". | warning; critical at level 2 |
| `swap-growth` | swap rose ≥ 1 GiB from a low minute to a later high one | from, to, rate | warning |
| `leak-suspect` | an owner's footprint over 2 h (5-min steps, ≥ 6): growth ≥ 512 MB, R² ≥ 0.8, ≥ 80% of steps not shrinking | the trend is an estimate | warning, estimate |
| `thermal-throttling` | thermal state ≥ serious in a minute; pauses under 5 min join one episode | duration, hottest CPU, top 3 owners by energy | warning; critical at critical |
| `battery-drain` | charge never rose by more than 0.5 point and fell ≥ 5 points over ≥ 10 min | rate, system power, owners by energy and share of system power (≈) | info; warning from −20%/h |
| `disk-filling` | free space over 6 h (1-min steps, at least 3 h recorded): loss ≥ 2 GB, R² ≥ 0.7, full within 30 days | projected date and time left (≈) | critical ≤ 1 day, warning ≤ 7 days, else info |
| `network-dominance` | per-owner traffic ≥ 100 MB and one owner ≥ 70% of it | owner, bytes, share | info |
| `idle-cost` | a container runtime or model server holding ≥ 512 MB in every 5-min step of the last 30 min with ≤ 1% of a core; or a worktree, dependency folder or model (sized by its module, `DiskHolding`; the app passes the latest developer and Packages sizes, `sightglass insights --folder <path>` measures them) holding ≥ 1 GB with no activity | memory or disk held, CPU (an upper bound when the owner was never kept by name) | info |
| `connectivity-drops` | stretches of ≥ 30 s with no connection | count, total time, longest | info; warning from 3 drops |
| `poor-internet` | ≥ 10 min of 1-min steps where loss to the user's public target is ≥ 5% or its round trip ≥ 150 ms (recorded probe rounds) | loss, how long, highest round trip | info; warning from 20% loss |

A rule whose data is missing produces a `RuleNote`, so silence is never "all clear".

### Where the series come from

`disk-filling`, the disk "why", `connectivity-drops` and the fans in the hot "why" read
`disk.available`, `network.connected` and `thermal.fan`, which `SnapshotBridge` records with the
vitals. `network-dominance` reads per-owner `networkIn`/`networkOut`, which the app records from
the network module's per-app traffic (`NetworkHistoryRecorder`, your own processes only; other
users' traffic needs elevated access). `poor-internet` reads `quality.loss` and `quality.internet`,
recorded by the app's quality recorder only when the user has set a public target. Where a series
has no samples in the window, the rule returns a note, so silence is never "all clear".

## Findings across evaluations

`Finding.id` is `rule|entity|episode start`. `FindingLedger.apply` treats a finding of the same
rule and entity whose episode touches a kept one (within 3 min) as the same episode: it keeps the
first identity, stays open while the condition holds, resolves when it ends (or when it is no
longer produced), and stays dismissed once dismissed. A later episode is a new finding.

## Why

Links read effect first, each caused by the next, every one a measured fact with its time:
hot = fans → CPU temperature → busiest CPU owner; slow = memory pressure → swap → largest
memory owner, else saturated CPU → busiest owner, else throttling → busiest owner; battery =
drain rate → system power → largest energy owner; disk = free space lost → bytes written →
largest writer. A chain stops with `notEnoughData` (under half the window recorded, or a series
missing), `noProblem` (the symptom is absent) or `notSupported` (no owner holds 25% of the
resource, 15% of system power for the battery).

## Normal for this Mac

`NormalForThisMac.report` compares a value (given, or the last 15 min average) with the history
module's 7-day hourly baseline: "2.1× its usual memory" when at least 1.5× the median and above
the band, only with at least 4 past hours at that hour of day. "First time above X for N
minutes" needs 7 days of recorded history; with less, it says what is missing instead.

## Battery impact

Each owner's share of measured system power × the remaining battery time (macOS's estimate when
the caller has it, else the charge trend over 30 min), always marked ≈, and absent when system
power is unavailable or the Mac is not draining. Owner power is CPU energy only, so shares add
up to less than one.

## Alerts

`AlertRule`: a series or one owner's measure, above or below a threshold, for a duration, with
quiet hours (may cross midnight; a condition met in quiet hours fires when they end if it still
holds) and a minimum interval. Judged on one-minute steps; at most one firing per run.
`AlertMachine` consumes steps in time order, so live evaluation and `backtest` run the same code
and give the same firings for the same stored buckets. Owner history older than 24 h is kept at
5 minutes, so a backtest judges those days on 5-minute steps (`coarseSteps` counts them).
