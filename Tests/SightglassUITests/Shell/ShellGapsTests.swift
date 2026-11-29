import AppKit
import Carbon.HIToolbox
import Foundation
import SightglassEngine
import Testing
@testable import SightglassUI

/// Registers anything except the combinations it is told another app holds.
@MainActor
final class FakeRegistrar: HotKeyRegistrar {
    var held: Set<String> = []
    var registered: [UInt32: KeyCombo] = [:]
    func register(_ combo: KeyCombo, id: UInt32) -> AnyObject? {
        guard !held.contains(combo.display) else { return nil }
        registered[id] = combo
        return NSNumber(value: id)
    }
    func unregister(_ token: AnyObject) { registered[(token as! NSNumber).uint32Value] = nil }
}

private func freshDefaults() -> UserDefaults {
    let name = "sightglass.test.gaps.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

@MainActor @Suite struct ShortcutRecorderTests {
    let cmdOptJ = KeyCombo(keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(cmdKey | optionKey))

    @Test func aNewCombinationIsRegisteredAndKept() {
        let registrar = FakeRegistrar(), defaults = freshDefaults()
        let shortcuts = GlobalShortcut(registrar: registrar, defaults: defaults)
        #expect(shortcuts.register(.lens) {})
        #expect(shortcuts.rebind(.lens, to: cmdOptJ) == .changed)
        #expect(registrar.registered[GlobalShortcut.Name.lens.id] == cmdOptJ)
        #expect(GlobalShortcut(registrar: FakeRegistrar(), defaults: defaults).combo(.lens) == cmdOptJ)
    }

    @Test func theOtherShortcutsCombinationIsRefusedAndNothingChanges() {
        let shortcuts = GlobalShortcut(registrar: FakeRegistrar(), defaults: freshDefaults())
        shortcuts.register(.lens) {}
        #expect(shortcuts.rebind(.lens, to: GlobalShortcut.Name.search.defaultCombo) == .usedBy(.search))
        #expect(shortcuts.combo(.lens) == GlobalShortcut.Name.lens.defaultCombo)
    }

    @Test func aCombinationAnotherAppHoldsKeepsThePreviousOne() {
        let registrar = FakeRegistrar(), defaults = freshDefaults()
        let shortcuts = GlobalShortcut(registrar: registrar, defaults: defaults)
        shortcuts.register(.search) {}
        registrar.held = [cmdOptJ.display]
        #expect(shortcuts.rebind(.search, to: cmdOptJ) == .refused)
        #expect(shortcuts.combo(.search) == GlobalShortcut.Name.search.defaultCombo)
        #expect(registrar.registered[GlobalShortcut.Name.search.id] == GlobalShortcut.Name.search.defaultCombo)
        #expect(!shortcuts.refused.contains(.search))
    }

    @Test func aRefusalAtLaunchIsShownUntilAnotherCombinationWorks() {
        let registrar = FakeRegistrar()
        registrar.held = [GlobalShortcut.Name.lens.defaultCombo.display]
        let shortcuts = GlobalShortcut(registrar: registrar, defaults: freshDefaults())
        #expect(!shortcuts.register(.lens) {})
        #expect(shortcuts.refused.contains(.lens))
        #expect(shortcuts.rebind(.lens, to: cmdOptJ) == .changed)
        #expect(!shortcuts.refused.contains(.lens))
    }

    @Test func resetGoesBackToTheDefault() {
        let shortcuts = GlobalShortcut(registrar: FakeRegistrar(), defaults: freshDefaults())
        shortcuts.register(.lens) {}
        _ = shortcuts.rebind(.lens, to: cmdOptJ)
        #expect(shortcuts.reset(.lens) == .changed)
        #expect(shortcuts.combo(.lens) == GlobalShortcut.Name.lens.defaultCombo)
    }
}

@MainActor @Suite struct MenuBarGuideTests {
    @Test func shownOnlyWhenEveryItemIsHiddenAndOnlyOnce() {
        #expect(MenuBarHiddenGuide.shouldShow(hidden: [true], alreadyShown: false))
        #expect(MenuBarHiddenGuide.shouldShow(hidden: [true, true], alreadyShown: false))
        #expect(!MenuBarHiddenGuide.shouldShow(hidden: [true, false], alreadyShown: false))
        #expect(!MenuBarHiddenGuide.shouldShow(hidden: [true], alreadyShown: true))
        #expect(!MenuBarHiddenGuide.shouldShow(hidden: [], alreadyShown: false))
    }
}

@Suite struct DiagnosticsTests {
    let facts = Diagnostics.Facts(version: "0.1.0-beta.2", build: "217", commit: "7bb6175", macOS: "27.2.1", chip: "Apple M3 Pro",
                                  state: [("Performance mode", "efficient")])

    @Test func theReportHasTheFactsAndTheLog() {
        let text = Diagnostics.report(facts, log: ["2026-11-30T10:00:00Z [updates] notice A newer release is available: v0.1.0"], home: "/Users/someone")
        #expect(text.hasPrefix("Sightglass 0.1.0-beta.2 (build 217, 7bb6175)\nmacOS 27.2.1\nChip: Apple M3 Pro"))
        #expect(text.contains("Performance mode: efficient"))
        #expect(text.contains("Log, last hour (1 entries):"))
    }

    @Test func pathsUnderAnyHomeFolderAreShortened() {
        let text = Diagnostics.report(facts, log: ["error at /Users/someone/Developer/project/file", "and /Users/other/x"], home: "/Users/someone")
        #expect(text.contains("error at ~/Developer/project/file"))
        #expect(text.contains("and /Users/…/x"))
        #expect(!text.contains("someone") && !text.contains("other/"))
    }

    @Test func anEmptyLogSaysSo() {
        #expect(Diagnostics.report(facts, log: [], home: "/Users/someone").hasSuffix("(none)"))
    }
}

@Suite struct PerformanceFigureTests {
    @Test func everyModeHasAFigureAndWhereItWasMeasured() {
        for mode in PerformanceMode.allCases {
            let m = PerformanceModeInfo.measured[mode]
            #expect(m != nil)
            #expect(m?.share.hasSuffix("%") == true && m?.at.isEmpty == false)
        }
        #expect(PerformanceModeInfo.measured[.efficient] == .init(share: "0.21%", at: "0.1.0-beta.2"))
        #expect(PerformanceModeInfo.cost(.efficient) == "Measured at 0.1.0-beta.2: 0.21% of one core with only the menu bar")
    }

    /// docs/overhead.md names the table, so a release step knows where to update it.
    @Test func overheadDocumentNamesTheSource() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let doc = try String(contentsOf: root.appendingPathComponent("docs/overhead.md"), encoding: .utf8)
        #expect(doc.contains("PerformanceModeInfo.swift"))
    }
}
