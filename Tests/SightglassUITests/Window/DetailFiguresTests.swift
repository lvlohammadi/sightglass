import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// The CPU detail view's figures in each of the three states.
@MainActor
struct DetailFiguresTests {
    @Test func loadBeforeTheFirstSampleIsADashNotABlank() {
        #expect(CPUDetailView.loadShown(nil).text == "—")
        #expect(CPUDetailView.loadShown([]).text == "—")
        guard case .unavailable(let reason) = CPUDetailView.loadShown([]).state else { Issue.record("not a dash"); return }
        #expect(!reason.isEmpty)
        #expect(CPUDetailView.loadShown([1.2, 1.05, 0.98]) == Shown(text: "1.20 · 1.05 · 0.98"))
    }

    @Test func thermalPressureKeepsItsStateAndReason() {
        #expect(CPUDetailView.pressureShown(.measured(.serious)) == Shown(text: "Serious"))
        #expect(CPUDetailView.pressureShown(.estimated(.nominal)).state == .estimated)
        #expect(CPUDetailView.pressureShown(.unavailable("Not reported")) == .dash("Not reported"))
        guard case .unavailable(let reason) = CPUDetailView.pressureShown(nil).state else { Issue.record("not a dash"); return }
        #expect(!reason.isEmpty)
    }

    @Test func fansKeepTheirStateAndReason() {
        let fans = [Fan(index: 0, rpm: 1_812.4, minimumRPM: nil, maximumRPM: nil), Fan(index: 1, rpm: 2_000, minimumRPM: nil, maximumRPM: nil)]
        let measured = CPUDetailView.fansShown(.measured(fans))
        #expect(measured.state == .measured)
        #expect(measured.text == "\(Format.grouped(1_812)) · \(Format.grouped(2_000)) rpm")
        #expect(CPUDetailView.fansShown(.estimated(fans)).state == .estimated)
        #expect(CPUDetailView.fansShown(.measured([])) == Shown(text: "None"))
        #expect(CPUDetailView.fansShown(.unavailable("No fan sensors")) == .dash("No fan sensors"))
    }
}
