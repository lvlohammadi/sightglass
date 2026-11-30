import Foundation
@testable import SightglassPackages
import Testing

@Suite struct SavedMeasurementTests {
    @Test func refreshParsesAndReusedSizesSayHowOld() throws {
        #expect(try PackagesCLI.parse(["caches", "--refresh"]).refresh)
        #expect(try !PackagesCLI.parse(["caches"]).refresh)
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let reused = ScanMetrics(wallSeconds: 0.2, entriesVisited: 13, entriesPerSecond: 64, rootsWalked: 1, rootsReused: 36, peakResidentBytes: 1)
        let note = try #require(PackagesCLI.reuseNote(reused, savedSince: now.addingTimeInterval(-3_600), now: now))
        #expect(note.contains("36 of 37") && note.contains("--refresh"))
        let fresh = ScanMetrics(wallSeconds: 88, entriesVisited: 900_000, entriesPerSecond: 10_000, rootsWalked: 37, rootsReused: 0, peakResidentBytes: 1)
        #expect(PackagesCLI.reuseNote(fresh, savedSince: now, now: now) == nil)
    }
}
