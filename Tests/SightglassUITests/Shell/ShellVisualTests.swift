import AppKit
import Testing
@testable import SightglassUI

@Suite("Shell visual review") @MainActor
struct ShellVisualTests {
    @Test func buildLineShowsOnlyWhatTheBundleStates() {
        #expect(AboutSettings.build(["CFBundleVersion": "217", "SightglassCommit": "0b35681"]) == "217 · 0b35681")
        #expect(AboutSettings.build(["CFBundleVersion": "217"]) == "217")
        #expect(AboutSettings.build(["SightglassCommit": "0b35681"]) == "0b35681")
        #expect(AboutSettings.build([:]) == nil)
        #expect(AboutSettings.build(["CFBundleVersion": "", "SightglassCommit": ""]) == nil)
    }

    @Test func generatedIconDecodes() {
        for data in [AppIconData.light, AppIconData.dark] {
            let image = NSImage(data: data)
            #expect(image != nil)
            #expect((image?.representations.first?.pixelsWide ?? 0) == 128)
        }
    }

    @Test func releaseNotesBecomeAList() {
        let lines = ReleaseNotesView.lines("## What is new\n- **Lens**: a card\n* Search\n\n1. Start at login\nPlain line")
        #expect(lines == [.heading("What is new"), .bullet("**Lens**: a card"), .bullet("Search"),
                          .bullet("Start at login"), .text("Plain line")])
    }

    @Test func everyNotificationStateHasUserWording() {
        let states: [PermissionState] = [.granted, .notAsked, .denied, .unavailable("x"), .outsideApp]
        for state in states {
            let text = NotificationSettings.explanation(state)
            #expect(!text.isEmpty)
            #expect(!text.localizedCaseInsensitiveContains("bundle"))
        }
    }

    @Test func rendererFilterMatchesPrefixes() {
        // Without --only every image is wanted.
        #expect(SnapshotRenderer.wanted("settings-about-dark.png"))
    }
}
