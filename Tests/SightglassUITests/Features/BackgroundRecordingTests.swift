import Foundation
import SightglassEngine
@testable import SightglassUI
import Testing

/// With only the menu bar shown, nothing records in the background unless the person turned it on.
@MainActor @Suite struct BackgroundRecordingTests {
    @Test func bothRecordingsAreOffByDefault() {
        let settings = HistorySettings(defaults: UserDefaults(suiteName: "sightglass.test.\(UUID().uuidString)")!)
        #expect(settings.recordNetworkInBackground == false)
        #expect(settings.recordQualityInBackground == false)
    }

    @Test func aMissingTransferSaysHowToGetIt() {
        let off = ReceiptModel.transferred(.unavailable("Not recorded"), recording: false)
        #expect(off.text == "—")
        guard case .unavailable(let reason) = off.state else { Issue.record("not a dash"); return }
        #expect(reason.contains("Record network usage in the background"))
        let on = ReceiptModel.transferred(.unavailable("Not recorded"), recording: true)
        #expect(on.state == .unavailable("Not recorded"))
        #expect(ReceiptModel.transferred(.measured(2_000_000), recording: false).text == "2")
    }

    @Test func networkAlertRulesAskForTheRecording() {
        let app = OwnerID(kind: .app, key: "browser")
        #expect(AlertEditor.needsNetworkRecording(.owner(app, .networkIn)))
        #expect(!AlertEditor.needsNetworkRecording(.owner(app, .cpuTime)))
    }
}

@Suite struct PreLockRecorderTests {
    @Test func aPreReleaseCopyStopsRecordingHere() {
        let apps = [RecordingApp(bundleIdentifier: "io.github.lvlohammadi.sightglass", version: "0.1.0", pid: 10),
                    RecordingApp(bundleIdentifier: "io.github.lvlohammadi.sightglass.perf", version: "1.0.1", pid: 20)]
        #expect(PreLockRecorder.running(apps, ownPid: 20) == "Sightglass 0.1.0 (pid 10)")
        #expect(PreLockRecorder.running([apps[1]], ownPid: 30) == nil)          // a copy with the lock is fine
        #expect(PreLockRecorder.running([apps[0]], ownPid: 10) == nil)          // not itself
    }
}
