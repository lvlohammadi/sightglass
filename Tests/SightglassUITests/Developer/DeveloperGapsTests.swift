import Foundation
import SightglassDeveloper
import SightglassEngine
import Testing
@testable import SightglassUI

@MainActor @Suite struct RecordedReceiptTests {
    @Test func areaReceiptsUseRecordedUnitsWithThePreviousSimilarRun() throws {
        let finished = Array(DeveloperPreviewData.finished.reversed())     // newest first, as the view model keeps them
        let section = WorkUnitsSection(running: [], receipts: [], finished: finished)
        let units = section.recordedUnits
        #expect(units.count == 4)
        let newest = try #require(units.first { $0.id == "u4" })
        let earlier = try #require(finished.first { $0.id == "u1" })
        // The previous similar run's span is the one compared beside it.
        #expect(newest.previousSpan == DateInterval(start: earlier.startedAt, end: try #require(earlier.endedAt)))
        #expect(units.first { $0.id == "u1" }?.previousSpan == nil)
    }
}
