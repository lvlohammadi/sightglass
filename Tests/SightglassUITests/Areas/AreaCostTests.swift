import AppKit
import Darwin
import Foundation
import Observation
import SwiftUI
import Testing
import SightglassEngine
import SightglassHistory
import SightglassInsights
@testable import SightglassUI

/// Only with `SIGHTGLASS_AREA_COST=<seconds>`: hosts each area in a real window over this Mac's
/// recorded history and reports the process's CPU over the stretch, against an idle window.
@MainActor @Suite(.serialized) struct AreaCostTests {
    static var seconds: Double? { ProcessInfo.processInfo.environment["SIGHTGLASS_AREA_COST"].flatMap(Double.init) }

    static func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    }

    /// Shows `view` for `seconds` and returns the share of one core used.
    static func measure<V: View>(_ seconds: Double, _ view: V) async -> Double {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 1_200, height: 860), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ScrollView { view })
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(3))   // first load
        let start = cpu(), clock = ContinuousClock(), t0 = clock.now
        try? await Task.sleep(for: .seconds(seconds))
        let used = cpu() - start
        let elapsed = (clock.now - t0) / .seconds(1)
        window.orderOut(nil)
        return used / elapsed
    }

    @Observable final class Live { var snapshot: Snapshot?; init(_ s: Snapshot?) { snapshot = s } }

    @Test func costOfEachArea() async throws {
        guard let seconds = Self.seconds else { return }
        NSApplication.shared.setActivationPolicy(.accessory)
        let reader = RecordedPreview.reader()
        var lines: [String] = []
        let idle = await Self.measure(seconds, Text("idle").frame(width: 400, height: 300))
        lines.append(String(format: "idle window: %.2f%% of one core", idle * 100))

        let timeline = TimelineViewModel(source: { reader })
        let t = await Self.measure(seconds, TimelineContent(vm: timeline).onAppear { timeline.activate() }.onDisappear { timeline.deactivate() })
        timeline.deactivate()
        lines.append(String(format: "Timeline (1 h, refresh 10 s): %.2f%%", t * 100))

        // Apps: two real snapshots swapped every 2 s, as the engine's sweeps would.
        let sampler = Sampler(sources: .system())
        _ = await sampler.sampleOnce()
        try await Task.sleep(for: .seconds(2))
        let a = await sampler.sampleOnce()
        try await Task.sleep(for: .seconds(2))
        let b = await sampler.sampleOnce()
        let live = Live(a)
        let apps = AppsViewModel(snapshot: { live.snapshot }, history: { reader })
        apps.selection = AppsTable.rows(a.attribution, sort: .cpu, filter: "").first?.id
        let swapper = Task { @MainActor in
            var flip = false
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(2)); flip.toggle(); live.snapshot = flip ? b : a }
        }
        let p = await Self.measure(seconds, AppsContent(vm: apps))
        swapper.cancel()
        lines.append(String(format: "Apps (table re-rendered every 2 s): %.2f%%", p * 100))

        let r = try await InsightsEngine(history: reader ?? InMemoryHistoryPlaceholder.empty).evaluate(.allFindings, at: Date())
        let insights = InsightsViewModel(report: { (r, .ready) }, history: { reader }, persist: false)
        insights.sync()
        let i = await Self.measure(seconds, InsightsContent(vm: insights, openTimeline: { _ in }))
        lines.append(String(format: "Insights (evaluation every 5 min, not in window): %.2f%%; one evaluation %.1f ms wall, %.1f ms CPU, %d queries",
                            i * 100, r.cost.wallSeconds * 1_000, r.cost.processCPUSeconds * 1_000, r.cost.queries))

        let alerts = AlertsViewModel(history: { reader }, persist: false)
        let c0 = Self.cpu()
        await alerts.refreshBacktests()
        let replay = Self.cpu() - c0
        let al = await Self.measure(seconds, AlertsContent(vm: alerts))
        lines.append(String(format: "Alerts: %.2f%%; replaying 5 rules over 7 days %.1f ms CPU", al * 100, replay * 1_000))
        let report = lines.joined(separator: "\n")
        print("AREA COST\n" + report)
        if let folder = AreaRenderer.folder {
            try? report.write(to: folder.appendingPathComponent("area-cost.txt"), atomically: true, encoding: .utf8)
        }
    }
}

enum InMemoryHistoryPlaceholder {
    static let empty = SightglassHistory.InMemoryHistory()
}
