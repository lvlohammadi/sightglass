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

    @Test func publicAddressIsOffByDefaultAndMakesNoCall() async throws {
        let defaults = try #require(UserDefaults(suiteName: "sightglass.test.public"))
        defaults.removePersistentDomain(forName: "sightglass.test.public")
        let explorer = NetworkExplorer(source: FakeNetworkSource(), defaults: defaults)
        #expect(!explorer.publicSettings.enabled)
        await explorer.lookUpPublicAddress()
        #expect(explorer.publicAddress.reason == "Public address lookup is off")
        await explorer.lookUpIfDue()
        #expect(explorer.publicAddress.reason == "Public address lookup is off")
        #expect(NetworkExplorer.services.count >= 3)
        #expect(NetworkExplorer.services.allSatisfy { $0.url.scheme == "https" })

        // The choice is remembered; nothing is called until a lookup is due.
        explorer.publicSettings = PublicAddressSettings(enabled: true, url: NetworkExplorer.services[0].url)
        #expect(explorer.publicAddress.reason == "Not looked up yet")
        let again = NetworkExplorer(source: FakeNetworkSource(), defaults: defaults)
        #expect(again.publicSettings == PublicAddressSettings(enabled: true, url: NetworkExplorer.services[0].url))
        defaults.removePersistentDomain(forName: "sightglass.test.public")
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

@MainActor @Suite struct NetworkPrivacyPersistenceTests {
    @Test func privacyChoicesSurviveARelaunchAndTravelInExport() throws {
        let name = "sightglass.test.privacy"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let model = NetworkPanelModel(source: FakeNetworkSource(), defaults: defaults)
        #expect(model.privacy.siteHistory == .hours(24))
        model.privacy.siteHistory = .off
        model.toggleExclusion("app:chat")
        let relaunched = NetworkPanelModel(source: FakeNetworkSource(), defaults: defaults)
        #expect(relaunched.privacy.siteHistory == .off)
        #expect(relaunched.privacy.excludedApps == ["app:chat"])
        // Settings export carries the stored value; import writes it back.
        let exported = SettingsTransfer.export(defaults.persistentDomain(forName: name) ?? [:])
        let imported = try SettingsTransfer.settings(from: exported)
        #expect(imported[NetworkPanelModel.privacyKey] as? Data == defaults.data(forKey: NetworkPanelModel.privacyKey))
        defaults.removePersistentDomain(forName: name)
    }
}

@MainActor @Suite struct PublicAddressSwitchTests {
    @Test func oneStoredValueTwoPlacesToChangeIt() throws {
        let name = "sightglass.test.publicswitch"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let outbound = OutboundConnections(defaults: defaults)
        let explorer = NetworkExplorer(source: FakeNetworkSource(), defaults: defaults, outbound: outbound)
        #expect(!explorer.publicSettings.enabled)
        outbound.set(.publicAddress, true)                       // Settings or first run
        #expect(explorer.publicSettings.enabled)
        explorer.publicSettings.enabled = false                  // the Network window
        #expect(!outbound.isOn(.publicAddress))
        #expect(defaults.object(forKey: OutboundConnections.key(.publicAddress)) as? Bool == false)
        defaults.removePersistentDomain(forName: name)
    }

    @Test func anEarlierSwitchIsAdoptedOnce() throws {
        let name = "sightglass.test.publiclegacy"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defaults.set(true, forKey: NetworkExplorer.legacyEnabledKey)
        let outbound = OutboundConnections(defaults: defaults)
        let explorer = NetworkExplorer(source: FakeNetworkSource(), defaults: defaults, outbound: outbound)
        #expect(explorer.publicSettings.enabled)
        #expect(outbound.isOn(.publicAddress))
        #expect(defaults.object(forKey: NetworkExplorer.legacyEnabledKey) == nil)
        defaults.removePersistentDomain(forName: name)
    }
}
