import Foundation
import Testing
@testable import SightglassUI

@Suite("Settings export leaves this Mac's caches and markers out")
struct SettingsTransferLocalKeysTests {
    @Test func cachesLedgersAndNotifiedMarkersStayLocal() {
        for key in ["updates.lastReport", "updates.notified", "ai.providerIncidents.posted.v1", "insights.ledger",
                    "insights.notifierLedger", "insights.posted", "menuBarGuide.shown"] {
            #expect(SettingsTransfer.isLocal(key), "\(key) belongs to one Mac")
        }
    }

    @Test func theChoicesBesideThemStillTravel() {
        for key in ["updates.notify", "insights.notifyCritical", "insights.disabledRules", "ai.providerStatus.notify.v1",
                    "performanceMode", "menuBar.layout.v1"] {
            #expect(!SettingsTransfer.isLocal(key), "\(key) is a choice")
        }
    }

    @Test func exportAndImportDropThem() throws {
        let domain: [String: Any] = ["performanceMode": "detailed", "updates.notify": true, "updates.notified": ["a@1.0"],
                                     "updates.lastReport": Data([1, 2, 3]), "insights.posted": ["x"]]
        let file = SettingsTransfer.export(domain)
        let exported = try #require(file["settings"] as? [String: Any])
        #expect(Set(exported.keys) == ["performanceMode", "updates.notify"])
        // A file written before these keys were local is not applied over this Mac's own.
        let older: [String: Any] = ["format": SettingsTransfer.marker, "version": SettingsTransfer.formatVersion, "settings": domain]
        let applied = try SettingsTransfer.settings(from: older)
        #expect(Set(applied.keys) == ["performanceMode", "updates.notify", SettingsMigrations.versionKey])
    }
}
