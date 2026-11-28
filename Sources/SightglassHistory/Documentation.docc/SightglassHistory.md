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
- **Gaps** (asleep, paused, not running, stalled, clock jumped forward) are stored as gaps and never filled in.
- **Markers**: spikes, launches, thermal changes, findings, clock changes.

### Time

The axis is wall-clock time in UTC milliseconds; sample windows are measured on a monotonic clock. A time-zone change
moves nothing. A wall clock set forward leaves a gap; a wall clock set back records the next stretch a second time
(sums stay exact, nothing is overwritten or dropped) and leaves a marker. Retention is measured back from the newest
sample, so a clock set far forward cannot wipe history.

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

## Topics

### Writing

- ``HistoryStore``
- ``HistoryRecorder``
- ``HistoryWriting``
- ``VitalsSample``
- ``UsageSample``

### Reading

- ``HistoryQuerying``
- ``HistoryReader``
- ``InMemoryHistory``
