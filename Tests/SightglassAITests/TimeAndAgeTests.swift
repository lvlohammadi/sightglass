import Foundation
import SightglassEngine
import Testing
@testable import SightglassAI

@Suite("Time parsing")
struct TimeParsingTests {
    @Test("ISO 8601 with any fraction length and any offset")
    func parsesVariants() throws {
        let a = try #require(AITime.parseISO8601("2026-11-17T20:10:00.969579+00:00"))
        #expect(abs(a.timeIntervalSince1970 - (utc("2026-11-17T20:10:00Z").timeIntervalSince1970 + 0.969579)) < 1e-6)
        let b = try #require(AITime.parseISO8601("2024-06-04T14:38:31.83753-07:00"))
        #expect(abs(b.timeIntervalSince1970 - (utc("2024-06-04T21:38:31Z").timeIntervalSince1970 + 0.83753)) < 1e-6)
        let c = try #require(AITime.parseISO8601("2026-11-29T10:05:00.123456789+03:30"))
        #expect(abs(c.timeIntervalSince1970 - (utc("2026-11-29T06:35:00Z").timeIntervalSince1970 + 0.123456789)) < 1e-6)
        #expect(AITime.parseISO8601("2026-11-29T06:35:16.984Z") == utc("2026-11-29T06:35:16Z").addingTimeInterval(0.984))
        #expect(AITime.parseISO8601("2026-11-29T06:35:16+0330") == utc("2026-11-29T03:05:16Z"))
    }

    @Test("Malformed times are rejected, not guessed")
    func rejectsMalformed() {
        for bad in ["", "not a date", "2026-13-01T00:00:00Z", "2026-11-29", "2026-11-29T25:00:00Z", "2026-11-29T06:35:16.984Zjunk",
                    "2026-11-29T06:35:16+3"] {
            #expect(AITime.parseISO8601(bad) == nil, "\(bad)")
        }
    }

    @Test("Durations round down so a countdown never overstates")
    func durations() {
        #expect(AITime.duration(59.9) == "59 s")
        #expect(AITime.duration(3599) == "59 m")
        #expect(AITime.duration(8040) == "2 h 14 m")
        #expect(AITime.duration(3 * 86_400 + 4 * 3600 + 59) == "3 d 4 h")
        #expect(AITime.duration(-5) == "0 s")
    }
}

@Suite("Age and staleness")
struct AgedTests {
    let now = utc("2026-11-29T12:00:00Z")

    @Test("A fresh figure is current")
    func fresh() {
        let a = Aged.judge(Reading<Double>.measured(0.4), asOf: now.addingTimeInterval(-60), now: now, maxAge: 900)
        #expect(a.current == .measured(0.4))
        #expect(a.ageSeconds == 60)
        #expect(!a.isStale)
        #expect(a.lastKnown == nil)
    }

    @Test("An old figure is stale since it was written; the number moves to lastKnown")
    func stale() {
        let written = now.addingTimeInterval(-3600)
        let a = Aged.judge(Reading<Double>.measured(0.4), asOf: written, now: now, maxAge: 900)
        #expect(a.current.value == nil)
        #expect(a.staleSince == written)
        #expect(a.lastKnown == .measured(0.4))
        #expect(a.current.reason?.hasPrefix("Stale since") == true)
    }

    @Test("A figure for a window that has ended is not kept at all")
    func windowEnded() {
        let a = Aged.judge(Reading<Double>.measured(0.9), asOf: now.addingTimeInterval(-60), now: now, maxAge: 900,
                           validUntil: now.addingTimeInterval(-1))
        #expect(a.current.value == nil)
        #expect(a.lastKnown == nil)
        #expect(a.isStale)
    }

    @Test("A figure with no timestamp cannot be current")
    func noTimestamp() {
        let a = Aged.judge(Reading<Double>.measured(0.1), asOf: nil, now: now, maxAge: 900)
        #expect(a.current.value == nil)
        #expect(a.lastKnown == .measured(0.1))
    }

    @Test("A failed read keeps the old value only as lastKnown, stale since the last good read")
    func failedRead() {
        let good = Aged.judge(Reading<Double>.measured(0.3), asOf: now.addingTimeInterval(-30), now: now, maxAge: 900)
        let later = now.addingTimeInterval(120)
        let failed = good.failed("the file could not be read", now: later)
        #expect(failed.current.value == nil)
        #expect(failed.lastKnown == .measured(0.3))
        #expect(failed.staleSince == now.addingTimeInterval(-30))
        #expect(failed.ageSeconds == 150)
        // Failing again does not move "stale since" forward.
        #expect(failed.failed("again", now: later.addingTimeInterval(60)).staleSince == failed.staleSince)
    }

    @Test("Unavailable stays unavailable and is never zero")
    func unavailable() {
        let a = Aged.judge(Reading<Double>.unavailable("no data"), asOf: now, now: now, maxAge: 900)
        #expect(a.current == .unavailable("no data"))
        #expect(a.lastKnown == nil)
    }
}

