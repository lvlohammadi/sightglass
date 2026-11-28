import Testing
@testable import SightglassUI

@Test func uiLibraryLoads() { #expect(Module.allCases.count >= 6) }
