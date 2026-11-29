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

@MainActor @Suite struct ClusterFrequencyFactTests {
    @Test func factShowsBothClustersOrAReason() {
        let both = Shown.clusterFrequency(performance: .measured(3.842e9), efficiency: .measured(2.659e9))
        #expect(both.text == "P 3.84 · E 2.66" && both.unit == "GHz" && both.state == .measured)
        let one = Shown.clusterFrequency(performance: .measured(3.5e9), efficiency: .unavailable("The cluster was idle"))
        #expect(one.text == "P 3.50 · E —")
        let none = Shown.clusterFrequency(performance: .unavailable("Read only while a view shows it"), efficiency: .unavailable("x"))
        #expect(none.state == .unavailable("Read only while a view shows it"))
        var s = Fixtures.typical()
        s.cpu.performanceFrequencyHz = .measured(3.0e9)
        s.cpu.efficiencyFrequencyHz = .measured(2.0e9)
        #expect(CPUFactsContent(s).rows.contains { $0.key == "Cluster frequency" && $0.value.text == "P 3.00 · E 2.00" })
    }
}
