import Foundation
import Testing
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
