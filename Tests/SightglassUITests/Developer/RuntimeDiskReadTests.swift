import Testing
@testable import SightglassUI

/// The Developer area's runtime disk section: "Reading…" only while there is something to wait for.
@MainActor @Suite struct RuntimeDiskReadTests {
    @Test func aSnapshotWithoutARuntimeIsTheAnswer() {
        // The area just opened: nothing is known yet.
        #expect(!DeveloperAreaContent.diskRead(read: false, hasSnapshot: false, runtimes: 0))
        // The first snapshot arrived and names no runtime: nothing will be read.
        #expect(DeveloperAreaContent.diskRead(read: false, hasSnapshot: true, runtimes: 0))
    }

    @Test func withARuntimeTheSectionWaitsForItsRead() {
        #expect(!DeveloperAreaContent.diskRead(read: false, hasSnapshot: true, runtimes: 1))
        #expect(DeveloperAreaContent.diskRead(read: true, hasSnapshot: true, runtimes: 1))
        #expect(DeveloperAreaContent.diskRead(read: true, hasSnapshot: true, runtimes: 0))
    }
}
