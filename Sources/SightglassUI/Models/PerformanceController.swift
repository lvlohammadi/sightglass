import Foundation
import Observation
import SightglassEngine

/// Keeps the engine's plan in step with the performance mode, what is on screen and the
/// power state. The decision itself is `PerformancePolicy.plan`; this only gathers its inputs
/// and applies the result when it changes.
///
/// A panel's feeds stay at full rate for `linger` after it closes, so closing and reopening a
/// panel does not restart its rates from nothing.
@MainActor
final class PerformanceController {
    static let linger: Duration = .seconds(10)

    private let model: AppModel
    private let openPanels: @MainActor () -> Set<Module>
    private(set) var applied: SamplingPlan?
    private(set) var power = PowerConditions.normal
    /// Feeds of views closed within the linger time.
    private var lingering: Set<Feed> = []
    private var lingerTask: Task<Void, Never>?
    private var lastVisible: Set<Feed> = []
    private var observers: [NSObjectProtocol] = []

    init(model: AppModel, openPanels: @escaping @MainActor () -> Set<Module>) {
        self.model = model
        self.openPanels = openPanels
        let center = NotificationCenter.default
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.update() }
            })
        }
        observe()
    }

    /// Re-plans whenever an input changes. Snapshots are not observed: they arrive every tick
    /// and only their power source matters, which the model publishes as its own property.
    private func observe() {
        withObservationTracking {
            let settings = model.settings
            _ = settings.performanceMode
            _ = settings.items
            _ = settings.glyphOnly
            _ = ScreenDemand.styleFeeds(settings)   // menu bar styles (DESIGN.md 16.2)
            _ = settings.menuBarRefresh
            _ = UpdateRates.shared.minimums
            _ = model.windowShowing
            _ = model.onBattery
            _ = model.isPaused
            _ = openPanels()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.update()
                self?.observe()
            }
        }
        update()
    }

    func update() {
        let info = ProcessInfo.processInfo
        power = PowerConditions(onBattery: model.onBattery, lowPowerMode: info.isLowPowerModeEnabled,
                                thermalPressure: info.thermalState == .serious || info.thermalState == .critical)
        let settings = model.settings
        var demand = ScreenDemand.demand(settings, openPanels: openPanels(), windowShowing: model.windowShowing)
        // Views that just closed keep their feeds live a little longer.
        let dropped = lastVisible.subtracting(demand.visible)
        lastVisible = demand.visible
        if !dropped.isEmpty {
            lingering.formUnion(dropped)
            lingerTask?.cancel()
            lingerTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.linger)
                guard !Task.isCancelled, let self else { return }
                self.lingering = []
                self.update()
            }
        }
        demand.visible.formUnion(lingering)
        let plan = UpdateRates.shared.apply(to: PerformancePolicy.plan(mode: settings.performanceMode, power: power, demand: demand))
        guard plan != applied else { return }
        applied = plan
        model.apply(plan: plan)
    }

    /// The mode in effect, after stepping toward Efficient for battery, Low Power Mode or heat.
    var effectiveMode: PerformanceMode {
        PerformancePolicy.effectiveMode(model.settings.performanceMode, power: power)
    }
}

extension ScreenDemand {
    /// The demand for these settings. The combined item's values are its styled cells
    /// (`styleFeeds`), not the older three-value setting: that one can no longer be edited, so
    /// its stored default (CPU, memory, download) kept the network feed demanded after the
    /// network cell was removed from the item.
    @MainActor static func demand(_ settings: AppSettings, openPanels: Set<Module>, windowShowing: Bool) -> Demand {
        var out = Self.demand(enabled: settings.enabledModules, combined: [], glyphOnly: settings.glyphOnly,
                              menuBarRefresh: settings.effectiveMenuBarRefresh, openPanels: openPanels, windowShowing: windowShowing)
        out.menuBar.formUnion(Self.styleFeeds(settings))
        return out
    }
}
