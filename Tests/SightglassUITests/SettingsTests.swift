import AppKit
import SightglassEngine
import SightglassHistory
import SwiftUI
import Testing
@testable import SightglassUI

private func freshDefaults() -> UserDefaults {
    let name = "sightglass.test.settings.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

@MainActor @Suite struct UpdateRateTests {
    @Test func autoLeavesThePlanAlone() {
        #expect(UpdateRates(defaults: freshDefaults()).apply(to: .default) == .default)
    }

    @Test func aChosenRateOnlySlowsItsModule() {
        let rates = UpdateRates(defaults: freshDefaults())
        rates.set(.cpu, 5)
        rates.set(.power, 2)        // the plan already reads sensors every 5 s: stays 5
        let plan = rates.apply(to: .default)
        #expect(plan.interval(.cpu) == 5)
        #expect(plan.interval(.memory) == 1)
        #expect(plan.interval(.sensors) == 5)
        #expect(plan.interval(.battery) == 5)
    }

    @Test func feedsThePlanDoesNotReadStayUnread() {
        let rates = UpdateRates(defaults: freshDefaults())
        rates.set(.gpu, 10)
        let plan = rates.apply(to: SamplingPlan(intervals: [.cpu: 1]))
        #expect(plan.interval(.gpu) == nil)
    }

    @Test func choicesAreKeptAndAutoClearsThem() {
        let defaults = freshDefaults()
        UpdateRates(defaults: defaults).set(.disk, 30)
        let again = UpdateRates(defaults: defaults)
        #expect(again.minimum(.disk) == 30)
        #expect(again.apply(to: .default).interval(.diskSpace) == 30)
        again.set(.disk, nil)
        #expect(UpdateRates(defaults: defaults).minimum(.disk) == nil)
    }
}

@MainActor @Suite struct HistorySettingsTests {
    @Test func defaultsAreThePRDs() {
        let history = HistorySettings(defaults: freshDefaults())
        #expect(history.retentionDays == 90 && history.capMB == 200)
        let configuration = history.configuration()
        #expect(configuration.storageCapBytes == 200 * 1_024 * 1_024)
        #expect(configuration.vitalsTiers == TierLadder.vitals)
        #expect(configuration.ownerTiers == TierLadder.owners)
    }

    @Test func shorterRetentionEndsTheLadderThere() {
        let ladder = HistorySettings.ladder(.vitals, retentionMilliseconds: 7 * 86_400_000)
        #expect(ladder.tiers.last?.retentionMilliseconds == Int64(7) * 86_400_000)
        #expect(ladder.tiers.map(\.widthMilliseconds) == [Int64(1_000), 10_000, 60_000])
    }

    @Test func thirtyDaysKeepsTheCoarsestTierForThirtyDays() {
        let ladder = HistorySettings.ladder(.owners, retentionMilliseconds: 30 * 86_400_000)
        #expect(ladder.tiers.map(\.widthMilliseconds) == [Int64(5_000), 60_000, 300_000, 3_600_000])
        #expect(ladder.tiers.last?.retentionMilliseconds == Int64(30) * 86_400_000)
    }

    @Test func longerRetentionStretchesTheCoarsestTier() {
        let ladder = HistorySettings.ladder(.vitals, retentionMilliseconds: 365 * 86_400_000)
        #expect(ladder.tiers.count == TierLadder.vitals.count)
        #expect(ladder.tiers.last?.retentionMilliseconds == Int64(365) * 86_400_000)
    }

    @Test func capAndRetentionAreKept() {
        let defaults = freshDefaults()
        let history = HistorySettings(defaults: defaults)
        history.retentionDays = 30
        history.capMB = 500
        let again = HistorySettings(defaults: defaults)
        #expect(again.retentionDays == 30 && again.capMB == 500)
        #expect(again.configuration().storageCapBytes == 500 * 1_024 * 1_024)
    }

    @Test func unknownStoredValuesFallBackToTheDefaults() {
        let defaults = freshDefaults()
        defaults.set(3, forKey: "history.retentionDays")
        defaults.set(7, forKey: "history.capMB")
        let history = HistorySettings(defaults: defaults)
        #expect(history.retentionDays == 90 && history.capMB == 200)
    }
}

@Suite struct SettingsTransferTests {
    @Test func exportLeavesOutWhatBelongsToThisMac() {
        let domain: [String: Any] = ["menuBarRefresh": 2.0, "outbound.updateCheck": false,
                                     "NSWindow Frame SightglassMain": "0 0 10 10", "pinnedPanel.cpu.topLeft": [1.0, 2.0],
                                     "permission.declined.location": true, "firstRun.completed": true, "updates.lastCheck": Date()]
        let file = SettingsTransfer.export(domain)
        let settings = file["settings"] as? [String: Any] ?? [:]
        #expect(Set(settings.keys) == ["menuBarRefresh", "outbound.updateCheck"])
        #expect(file["format"] as? String == SettingsTransfer.marker)
    }

    @Test func importRoundTripsThroughAPropertyList() throws {
        let file = SettingsTransfer.export(["menuBarRefresh": 5.0, "glyphOnly": true])
        let data = try PropertyListSerialization.data(fromPropertyList: file, format: .xml, options: 0)
        let read = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
        let settings = try SettingsTransfer.settings(from: read)
        #expect(settings["menuBarRefresh"] as? Double == 5)
        #expect(settings["glyphOnly"] as? Bool == true)
    }

    @Test func otherFilesAndNewerFormatsAreRefused() {
        #expect(throws: SettingsTransfer.Failure.notSettings) { try SettingsTransfer.settings(from: ["a": 1]) }
        #expect(throws: SettingsTransfer.Failure.newerFormat(9)) {
            try SettingsTransfer.settings(from: ["format": SettingsTransfer.marker, "version": 9, "settings": [String: Any]()])
        }
    }

    @Test func aHandEditedFileCannotOverwriteLocalState() throws {
        let file: [String: Any] = ["format": SettingsTransfer.marker, "version": 1,
                                   "settings": ["firstRun.completed": false, "menuBarRefresh": 1.0]]
        #expect(Set(try SettingsTransfer.settings(from: file).keys) == ["menuBarRefresh", SettingsMigrations.versionKey])
    }
}

