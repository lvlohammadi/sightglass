import Foundation
import Testing
import SightglassEngine
import SightglassHistory
@testable import SightglassInsights

@Suite struct AlertTests {
    /// cpu.total at 6 cores during the given minute ranges, 1 core otherwise, every 10 seconds.
    func cpu(busy: [Range<Double>], span: Double, skip: [Range<Double>] = []) -> Synth {
        var s = Synth()
        s.series(from: epoch, seconds: Int(span * 60), every: 10) { i in
            let m = Double(i) / 60
            if skip.contains(where: { $0.contains(m) }) { return [] }
            return [Synth.counter(.cpuTotal, rate: busy.contains { $0.contains(m) } ? 6 : 1, seconds: 10)]
        }
        return s
    }

    func rule(duration: Double = 5, interval: Double = 60, quiet: QuietHours? = nil) -> AlertRule {
        AlertRule(id: "cpu", name: "CPU above 4 cores", subject: .series(.cpuTotal), threshold: 4, duration: minutes(duration),
                  quietHours: quiet, minimumInterval: minutes(interval))
    }

    @Test func quietHoursAcrossMidnight() {
        let quiet = QuietHours(from: (22, 0), to: (7, 0))
        func local(_ h: Int, _ m: Int) -> Date { epoch.addingTimeInterval(Double((h - 8) * 3_600 + m * 60)) }
        #expect(quiet.contains(local(23, 30), timeZone: utc))
        #expect(quiet.contains(local(22, 0), timeZone: utc))
        #expect(quiet.contains(local(3, 0), timeZone: utc))
        #expect(quiet.contains(local(6, 59), timeZone: utc))
        #expect(!quiet.contains(local(7, 0), timeZone: utc))
        #expect(!quiet.contains(local(21, 59), timeZone: utc))
        #expect(!QuietHours(from: (9, 0), to: (9, 0)).contains(local(9, 0), timeZone: utc), "equal ends mean never quiet")
    }

    @Test func minimumIntervalBetweenFirings() async throws {
        let h = await cpu(busy: [10..<20, 50..<60], span: 120).build()
        let range = DateInterval(start: epoch, end: at(120))
        let hourly = try await AlertEvaluator.backtest(rule(interval: 60), history: h, in: range, timeZone: utc)
        #expect(hourly.firings.map(\.time) == [at(15)])
        let tenMinutes = try await AlertEvaluator.backtest(rule(interval: 10), history: h, in: range, timeZone: utc)
        #expect(tenMinutes.firings.map(\.time) == [at(15), at(55)])
        #expect(tenMinutes.firings.first?.since == at(10))
        #expect(tenMinutes.firings.first?.level == 6)
    }

    @Test func thresholdAndDurationBoundaries() async throws {
        let h = await cpu(busy: [10..<14, 30..<35], span: 60).build()
        let range = DateInterval(start: epoch, end: at(60))
        // 4 minutes is short of 5; 5 minutes fires at the end of the fifth minute.
        #expect(try await AlertEvaluator.backtest(rule(), history: h, in: range, timeZone: utc).firings.map(\.time) == [at(35)])
        var strict = rule()
        strict.threshold = 6
        #expect(try await AlertEvaluator.backtest(strict, history: h, in: range, timeZone: utc).firings.isEmpty, "above means strictly above")
    }

    @Test func conditionMetInQuietHoursFiresWhenTheyEnd() async throws {
        // In UTC−9 the epoch is 23:00 local. Busy 23:10–23:30 (quiet) and 06:50–07:10 (quiet until 07:00).
        let zone = TimeZone(secondsFromGMT: -9 * 3_600) ?? utc
        let h = await cpu(busy: [10..<30, 470..<490], span: 500).build()
        let fired = try await AlertEvaluator.backtest(rule(quiet: QuietHours(from: (22, 0), to: (7, 0))), history: h,
                                                      in: DateInterval(start: epoch, end: at(500)), timeZone: zone)
        #expect(fired.firings.map(\.time) == [at(480)])
        #expect(fired.firings.first?.since == at(470))
    }

    @Test func sleepGapBreaksTheRun() async throws {
        var s = cpu(busy: [10..<13, 33..<36], span: 60, skip: [13..<33])
        s.gap(at(13), at(33))
        let fired = try await AlertEvaluator.backtest(rule(), history: await s.build(), in: DateInterval(start: epoch, end: at(60)), timeZone: utc)
        #expect(fired.firings.isEmpty)
    }

