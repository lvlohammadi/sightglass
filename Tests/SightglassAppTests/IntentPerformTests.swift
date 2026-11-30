import AppIntents
import Foundation
import Testing
@testable import SightglassApp
@testable import SightglassEngine
@testable import SightglassUI

/// Records what the intents asked the app to do, in place of the running app.
@MainActor
private final class RecordingHost: IntentBridge.Host {
    let model: AppModel?
    var panels: [Module] = []
    var areas: [WindowArea] = []
    init(model: AppModel?) { self.model = model }
    var intentModel: AppModel? { model }
    func intentOpenPanel(_ module: Module) { panels.append(module) }
    func intentOpenWindow(_ area: WindowArea) { areas.append(area) }
}

/// Every action Shortcuts and Spotlight list, run through its own `perform()`.
@Suite("App Intents perform", .serialized) @MainActor
struct IntentPerformTests {
    @Test func withoutTheAppEveryIntentSaysSo() async {
        IntentBridge.host = nil
        await #expect(throws: IntentBridge.Failure.notRunning) { _ = try await GetVitalsIntent().perform() }
        let who = WhoIsUsingTheMacIntent(); who.limit = 3
        await #expect(throws: IntentBridge.Failure.notRunning) { _ = try await who.perform() }
        let open = OpenPanelIntent(); open.panel = .cpu
        await #expect(throws: IntentBridge.Failure.notRunning) { _ = try await open.perform() }
        let rewind = RewindIntent(); rewind.minutesAgo = 5
        await #expect(throws: IntentBridge.Failure.notRunning) { _ = try await rewind.perform() }
        await #expect(throws: IntentBridge.Failure.notRunning) { _ = try await ShowUpdatesIntent().perform() }
    }

    @Test func actionsReachTheApp() async throws {
        let host = RecordingHost(model: nil)
        IntentBridge.host = host
        defer { IntentBridge.host = nil }
        for choice in [PanelChoice.overview, .cpu, .memory, .network, .disk, .power, .developer, .ai] {
            let open = OpenPanelIntent(); open.panel = choice
            _ = try await open.perform()
        }
        #expect(host.panels.map(\.rawValue) == ["overview", "cpu", "memory", "network", "disk", "power", "developer", "ai"])
        let rewind = RewindIntent(); rewind.minutesAgo = 15
        _ = try await rewind.perform()
        #expect(host.areas == [.timeline])
        #expect(RewindRequest.shared.take() == 0.75)
        _ = try await ShowUpdatesIntent().perform()
        #expect(host.areas == [.timeline, .packages])
    }

    @Test func everyPanelChoiceIsAModule() {
        let choices: [PanelChoice] = [.overview, .cpu, .memory, .network, .disk, .power, .developer, .ai]
        #expect(Set(choices.map(\.rawValue)) == Set(IntentBridge.moduleIdentifiers))
    }

    /// Answers from a real sampler on this Mac, as the running app would.
    @Test func vitalsAndAppsAnswerFromTheModel() async throws {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "sightglass.test.intents.\(UUID().uuidString)")!)
        let model = AppModel(settings: settings, sampler: Sampler(sources: .system()))
        model.start()
        model.viewerAppeared()
        let host = RecordingHost(model: model)   // the bridge holds its host weakly
        IntentBridge.host = host
        defer { IntentBridge.host = nil; _ = host }
        // A running app has sampled long before a Shortcut asks; wait for the first sample.
        // (CPU is a rate, so it needs the second sample.)
        for _ in 0..<80 where model.snapshot?.cpu.total.value == nil { try await Task.sleep(for: .milliseconds(250)) }
        try #require(model.snapshot?.cpu.total.value != nil, "no CPU sample within 20 s")
        let vitals = try await GetVitalsIntent().perform()
        #expect(vitals.value?.hasPrefix("CPU ") == true, "\(vitals.value ?? "nil")")
        #expect(vitals.value?.contains("memory") == true)
        let who = WhoIsUsingTheMacIntent(); who.limit = 3
        // Owners need two process sweeps; ask again until the model has them.
        var apps: [String] = []
        for _ in 0..<20 where apps.isEmpty {
            apps = (try? await who.perform().value) ?? []
            if apps.isEmpty { try await Task.sleep(for: .milliseconds(500)) }
        }
        #expect(!apps.isEmpty && apps.count <= 3)
        #expect(apps.allSatisfy { $0.contains("CPU") })
    }
}
