import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// The Processes view's rows (DESIGN.md 16.6).
@MainActor
@Suite struct ProcessListUITests {
    func owner(_ key: String, cpu: Double, processes: Int) -> OwnerUsage {
        var o = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: key), name: key))
        o.cpu = .measured(cpu)
        o.processCount = processes
        o.memoryBytes = UInt64(cpu * 1_000)
        return o
    }
    func process(_ pid: Int32, _ key: String, cpu: Double?) -> ProcessUsage {
        ProcessUsage(pid: pid, name: "p\(pid)", ownerID: OwnerID(kind: .app, key: key), cpu: cpu.map { .measured($0) } ?? .unavailable("new"),
                     memoryBytes: UInt64((cpu ?? 0) * 1_000), energyWatts: .unavailable(""), diskReadBytesPerSecond: .unavailable(""),
                     diskWriteBytesPerSecond: .unavailable(""), threadCount: 1)
    }
    var attribution: Attribution {
        Attribution(owners: [owner("A", cpu: 1.0, processes: 3), owner("B", cpu: 0.5, processes: 2)], worktrees: [], totalProcessCount: 5,
                    unreadableProcessCount: 0, threadCount: 5, attributedCPUFraction: .measured(1), elapsedSeconds: 2)
    }
    /// A capped engine list: B's second process is not in it.
    var processes: [ProcessUsage] {
        [process(1, "A", cpu: 0.6), process(2, "A", cpu: 0.4), process(3, "A", cpu: nil), process(4, "B", cpu: 0.5)]
    }

    @Test func listPlusRestAddsUpToTheOwnersEvenWhenCapped() {
        let layout = ProcessRows.layout(attribution, processes, measure: .cpu(cores: 8, scale: .oneCore), limit: 2, owner: nil)
        #expect(layout.rows.map(\.pid) == [1, 4])
        #expect(layout.hidden == 3)
        #expect(abs(layout.rest - 0.4) < 1e-9)
        let listed = layout.rows.compactMap(\.cpu.value).reduce(0, +)
        #expect(abs(listed + layout.rest - 1.5) < 1e-9)
    }

    @Test func anExpandedAppListsOnlyItsProcesses() {
        let layout = ProcessRows.layout(attribution, processes, measure: .cpu(cores: 8, scale: .oneCore), limit: 6, owner: OwnerID(kind: .app, key: "A"))
        #expect(layout.rows.map(\.pid) == [1, 2, 3])
        #expect(layout.hidden == 0)
        #expect(layout.rest < 1e-9)
    }

    @Test func trendsAreBoundedAndClearWhenTheListStops() {
        let trends = ProcessTrends()
        let many = (0..<100).map { process(Int32($0), "A", cpu: Double($0)) }
        trends.record(many, at: Date())
        #expect(trends.points[.cpu]?.count == ProcessTrends.processesPerResource)
        #expect(trends.trend(.cpu, 99).count == 1 && trends.trend(.cpu, 0).isEmpty)
    }
}
