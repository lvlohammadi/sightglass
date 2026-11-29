import SightglassEngine
import SwiftUI

/// Reads cluster frequency only while a CPU view is open (it costs about nine times the rest of
/// the fast sample); counted in the engine, so the panel and the detail can both hold it.
struct ClusterFrequencyDemand: ViewModifier {
    var sampler: Sampler
    @State private var held = false

    func body(content: Content) -> some View {
        content
            .onAppear { set(true) }
            .onDisappear { set(false) }
    }

    private func set(_ on: Bool) {
        guard on != held else { return }
        held = on
        let sampler = sampler
        Task { await sampler.setFrequencyActive(on) }
    }
}

extension View {
    /// Asks the engine for cluster frequency while this view is on screen.
    func clusterFrequency(model: AppModel) -> some View {
        modifier(ClusterFrequencyDemand(sampler: model.sampler))
    }
}

/// Reads GPU power only while a view that shows it is open; counted in the engine.
struct GPUPowerDemand: ViewModifier {
    var sampler: Sampler
    @State private var held = false

    func body(content: Content) -> some View {
        content
            .onAppear { set(true) }
            .onDisappear { set(false) }
    }

    private func set(_ on: Bool) {
        guard on != held else { return }
        held = on
        let sampler = sampler
        Task { await sampler.setGPUPowerActive(on) }
    }
}

extension View {
    /// Asks the engine for GPU power while this view is on screen.
    func gpuPower(model: AppModel) -> some View {
        modifier(GPUPowerDemand(sampler: model.sampler))
    }
}

extension Shown {
    /// "P 3.84 · E 2.66 GHz": both clusters' average running frequency, or a dash with the reason.
    static func clusterFrequency(performance: Reading<Double>, efficiency: Reading<Double>) -> Shown {
        func ghz(_ hz: Double) -> String { String(format: "%.2f", hz / 1e9) }
        switch (performance.value, efficiency.value) {
        case (nil, nil):
            return .dash(performance.reason ?? efficiency.reason ?? String(localized: "Not read yet"))
        case let (p, e):
            let text = [p.map { "P \(ghz($0))" } ?? "P —", e.map { "E \(ghz($0))" } ?? "E —"].joined(separator: " · ")
            return Shown(text: text, unit: "GHz", state: performance.isEstimated || efficiency.isEstimated ? .estimated : .measured)
        }
    }
}
