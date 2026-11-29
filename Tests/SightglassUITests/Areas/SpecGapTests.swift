import Foundation
import Testing
import SightglassEngine
import SightglassHistory
import SightglassInsights
@testable import SightglassUI

@MainActor @Suite struct WhyEntryTests {
    @Test func opensWithTheCurrentExplanation() async {
        let h = await areaHistory()
        let vm = InsightsViewModel(report: { (nil, .idle) }, history: { h }, persist: false, now: { areaAt(20) })
        #expect(vm.chains.isEmpty, "nothing is read until the control opens")
        await WhyEntry.askCurrent(vm)
        #expect(Set(vm.chains.keys) == [.slow, .hot])
        #expect(vm.chains[.hot]?.links.first?.text.hasPrefix("CPU") == true)
    }
}
