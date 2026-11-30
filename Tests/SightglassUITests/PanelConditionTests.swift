import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// Failed and stale panels say so (review item: failed states that looked like loading).
@MainActor @Suite struct PanelConditionTests {
    @Test func storeStatesMapToPanelConditions() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(StoreState.unavailable(reason: "No files").panelCondition == .failed(reason: "No files"))
        #expect(StoreState.stale(since: t).panelCondition == .stale(since: t))
        #expect(StoreState.loading.panelCondition == .live)
    }

    @Test func aSimulatedFailureSurvivesActivation() {
        let store = ModuleStore<Int>(interval: .seconds(60)) { 1 }
        store.simulate(.unavailable(reason: "Could not read"))
        store.activate()
        #expect(store.state == .unavailable(reason: "Could not read") && store.value == nil)
        store.deactivate()
        #expect(store.state == .unavailable(reason: "Could not read"))
    }
}

/// Figures and units do not part at a line break.
@Suite struct UnbreakableTextTests {
    @Test func durationsAndUnitsKeepTogether() {
        let nb = "\u{00A0}"
        let out = Format.unbreakable("Safari grew from 1.5 GB to 2.3 GB over 2 h 2 m (≈ 386 MB/h), which suggests a leak.")
        #expect(out.contains("1.5\(nb)GB") && out.contains("2\(nb)h\(nb)2\(nb)m") && out.contains("386\(nb)MB/\u{2060}h"))
        #expect(out.contains("which suggests a leak"))
    }
}
