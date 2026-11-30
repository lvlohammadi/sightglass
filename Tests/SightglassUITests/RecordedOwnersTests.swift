import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassHistory
@testable import SightglassUI

/// The 6 h, 24 h and 7 d owner stacks: stored steps laid out in the panel graph's buckets.
@Suite struct RecordedOwnersTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func owner(_ name: String) -> Owner { Owner(id: OwnerID(kind: .app, key: name), name: name) }

    @Test func stepsBecomeBucketsWithGapsLeftEmpty() throws {
        let interval = DateInterval(start: start, duration: 400)
        let points = [0, 100, 300].map { offset in
            StackedPoint(start: start.addingTimeInterval(Double(offset)), width: 100, values: [2, 1], other: 0.5, total: 3.5,
                         coveredSeconds: 100, estimated: false)
        }
        let stacked = StackedOwners(measure: .cpuTime, range: interval, owners: [owner("Alpha"), owner("Beta")], points: points,
                                    gaps: [Gap(start: start.addingTimeInterval(200), end: start.addingTimeInterval(300), reason: .sleep)])
        let window = try #require(RecordedOwners.window(stacked, band: nil, interval: interval, slots: 4))
        #expect(window.buckets == 4 && window.step == 100)
        #expect(window.total == [3.5, 3.5, nil, 3.5])
        #expect(window.other == [0.5, 0.5, nil, 0.5])
        #expect(window.layers.map(\.owner.name) == ["Alpha", "Beta"])
        #expect(window.layers[0].values == [2, 2, nil, 2] && window.layers[0].average == 2 && window.layers[0].peak == 2)
        #expect(RecordedOwners.gaps(stacked.gaps, interval: interval, slots: 4) == [2...2])
    }

    @Test func nothingRecordedIsNoWindow() {
        let interval = DateInterval(start: start, duration: 400)
        let empty = StackedOwners(measure: .memory, range: interval, owners: [], points: [], gaps: [])
        #expect(RecordedOwners.window(empty, band: nil, interval: interval, slots: 4) == nil)
    }
}
