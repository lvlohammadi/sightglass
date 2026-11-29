import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// The CPU panel's sections compare by what they display, so a snapshot that changes only digits
/// nobody sees does not redraw them (docs/overhead.md, CPU panel).
@MainActor
@Suite struct CPUSectionsTests {
    @Test func roundingToDisplayedSteps() {
        #expect(displayed(0.4321) == 0.43)
        #expect(displayed(0.4321, step: 0.01) == 0.43)
        #expect(displayed(nil) == nil)
        #expect(displayed(.nan) == nil)
    }

    @Test func sectionsAreEqualWhenOnlyHiddenDigitsChange() {
        var a = Fixtures.typical(), b = Fixtures.typical()
        a.cpu.user = .measured(0.2101); b.cpu.user = .measured(0.2104)
        #expect(CPUHeadlineContent.StatBarValue(a.cpu.user) == CPUHeadlineContent.StatBarValue(b.cpu.user))
        a.cpu.cores = Fixtures.cores(load: 0.3001); b.cpu.cores = Fixtures.cores(load: 0.3004)
        #expect(CPUCoresContent(a) == CPUCoresContent(b))
        #expect(CPUFactsContent(a) == CPUFactsContent(b))
        b.cpu.cores = Fixtures.cores(load: 0.5)
        #expect(CPUCoresContent(a) != CPUCoresContent(b))
    }
}