@Suite("Windows and resets")
struct WindowArithmeticTests {
    @Test("Countdown is measured while the reset is ahead and unavailable after it")
    func countdown() {
        let reset = utc("2026-11-29T00:10:00Z")
        #expect(LimitArithmetic.countdown(to: reset, now: utc("2026-11-28T23:50:00Z")) == .measured(1200))
        #expect(LimitArithmetic.countdown(to: reset, now: reset).value == nil)
        #expect(LimitArithmetic.countdown(to: reset, now: utc("2026-11-29T01:00:00Z")).value == nil)
        #expect(LimitArithmetic.countdown(to: nil, now: reset).value == nil)
    }

    @Test("A countdown across midnight is the same in every time zone")
    func countdownIgnoresZone() {
        // 23:50 to 00:10 in Tehran (+03:30) is 20:20 to 20:40 in UTC: the countdown is absolute.
        let now = utc("2026-11-28T20:20:00Z"), reset = utc("2026-11-28T20:40:00Z")
        let c = LimitArithmetic.countdown(to: reset, now: now)
        #expect(c == .measured(1200))
        for id in ["Asia/Tehran", "UTC", "America/Los_Angeles", "Pacific/Kiritimati"] {
            _ = zone(id)
            #expect(LimitArithmetic.countdown(to: reset, now: now) == c)
        }
    }

    @Test("Today starts at local midnight of the injected zone")
    func todayPerZone() {
        let now = utc("2026-11-28T21:00:00Z")              // 00:30 on the 29th in Tehran
        #expect(LimitArithmetic.startOfDay(now, timeZone: zone("Asia/Tehran")) == utc("2026-11-28T20:30:00Z"))
        #expect(LimitArithmetic.startOfDay(now, timeZone: zone("UTC")) == utc("2026-11-28T00:00:00Z"))
        #expect(LimitArithmetic.startOfDay(now, timeZone: zone("America/Los_Angeles")) == utc("2026-11-28T08:00:00Z"))
    }

    @Test("On the day the clocks go back, 22:59 local is 23 h 59 m after midnight")
    func daylightSaving() {
        // New York fell back on 2026-11-01 at 02:00 local.
        let tz = zone("America/New_York")
        let now = utc("2026-11-02T03:59:00Z")              // 22:59 on Nov 1, local
        let start = LimitArithmetic.startOfDay(now, timeZone: tz)
        #expect(start == utc("2026-11-01T04:00:00Z"))      // midnight EDT
        #expect(now.timeIntervalSince(start) == 23 * 3600 + 59 * 60)
    }

    @Test("Moving the Mac to another zone moves today, not the 5-hour block")
    func zoneChange() {
        let times = [utc("2026-11-28T19:00:00Z"), utc("2026-11-28T21:30:00Z")]
        let now = utc("2026-11-28T22:00:00Z")
        let blockA = LimitArithmetic.window(.currentBlock, now: now, timeZone: zone("Asia/Tehran"), entryTimes: times)
        let blockB = LimitArithmetic.window(.currentBlock, now: now, timeZone: zone("America/Los_Angeles"), entryTimes: times)
        #expect(blockA == blockB)
        #expect(blockA?.start == utc("2026-11-28T19:00:00Z"))
        let todayA = LimitArithmetic.window(.today, now: now, timeZone: zone("Asia/Tehran"), entryTimes: times)
        let todayB = LimitArithmetic.window(.today, now: now, timeZone: zone("America/Los_Angeles"), entryTimes: times)
        #expect(todayA?.start != todayB?.start)
    }

    @Test("Blocks: a new block starts at the first message after the previous block ends")
    func blocks() {
        let t = ["2026-11-28T08:00:00Z", "2026-11-28T12:59:00Z", "2026-11-28T13:00:00Z", "2026-11-28T14:00:00Z"].map(utc)
        #expect(LimitArithmetic.currentBlockStart(times: t, now: utc("2026-11-28T14:30:00Z")) == utc("2026-11-28T13:00:00Z"))
        // Five hours after the last block started and nothing since: no open block.
        #expect(LimitArithmetic.currentBlockStart(times: t, now: utc("2026-11-28T18:00:00Z")) == nil)
        #expect(LimitArithmetic.currentBlockStart(times: [], now: utc("2026-11-28T18:00:00Z")) == nil)
        // Entries after now are ignored (a clock set back).
        #expect(LimitArithmetic.currentBlockStart(times: [utc("2026-11-29T00:00:00Z")], now: utc("2026-11-28T18:00:00Z")) == nil)
    }

    @Test("A block that spans midnight keeps its start")
    func blockAcrossMidnight() {
        let t = ["2026-11-28T22:30:00Z", "2026-11-29T01:00:00Z"].map(utc)
        #expect(LimitArithmetic.currentBlockStart(times: t, now: utc("2026-11-29T02:00:00Z")) == utc("2026-11-28T22:30:00Z"))
    }
}
