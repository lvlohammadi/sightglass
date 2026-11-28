# ``SightglassHistory``

Durable, exact history of system vitals and per-owner use, with the range queries the panels need.

## Overview

History lives in one SQLite file (`~/Library/Application Support/Sightglass/history.sqlite` by default),
written by one actor, ``HistoryStore``, and read through ``HistoryReader`` connections that never wait for it.
``InMemoryHistory`` gives the same answers from memory, so a view can take any ``HistoryQuerying``.

### What is stored

- **Integers only for sums.** Counters are stored as amounts used during each sample's window: CPU time in
  core-nanoseconds, energy in nanojoules, bytes. Gauges are stored as integer levels: bytes, millidegrees,
  parts per million. Every bucket keeps the sum, the monotonic time it covers, the sample count, the lowest
  and highest single sample, and when the highest happened. Averages are always a sum divided by covered time
  (counters) or by sample count (gauges), so they are exact at every resolution and never an average of averages.
- **Tiers that thin with age** (``TierLadder/vitals`` and ``TierLadder/owners``, from the PRD): data lives in
  the finest tier until it is older than that tier's retention, is then summed into the next tier, and is dropped
  after the last. Each width divides the next, so summing conserves every total exactly.
- **Owners.** Each interval keeps the top owners per measure, one "other" row and one total row. The total is the
  measured sum over every owner passed in, so `owners + other == total` holds exactly in every interval of every tier
  (``HistoryStore/verify()`` checks it). Owners keep their number across launches; `(kind, key)` is the identity.
- **Worktrees.** The same processes sliced by git worktree are stored as their own series (PRD 7.3), with the same
  top-N, "other" and total rule, apart from the owner series.
- **Hour values.** Exact sums per UTC clock hour for every series, owner and worktree, kept 31 days and filled during
  maintenance before roll-up trims owners out of coarse intervals. Baselines read them.
- **Gaps** (asleep, paused, not running, stalled, clock jumped forward) are stored as gaps and never filled in.
- **Markers**: spikes, launches, thermal changes, findings, clock changes.

### Time

The axis is wall-clock time in UTC milliseconds; sample windows are measured on a monotonic clock. A time-zone change
moves nothing. A wall clock set forward leaves a gap; a wall clock set back records the next stretch a second time
(sums stay exact, nothing is overwritten or dropped) and leaves a marker. Retention is measured back from the newest
stored sample, not from the wall clock at maintenance time, so a clock set back never expires anything early. A clock
set far forward and then recorded at does age older history early: a year ahead would expire it all at the next
maintenance.

### Wiring it into the app

```swift
let store = try HistoryStore()                       // or InMemoryHistory() if this throws
let recorder = HistoryRecorder(writer: store, maintenance: { await store.maintain() })
Task { await recorder.run(await sampler.snapshots()) }
let reader = try await store.makeReader()            // give this to the panels
let lastHour = DateInterval(start: .now.addingTimeInterval(-3_600), end: .now)
let cpu = try await reader.stackedOwners(.cpuTime, in: lastHour, step: 10, top: 4)
```

Readers see everything flushed so far; samples are flushed at least every five seconds of sample time.

### Signature features (DESIGN 15)

- **Normal for this Mac (15.4).** ``HistoryQuerying/baseline(_:window:asOf:timeZone:)`` gives, per local hour of day,
  the median and quartiles (Tukey's hinges) of a subject's hourly levels over the last 7 or 30 days, or
  ``BaselineStatus/notEnoughHistory(have:need:)`` below 4 (week) or 12 (month) hours at that hour of day.
  ``Baseline/compare(_:at:)`` says "2.1× its usual"; ``HistoryQuerying/sustained(_:above:minutes:in:)`` finds
  "first time above X for N minutes", judged at the stored resolution.
- **Rewind (15.2).** ``ReplayCursor`` pages through a range, each page one snapshot read, yielding every series bucket
  and the owner rankings per step in time order.
- **Receipts (15.5).** ``HistoryQuerying/receipt(_:in:)`` and ``HistoryQuerying/receiptComparison(_:in:comparedWith:)``
  sum stored integers for a set of owners or a worktree: core-time, energy, bytes read, written, sent and received,
  peak memory. Where part of the subject was folded into "other", ``ReceiptFigure/possiblyInOther`` bounds what may be
  missing.

## Topics

### Writing

- ``HistoryStore``
- ``HistoryRecorder``
- ``HistoryWriting``
- ``VitalsSample``
- ``UsageSample``

### Reading

- ``HistoryQuerying``
- ``ReplayCursor``
- ``Baseline``
- ``Receipt``
- ``HistoryReader``
- ``InMemoryHistory``
