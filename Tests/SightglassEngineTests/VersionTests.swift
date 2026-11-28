import Testing
@testable import SightglassEngine

@Test func versionIsNotEmpty() {
    #expect(!SightglassVersion.current.isEmpty)
}
