import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// A local model's state mark: a server that does not say whether a model is loaded gets a
/// dash with the reason, never the "not loaded" dot.
@Suite struct ModelLoadMarkTests {
    @Test func aReportedStateIsLoadedOrNot() {
        #expect(ModelLoadMark.of(.measured(true)) == .loaded)
        #expect(ModelLoadMark.of(.estimated(true)) == .loaded)
        #expect(ModelLoadMark.of(.measured(false)) == .notLoaded)
    }

    @Test func anUnreportedStateIsNotNotLoaded() {
        let reason = "This server lists models it has not loaded"
        let mark = ModelLoadMark.of(.unavailable(reason))
        #expect(mark == .unknown(reason))
        #expect(mark != .notLoaded)
        #expect(mark.label == reason)
    }

    @Test func everyStateHasALabel() {
        for mark in [ModelLoadMark.loaded, .notLoaded, .unknown(""), .unknown("Not reported")] {
            #expect(!mark.label.isEmpty)
        }
        #expect(ModelLoadMark.loaded.label != ModelLoadMark.notLoaded.label)
    }
}
