import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// The Power panel's owner rows: a share is of system power, or it is not shown.
@MainActor
@Suite struct PowerShareTests {
    @Test func aShareIsOfSystemPower() {
        #expect(PowerPanel.share(3, ofSystemPower: 12) == "25%")
        #expect(PowerPanel.share(0.01, ofSystemPower: 12) == "<1%")
    }

    /// Without system power there is no share: not one of the listed rows' sum.
    @Test func noShareWithoutSystemPower() {
        #expect(PowerPanel.share(3, ofSystemPower: nil) == nil)
        #expect(PowerPanel.share(3, ofSystemPower: 0) == nil)
        #expect(PowerPanel.share(nil, ofSystemPower: 12) == nil)
    }
}
