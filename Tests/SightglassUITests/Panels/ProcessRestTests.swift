import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// The "more processes" row of a process list: what it cannot know is a dash, never a zero.
@MainActor
@Suite struct ProcessRestTests {
    static let reason = "Energy is not reported on this Mac"

    func owner(_ key: String, energy: Reading<Double>, processes: Int) -> OwnerUsage {
        var o = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: key), name: key))
        o.energyWatts = energy
        o.processCount = processes
        return o
    }

    func process(_ pid: Int32, _ key: String, energy: Reading<Double>) -> ProcessUsage {
        ProcessUsage(pid: pid, name: "p\(pid)", ownerID: OwnerID(kind: .app, key: key), cpu: .measured(0.1),
                     memoryBytes: 1_000, energyWatts: energy, diskReadBytesPerSecond: .unavailable(""),
                     diskWriteBytesPerSecond: .unavailable(""), threadCount: 1)
    }

    func attribution(_ owners: [OwnerUsage]) -> Attribution {
        Attribution(owners: owners, worktrees: [], totalProcessCount: owners.map(\.processCount).reduce(0, +),
                    unreadableProcessCount: 0, threadCount: 5, attributedCPUFraction: .measured(1), elapsedSeconds: 2)
    }

    @Test func anUnreportedMeasureIsADashWithItsReason() {
        let unavailable = Reading<Double>.unavailable(Self.reason)
        let a = attribution([owner("A", energy: unavailable, processes: 3), owner("B", energy: unavailable, processes: 2)])
        let all = [process(1, "A", energy: unavailable), process(2, "A", energy: unavailable), process(4, "B", energy: unavailable)]
        let layout = ProcessRows.layout(a, all, measure: .energy, limit: 2, owner: nil)
        #expect(layout.hidden == 3)
        #expect(!layout.restMeasured)
        let shown = ProcessRows.restShown(layout, measure: .energy)
        #expect(shown.isUnavailable)
        #expect(shown == .dash(Self.reason))
        // The same for one app opened in place.
        let mine = ProcessRows.layout(a, all, measure: .energy, limit: 1, owner: OwnerID(kind: .app, key: "A"))
        #expect(mine.hidden == 2 && !mine.restMeasured)
        #expect(ProcessRows.restShown(mine, measure: .energy).isUnavailable)
    }

    @Test func aReportedMeasureKeepsItsFigure() {
        let a = attribution([owner("A", energy: .measured(3), processes: 3)])
        let all = [process(1, "A", energy: .measured(2)), process(2, "A", energy: .measured(0.5))]
        let layout = ProcessRows.layout(a, all, measure: .energy, limit: 1, owner: nil)
        #expect(layout.restMeasured)
        #expect(abs(layout.rest - 1) < 1e-9)
        #expect(ProcessRows.restShown(layout, measure: .energy) == Shown.watts(.measured(1)))
    }
}
