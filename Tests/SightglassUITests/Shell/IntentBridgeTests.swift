import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

@Suite("App Intents bridge") @MainActor
struct IntentBridgeTests {
    @Test func summaryLeavesOutWhatCannotBeRead() {
        #expect(IntentBridge.summary(Fixtures.empty()) == "No figure could be read.")
    }

    @Test func summaryNamesEveryReadFigure() {
        var s = Fixtures.empty()
        s.cpu.total = .measured(0.32)
        s.memory.usedBytes = .measured(12 << 30)
        s.memory.pressure = .measured(.normal)
        s.gpu.utilization = .measured(0.22)
        let text = IntentBridge.summary(s)
        #expect(text.hasPrefix("CPU 32%, memory 12 GB of 18 GB (normal pressure), GPU 22%"))
        #expect(!text.contains("network"))
    }

    @Test func withoutTheAppEveryCallSaysSo() async {
        IntentBridge.host = nil
        await #expect(throws: IntentBridge.Failure.notRunning) { try await IntentBridge.vitalsSummary() }
        #expect(throws: IntentBridge.Failure.notRunning) { try IntentBridge.openPanel("cpu") }
        #expect(throws: IntentBridge.Failure.notRunning) { try IntentBridge.showUpdates() }
    }

    @Test func panelIdentifiersAreTheModules() {
        #expect(IntentBridge.moduleIdentifiers == ["overview", "cpu", "memory", "network", "disk", "power", "developer", "ai"])
    }

    @Test func rewindRequestIsTakenOnceAndClamped() {
        let request = RewindRequest()
        #expect(request.take() == nil)
        request.post(minutesAgo: 90)
        #expect(request.take() == 0)
        #expect(request.take() == nil)
        request.post(minutesAgo: 15)
        #expect(request.take() == 0.75)
    }
}