@Suite struct AccommodationTests {
    @Test func reduceTransparencyAlwaysMeansSolid() {
        #expect(Look.effectiveTheme(.glass, reduceTransparency: true) == .solid)
        #expect(Look.effectiveTheme(.solid, reduceTransparency: true) == .solid)
        #expect(Look.effectiveTheme(.glass, reduceTransparency: false) == .glass)
    }

    @Test func increaseContrastStrengthensFaintColours() {
        #expect(abs(DisplayAccommodations.contrasted(alpha: 0.09) - 0.198) < 0.001)
        #expect(abs(DisplayAccommodations.contrasted(alpha: 0.58) - 0.83) < 0.001)
        #expect(DisplayAccommodations.contrasted(alpha: 0.9) == 1)
        #expect(DisplayAccommodations.contrasted(alpha: 1) == 1)
    }

    @Test func increaseContrastAppliesInTheHighContrastAppearances() {
        let dark = NSColor(white: 1, alpha: 0.09), light = NSColor(white: 0, alpha: 0.10)
        #expect(Tokens.resolved(dark: dark, light: light, match: .aqua).alphaComponent == 0.10)
        #expect(Tokens.resolved(dark: dark, light: light, match: .darkAqua).alphaComponent == 0.09)
        #expect(abs(Tokens.resolved(dark: dark, light: light, match: .accessibilityHighContrastAqua).alphaComponent - 0.22) < 0.001)
        #expect(abs(Tokens.resolved(dark: dark, light: light, match: .accessibilityHighContrastDarkAqua).alphaComponent - 0.198) < 0.001)
    }

    @Test func reduceMotionHoldsTheWaveStill() {
        for wave in 0...2 {
            #expect(GlyphLevel.wave(wave, reduceMotion: true) == 1)
            #expect(GlyphLevel.wave(wave, reduceMotion: false) == wave)
        }
    }
}

@MainActor @Suite struct SettingsSectionTests {
    @Test func everySectionTheDesignNamesIsThereInOrder() {
        #expect(SettingsSection.allCases.map(\.rawValue) ==
                ["general", "menuBar", "appearance", "performance", "developer", "privacy", "notifications", "history", "about"])
    }

    @Test func everySectionIsInTheGalleryAtTwoSizes() {
        let names = Set(SettingsGallery.entries.map(\.name))
        for section in SettingsSection.allCases {
            #expect(names.contains("settings-\(section.rawValue)"))
            #expect(names.contains("settings-\(section.rawValue)-min"))
        }
    }

    /// At the window's minimum the detail column is the window less the widest sidebar (240)
    /// and the 20-point padding on each side: every section must fit that width.
    @Test func eachSectionFitsTheNarrowestDetailColumn() {
        let settings = AppSettings(defaults: freshDefaults())
        let width = SettingsRoot.minimumSize.width - 240 - 40
        for section in SettingsSection.allCases {
            let root = SettingsRoot(settings: settings, effective: { nil }, section: section)
            let content = NSHostingController(rootView: root.sectionContent(section).frame(maxWidth: width))
            let size = content.sizeThatFits(in: CGSize(width: width, height: 10_000))
            #expect(size.width <= width + 0.5, Comment(rawValue: "\(section) needs \(size.width) of \(width) pt"))
        }
    }
}

@Suite struct HelperInstallerTests {
    @Test func everyWordIsQuotedForTheShell() {
        let script = HelperInstaller.appleScript(script: #"/Applications/My "Tools"/Sightglass.app/x.sh"#, arguments: ["501"])
        #expect(script == #"do shell script quoted form of "/Applications/My \"Tools\"/Sightglass.app/x.sh" & " " & quoted form of "501" with administrator privileges"#)
    }

    @Test func noArgumentsIsJustTheScript() {
        #expect(HelperInstaller.appleScript(script: "/a b/remove-helper.sh", arguments: []) ==
                #"do shell script quoted form of "/a b/remove-helper.sh" with administrator privileges"#)
    }
}

@MainActor @Suite struct RetiredSettingsTests {
    /// The old vitals interval was stored and never read; loading settings now clears it.
    @Test func retiredVitalsIntervalIsCleared() {
        let defaults = freshDefaults()
        defaults.set(2.5, forKey: "vitalsInterval")
        _ = AppSettings(defaults: defaults)
        #expect(defaults.object(forKey: "vitalsInterval") == nil)
    }
}
