import Foundation
import Testing
@testable import SightglassUI

/// The Disk panel's "Developer space you can get back" card: a kind that was never read is a
/// dash, never 0 B.
@MainActor
@Suite struct DiskDeveloperSpaceTests {
    @Test func cachesNeverReadAreNotZero() {
        let folders = PackagesPreviewData.update.folders
        let parts = DiskDeveloperSpace.reclaimable(caches: nil, folders: folders)
        #expect(parts != nil)
        #expect(parts?.caches == nil)
        #expect((parts?.folders ?? 0) > 0)
        #expect(DiskDeveloperSpace.part(parts?.caches) == "—")
    }

    @Test func foldersNeverReadAreNotZero() {
        let caches = PackagesPreviewData.update.caches
        let parts = DiskDeveloperSpace.reclaimable(caches: caches, folders: nil)
        #expect((parts?.caches ?? 0) > 0)
        #expect(parts?.folders == nil)
    }

    @Test func nothingReadIsNothing() {
        #expect(DiskDeveloperSpace.reclaimable(caches: nil, folders: nil) == nil)
    }

    @Test func aReadKindWithNothingToCleanIsAMeasuredZero() {
        let caches = PackagesPreviewData.update.caches
        let parts = DiskDeveloperSpace.reclaimable(caches: caches, folders: [])
        #expect(parts?.folders == 0)
        #expect(DiskDeveloperSpace.total([], items: 2) == nil)
        #expect(DiskDeveloperSpace.total([3, 4], items: 2) == 7)
    }
}
