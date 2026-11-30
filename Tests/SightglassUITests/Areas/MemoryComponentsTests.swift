import Foundation
import SwiftUI
import Testing
import SightglassHistory
import SightglassInsights
@testable import SightglassEngine
@testable import SightglassUI

@MainActor @Suite struct MemoryComponentsTests {
    @Test func pressureSlotsKeepTheHighestLevelAndLeaveUnrecordedEmpty() {
        let range = DateInterval(start: areaEpoch, duration: 600)
        let slots = PressureBands.slots([(areaAt(0), 0), (areaAt(1), 1), (areaAt(1.5), 2), (areaAt(9), 1)], range: range, slots: 10)
        #expect(slots == [0, 2, nil, nil, nil, nil, nil, nil, nil, 1])
        var path = PressureBandShape(levels: slots, at: 2).path(in: CGRect(x: 0, y: 0, width: 100, height: 10))
        #expect(path.boundingRect == CGRect(x: 10, y: 0, width: 10, height: 10))
        path = PressureBandShape(levels: [nil, nil], at: 1).path(in: CGRect(x: 0, y: 0, width: 100, height: 10))
        #expect(path.isEmpty)
    }

    @Test func pressureBandsFromRecordedHistory() async {
        let h = InMemoryHistory()
        for i in 0..<120 {
            await h.record(VitalsSample(time: areaEpoch.addingTimeInterval(Double(i * 5) + 4.75), durationNanoseconds: 5_000_000_000,
                                        values: [SeriesValue(.memoryPressure, i >= 60 ? 1 : 0)]))
        }
        await h.flush()
        let model = PressureBandsModel()
        await model.load(h, range: DateInterval(start: areaEpoch, duration: 600), slots: 10)
        #expect(model.levels == [0, 0, 0, 0, 0, 1, 1, 1, 1, 1])
        await model.load(nil, range: DateInterval(start: areaEpoch, duration: 600), slots: 10)
        #expect(model.levels.isEmpty)
    }

    @Test func whatWouldFreeMemory() throws {
        func owner(_ name: String, _ kind: OwnerKind, _ gib: Double) -> OwnerUsage {
            var u = OwnerUsage.empty(owner: areaOwner(name, kind))
            u.memoryBytes = UInt64(gib * 1_073_741_824)
            return u
        }
        let docker = areaOwner("Docker", .containerRuntime)
        let idle = Finding(rule: .idleCost, severity: .info, entity: .owner(docker), summary: "x.",
                           facts: [Fact("memory held", 4 * 1_073_741_824, .bytes)], episode: TimeRange(start: areaAt(0), end: areaAt(30)),
                           evidence: Evidence(range: TimeRange(start: areaAt(0), end: areaAt(30))), ongoing: true)
        let rows = MemoryRelief.suggestions(owners: [owner("Xcode", .app, 3.4), owner("macOS", .system, 2.6), owner("Safari", .app, 1.6),
                                                     owner("Docker", .containerRuntime, 4.0), owner("Notes", .app, 0.2), owner("Mail", .app, 0.3)],
                                            idle: [idle], cachedBytes: 2_000_000_000)
        #expect(rows.map(\.kind) == [.idle, .quit, .quit, .quit, .cached])
        #expect(rows.map(\.title) == ["Stop Docker, idle", "Quit Xcode", "Quit Safari", "Quit Mail", "Cached files, freed by macOS when needed"])
        #expect(rows.first?.bytes == UInt64(4 * 1_073_741_824), "\(String(describing: rows.first?.bytes))")
        #expect(MemoryRelief.suggestions(owners: [], idle: [], cachedBytes: nil).isEmpty)
    }
}