    @Test func clockChangeDoesNotBreakTheRun() async throws {
        var s = cpu(busy: [10..<13, 73..<76], span: 90, skip: [13..<73])
        s.gap(at(13), at(73), .clockChange)
        let fired = try await AlertEvaluator.backtest(rule(), history: await s.build(), in: DateInterval(start: epoch, end: at(90)), timeZone: utc)
        #expect(fired.firings.map(\.time) == [at(75)])
    }

    @Test func ownerRuleAndOwnerThatExits() async throws {
        var s = Synth()
        s.owners(from: epoch, seconds: 3_600) { i in
            var list: [(Owner, [OwnerMeasure: Double])] = [(finder, [.cpuTime: 0.05])]
            if i < 1_500 { list.append((spotify, [.cpuTime: 0.9])) }
            return list
        }
        let h = await s.build()
        let r = AlertRule(id: "spotify", name: "Spotify busy", subject: .owner(spotify.id, .cpuTime), threshold: 0.8, duration: minutes(10))
        let fired = try await AlertEvaluator.backtest(r, history: h, in: DateInterval(start: epoch, end: at(60)), timeZone: utc)
        #expect(fired.firings.map(\.time) == [at(10)])
        var low = r
        low.comparison = .below
        low.threshold = 0.1
        // After Spotify exits its level is unknown, so "below" never fires on its absence.
        #expect(try await AlertEvaluator.backtest(low, history: h, in: DateInterval(start: epoch, end: at(60)), timeZone: utc).firings.isEmpty)
    }

    @Test func liveFiringMatchesTheBacktest() async throws {
        // Six hours with runs placed by a seeded generator, quiet hours, a sleep and a clock change.
        var rng = SplitMix64(seed: 42)
        var busy: [Range<Double>] = []
        var m = 5.0
        while m < 340 {
            let length = Double(Int.random(in: 2...25, using: &rng))
            busy.append(m..<(m + length))
            m += length + Double(Int.random(in: 1...30, using: &rng))
        }
        var s = cpu(busy: busy, span: 360, skip: [100..<130, 200..<230])
        s.gap(at(100), at(130), .sleep)
        s.gap(at(200), at(230), .clockChange)
        let h = await s.build()
        let r = rule(duration: 5, interval: 15, quiet: QuietHours(from: (10, 0), to: (11, 0)))
        let backtest = try await AlertEvaluator.backtest(r, history: h, in: DateInterval(start: epoch, end: at(360)), timeZone: utc)
        var machine = AlertMachine()
        var live: [AlertFiring] = []
        var now = epoch.addingTimeInterval(r.duration + 120 + 30)
        while now <= at(360).addingTimeInterval(AlertEvaluator.settle + 30) {
            live += try await AlertEvaluator.evaluate(r, history: h, at: now, machine: &machine, timeZone: utc)
            now = now.addingTimeInterval(300)
        }
        #expect(backtest.firings.count >= 4)
        #expect(live == backtest.firings)
        #expect(backtest.firings.allSatisfy { !(r.quietHours?.contains($0.time, timeZone: utc) ?? false) })
        let times = backtest.firings.map(\.time)
        #expect(zip(times, times.dropFirst()).allSatisfy { $1.timeIntervalSince($0) >= r.minimumInterval })
    }

    @Test func trafficRulesReadAsRates() async throws {
        // 2.4 MB/s down for ten minutes: the level is a rate and is shown as one.
        var s = Synth()
        s.series(from: epoch, seconds: 1_200, every: 10) { _ in [Synth.counter(.networkIn, rate: 2_400_000, seconds: 10)] }
        let r = AlertRule(id: "down", name: "Download above 1 MB/s", subject: .series(.networkIn), threshold: 1_000_000, duration: minutes(5))
        let fired = try await AlertEvaluator.backtest(r, history: await s.build(), in: DateInterval(start: epoch, end: at(20)), timeZone: utc)
        let facts = try #require(fired.firings.first?.facts)
        #expect(facts.first?.unit == .transferRate)
        #expect(facts.first?.text == "2.4 MB/s")
        #expect(AlertEvaluator.unit(.owner(spotify.id, .diskWrite)) == .transferRate)
        #expect(AlertEvaluator.unit(.series(.memoryUsed)) == .bytes)
    }

    @Test func disabledRuleReadsNothing() async throws {
        var off = rule()
        off.enabled = false
        var machine = AlertMachine()
        let h = await cpu(busy: [0..<60], span: 60).build()
        #expect(try await AlertEvaluator.evaluate(off, history: h, at: at(60), machine: &machine, timeZone: utc).isEmpty)
        #expect(machine.consumedThrough == nil)
    }
}
