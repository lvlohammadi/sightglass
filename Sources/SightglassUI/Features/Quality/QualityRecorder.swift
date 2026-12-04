import Foundation
import SightglassEngine
import SightglassHistory
import SightglassNetwork

/// Records internet quality continuously at a low rate (PRD 7.4, 7.7): one probe round every
/// 60 s in Efficient, 30 s in Balanced, 15 s in Detailed, paused in Low Power Mode. Only the
/// probes the user turned on run: the router (local) always, the public target and the DNS
/// lookup only when set in the Network window. Each round becomes latency and loss samples in
/// the history store; each drop becomes a marker on the Timeline.
@MainActor
final class QualityRecorder {
    /// Where rounds and drops are written; the history store in the app, a memory history in tests.
    typealias Write = @Sendable (VitalsSample?, Marker?) async -> Void

    private let monitor: QualityMonitor
    private let write: Write
    private let interval: @MainActor () -> Double
    /// Whether to probe (Settings › History › Background recording). Off by default.
    private let isOn: @MainActor () -> Bool
    private let defaults: UserDefaults
    private var loop: Task<Void, Never>?
    private var writtenDrops = Set<Date>()

    init(write: @escaping Write, interval: @escaping @MainActor () -> Double, isOn: @escaping @MainActor () -> Bool = { true },
         defaults: UserDefaults = .standard, monitor: QualityMonitor? = nil) {
        self.write = write
        self.interval = interval
        self.isOn = isOn
        self.defaults = defaults
        self.monitor = monitor ?? QualityMonitor(settings: QualitySettings(probeRouter: true))
    }

    /// Seconds between rounds for a performance mode.
    static func interval(for mode: PerformanceMode) -> Double {
        switch mode {
        case .efficient: 60
        case .balanced: 30
        case .detailed: 15
        }
    }

    /// The probes the user allowed: router always; the public target and DNS host only when set.
    var settings: QualitySettings {
        QualitySettings(probeRouter: true, publicTarget: defaults.string(forKey: NetworkPanelModel.publicTargetKey),
                        dnsTestHost: defaults.string(forKey: NetworkPanelModel.dnsHostKey), interval: interval(), pauseInLowPowerMode: true)
    }

    func start() {
        guard loop == nil else { return }
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isOn() { await self.round(at: Date()) }
                let seconds = self.interval()
                try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 5))
            }
        }
    }

    func stop() { loop?.cancel(); loop = nil }

    /// One round: probe, then write what came back.
    func round(at now: Date) async {
        await monitor.update(settings)
        guard let round = await monitor.runRound() else { return }
        let report = await monitor.report()
        await write(Self.sample(round, interval: interval()), nil)
        for drop in report.drops where !writtenDrops.contains(drop.start) {
            // A drop is written once it ends, with its length.
            guard let end = drop.end else { continue }
            writtenDrops.insert(drop.start)
            let reach = drop.routerReachable == true ? String(localized: "router answered") : String(localized: "router did not answer")
            await write(nil, Marker(time: drop.start, kind: .drop, value: end.timeIntervalSince(drop.start),
                                    detail: String(localized: "Internet dropped for \(Format.duration(seconds: end.timeIntervalSince(drop.start))) · \(reach)")))
        }
    }

    /// Latency and loss of one round as samples; a probe without a reply is a loss, never a 0 ms latency.
    static func sample(_ round: QualityRound, interval: Double) -> VitalsSample? {
        var values: [SeriesValue] = []
        if let rtt = round.router?.roundTrip { values.append(SeriesValue(.routerLatency, Int64((rtt * 1e6).rounded()))) }
        // A request the network would not carry is a lost probe, as the report counts it; only a
        // probe that could not be made at all is left out.
        if let target = round.publicTarget, !target.wasNotProbed {
            if let rtt = target.roundTrip { values.append(SeriesValue(.internetLatency, Int64((rtt * 1e6).rounded()))) }
            values.append(SeriesValue(.internetLoss, target.roundTrip == nil ? 1_000_000 : 0))
        }
        guard !values.isEmpty else { return nil }
        return VitalsSample(time: round.at, durationNanoseconds: Int64(max(1, interval) * 1e9), values: values)
    }
}
