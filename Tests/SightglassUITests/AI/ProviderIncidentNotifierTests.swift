import Foundation
@testable import SightglassAI
import SightglassEngine
@testable import SightglassUI
import Testing

@MainActor @Suite struct ProviderIncidentNotifierTests {
    func status(_ incidents: [String]) -> ProviderStatus {
        ProviderStatus(provider: StatusProvider.known[0], indicator: .unavailable("test"), description: nil,
                       incidents: incidents.map { StatusIncident(id: $0, name: "Errors on \($0)", status: "investigating", impact: "major", url: nil, updatedAt: nil) },
                       degradedComponents: [:], checkedAt: Date())
    }

    @Test func oncePerIncidentNoBacklogRememberedAcrossLaunches() throws {
        let defaults = try #require(UserDefaults(suiteName: "sightglass.test.incidents"))
        defaults.removePersistentDomain(forName: "sightglass.test.incidents")
        var posted: [String] = []
        let post: AlertNotifier.Post = { title, _, id in posted.append(id + "|" + title) }

        let notifier = ProviderIncidentNotifier(defaults: defaults, post: post)
        notifier.consider([status(["a"])], firstLook: true)   // already open when switched on
        #expect(posted.isEmpty)
        notifier.consider([status(["a", "b"])], firstLook: false)
        notifier.consider([status(["a", "b"])], firstLook: false)
        #expect(posted.count == 1)
        #expect(posted[0].hasSuffix("|\(StatusProvider.known[0].name): Errors on b"))

        let relaunched = ProviderIncidentNotifier(defaults: defaults, post: post)
        relaunched.consider([status(["a", "b", "c"])], firstLook: false)
        #expect(posted.count == 2)
        #expect(posted[1].contains("Errors on c"))
        defaults.removePersistentDomain(forName: "sightglass.test.incidents")
    }

    @Test func providerStatusIsRememberedAndOffByDefault() throws {
        let defaults = try #require(UserDefaults(suiteName: "sightglass.test.providers"))
        defaults.removePersistentDomain(forName: "sightglass.test.providers")
        let model = AIPanelModel(source: FakeAISource(), defaults: defaults)
        #expect(!model.providerStatusOn)
        #expect(model.notifyIncidents)
        model.providerStatusOn = true
        model.notifyIncidents = false
        let again = AIPanelModel(source: FakeAISource(), defaults: defaults)
        #expect(again.providerStatusOn)
        #expect(!again.notifyIncidents)
        again.providerStatusOn = false
        model.providerStatusOn = false
        defaults.removePersistentDomain(forName: "sightglass.test.providers")
    }
}
