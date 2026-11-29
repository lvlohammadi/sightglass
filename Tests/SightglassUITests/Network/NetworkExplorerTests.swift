import Foundation
@testable import SightglassNetwork
@testable import SightglassUI
import Testing

@MainActor @Suite struct NetworkExplorerTests {
    @Test func rangesUseTheHistoryAndLiveUsesTheSample() async {
        let source = FakeNetworkSource()
        let explorer = NetworkExplorer(source: source)
        explorer.range = .today
        await explorer.refresh()
        #expect(explorer.report != nil)
        #expect(explorer.rows(sample: nil).map(\.name) == ["Browser", "Chat"])
        explorer.view = .sites
        #expect(explorer.rows(sample: nil).count == 2)
        explorer.range = .live
        await explorer.refresh()
        #expect(explorer.report == nil)
        let sample = await source.sample()
        #expect(explorer.rows(sample: sample).count == 2)
        explorer.view = .connections
        #expect(explorer.rows(sample: sample).isEmpty)
    }

    @Test func publicAddressIsOffByDefaultAndMakesNoCall() async {
        let explorer = NetworkExplorer(source: FakeNetworkSource())
        #expect(!explorer.publicSettings.enabled)
        await explorer.lookUpPublicAddress()
        #expect(explorer.publicAddress.reason == "Public address lookup is off")
    }

    @Test func privacyControls() {
        #expect(NetworkPrivacyCard.history(0) == .off)
        #expect(NetworkPrivacyCard.history(24) == .hours(24))
        #expect(NetworkPrivacyCard.tag(.hours(168)) == 168)
        let model = NetworkPanelModel(source: FakeNetworkSource())
        model.toggleExclusion("app:chat")
        #expect(model.privacy.excludedApps == ["app:chat"])
        model.toggleExclusion("app:chat")
        #expect(model.privacy.excludedApps.isEmpty)
    }
}
