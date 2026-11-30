import Foundation
import Testing
import SightglassEngine
@testable import SightglassUI

@MainActor @Suite struct DemoDataTests {
    @Test func demoAttributionDecodes() throws {
        #expect(DemoOwners.attribution != nil)
        #expect(DemoOwners.attribution?.owners.count == DemoOwners.owners.count)
        #expect(DemoOwners.totals != nil)
    }
}
