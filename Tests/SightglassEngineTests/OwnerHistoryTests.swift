import Foundation
import Testing
@testable import SightglassEngine

@Suite struct OwnerHistoryTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func owner(_ name: String) -> Owner { Owner(id: OwnerID(kind: .app, key: name), name: name) }

    func attribution(_ cpus: [(String, Double)], remainder: Double? = nil) -> Attribution {
        let owners = cpus.map { name, cpu -> OwnerUsage in
            var u = OwnerUsage.empty(owner: owner(name))
            u.cpu = .measured(cpu); u.memoryBytes = UInt64(cpu * 1e9); u.energyWatts = .measured(cpu * 2)
            return u
        }.sorted { ($0.cpu.value ?? 0) > ($1.cpu.value ?? 0) }
        return Attribution(owners: owners, worktrees: [], totalProcessCount: owners.count, unreadableProcessCount: 0, threadCount: 0,
                           attributedCPUFraction: .measured(1), elapsedSeconds: 5,
                           remainder: remainder.map { Remainder(cpu: .estimated($0), memoryBytes: .unavailable(""), energyWatts: .unavailable("")) })
    }

    @Test func bucketsAverageTheSweepsInThem() throws {
        var h = OwnerHistory()
        h.record(attribution([("A", 1.0)]), at: t0)
        h.record(attribution([("A", 3.0)]), at: t0.addingTimeInterval(5))
        let w = h.window(.cpu, length: 60, end: t0.addingTimeInterval(60), buckets: 6)
        #expect(w.total[0] == 2.0)
        #expect(w.layers.first?.values[0] == 2.0)
        #expect(w.minimum[0] == 1.0)
        #expect(w.maximum[0] == 3.0)
    }

    @Test func gapsStayGaps() {
        var h = OwnerHistory()
        h.record(attribution([("A", 1)]), at: t0)
        // The Mac slept for 40 s: nothing recorded.
        h.record(attribution([("A", 1)]), at: t0.addingTimeInterval(50))
        let w = h.window(.cpu, length: 60, end: t0.addingTimeInterval(60), buckets: 6)
        #expect(w.total[0] != nil)
        #expect(w.total[1] == nil && w.total[2] == nil && w.total[3] == nil && w.total[4] == nil)
        #expect(w.layers[0].values[2] == nil)
        #expect(w.other[2] == nil)
    }

    @Test func topOwnersAreLayersAndTheRestIsOther() throws {
        var h = OwnerHistory()
        for i in 0..<12 {
            h.record(attribution([("A", 4), ("B", 3), ("C", 2), ("D", 1), ("E", 0.5), ("F", 0.25)], remainder: 1.5),
                     at: t0.addingTimeInterval(Double(i) * 5))
        }
        let w = h.window(.cpu, length: 60, end: t0.addingTimeInterval(60), buckets: 12)
        #expect(w.layers.map(\.owner.name) == ["A", "B", "C", "D"])
        // Layers plus other equal the total in every bucket with data.
        for i in 0..<w.buckets {
            let layers = w.layers.reduce(0) { $0 + ($1.values[i] ?? 0) }
            #expect(abs(layers + (w.other[i] ?? 0) - (w.total[i] ?? 0)) < 1e-9)
        }
        #expect(abs(try #require(w.other[0]) - (0.5 + 0.25 + 1.5)) < 1e-9)
        #expect(w.layers[0].average == 4)
    }

    @Test func rankingAtAMomentFollowsThatMoment() {
        var h = OwnerHistory()
        h.record(attribution([("A", 3), ("B", 1)]), at: t0)
        h.record(attribution([("A", 0.5), ("B", 2)]), at: t0.addingTimeInterval(30))
        let w = h.window(.cpu, length: 60, end: t0.addingTimeInterval(60), buckets: 6)
        #expect(w.ranking(at: 0).first?.owner.name == "A")
        #expect(w.ranking(at: w.bucket(at: t0.addingTimeInterval(31))).first?.owner.name == "B")
        #expect(w.layers.first { $0.owner.name == "B" }?.peakBucket == 3)
    }

    /// A window with no step, or a time far outside it, still names a bucket of the window.
    @Test func bucketAtATimeIsAlwaysInsideTheWindow() {
        let empty = HistoryWindow(start: t0, step: 0, buckets: 0, total: [], minimum: [], maximum: [], layers: [], other: [])
        #expect(empty.bucket(at: t0) == 0)
        #expect(empty.bucket(at: t0.addingTimeInterval(30)) == 0)
        let tiny = HistoryWindow(start: t0, step: 1e-300, buckets: 6, total: [], minimum: [], maximum: [], layers: [], other: [])
        #expect(tiny.bucket(at: t0.addingTimeInterval(60)) == 5)
        #expect(tiny.bucket(at: t0.addingTimeInterval(-60)) == 0)
        let window = HistoryWindow(start: t0, step: 10, buckets: 6, total: [], minimum: [], maximum: [], layers: [], other: [])
        #expect(window.bucket(at: t0.addingTimeInterval(31)) == 3)
        #expect(window.bucket(at: t0.addingTimeInterval(600)) == 5)
        #expect(window.bucket(at: t0.addingTimeInterval(-1)) == 0)
    }

    @Test func aClockSetBackStartsAFreshHistory() {
        var h = OwnerHistory()
        h.record(attribution([("A", 1)]), at: t0)
        h.record(attribution([("A", 1)]), at: t0.addingTimeInterval(10))
        h.record(attribution([("A", 1)]), at: t0.addingTimeInterval(-3_600))
        #expect(h.count == 1)
    }

    @Test func keepsOnlyTheSpan() {
        var h = OwnerHistory(span: 600)
        for i in 0..<10_000 { h.record(attribution([("A", 1)]), at: t0.addingTimeInterval(Double(i) * 2)) }
        #expect(h.count <= 301)
    }

    @Test func anUnknownRemainderDoesNotDropTheOwnersBeyondTheKeptOnes() throws {
        var h = OwnerHistory()
        // 14 owners, two more than a frame keeps by name; the remainder's power is not known.
        let cpus = (1...14).map { ("O\($0)", Double($0)) }
        h.record(attribution(cpus, remainder: 1), at: t0)
        let w = h.window(.energy, length: 60, end: t0.addingTimeInterval(60), buckets: 6)
        // Every owner's power is in the total (2 W per unit of CPU in this fixture): 2 × (1 + … + 14).
        #expect(abs(try #require(w.total[0]) - 210) < 1e-9)
    }

    @Test func unknownCPUIsNotCountedAsZero() {
        var h = OwnerHistory()
        var a = attribution([("A", 1)])
        a.owners[0].cpu = .unavailable("first sweep")
        h.record(a, at: t0)
        let w = h.window(.cpu, length: 60, end: t0.addingTimeInterval(60), buckets: 6)
        #expect(w.layers.isEmpty)
    }
}
