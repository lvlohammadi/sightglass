import Foundation
import SightglassEngine
import SightglassHistory

/// History for gallery renders: an in-memory store filled with a fixed, made-up hour. Every
/// query waits for the fill, so a view's first load already sees it.
struct PreviewHistory: HistoryQuerying {
    let ready: Task<InMemoryHistory, Never>

    /// An hour ending at `end`: two busy apps, a build agent, a sleep gap, launches, a finding.
    static func hour(ending end: Date) -> PreviewHistory {
        PreviewHistory(ready: Task { await fill(end: end) })
    }

    static let owners = [
        Owner(id: OwnerID(kind: .app, key: "com.apple.dt.Xcode"), name: "Xcode"),
        Owner(id: OwnerID(kind: .agentSession, key: "claude"), name: "Claude Code"),
        Owner(id: OwnerID(kind: .app, key: "com.spotify.client"), name: "Spotify"),
        Owner(id: OwnerID(kind: .containerRuntime, key: "docker"), name: "Docker"),
        Owner(id: OwnerID(kind: .app, key: "com.apple.Safari"), name: "Safari"),
    ]

    private static func fill(end: Date) async -> InMemoryHistory {
        let h = InMemoryHistory()
        let start = end.addingTimeInterval(-3_600)
        let gib = 1_073_741_824.0
        for i in stride(from: 0, to: 3_600, by: 15) {
            let m = Double(i) / 60
            if (34..<41).contains(m) { continue }   // asleep
            let t = start.addingTimeInterval(Double(i) + 14.75)
            let build = (12..<26).contains(m) ? 3.2 + sin(m) * 0.6 : 0.15
            let agent = (8..<31).contains(m) || m > 48 ? 0.9 + cos(m * 1.7) * 0.3 : 0.05
            let rates = [build, agent, 1.1 + sin(m / 3) * 0.1, 0.25, 0.3 + abs(sin(m / 5)) * 0.4]
            let total = rates.reduce(0, +) + 0.6
            let d: Int64 = 15_000_000_000
            await h.record(VitalsSample(time: t, durationNanoseconds: d, values: [
                SeriesValue(.cpuTotal, Int64(total * 15e9)),
                SeriesValue(.memoryUsed, Int64((11.5 + m / 30 + (build > 1 ? 2.5 : 0)) * gib)),
                SeriesValue(.swapUsed, Int64((m > 20 ? 1.4 + (m - 20) / 60 : 1.2) * gib)),
                SeriesValue(.systemEnergy, Int64((6 + total * 3.4) * 15e9)),
                SeriesValue(.networkIn, Int64((m > 44 && m < 50 ? 4_000_000 : 60_000) * 15.0)),
                SeriesValue(.networkOut, Int64(15_000 * 15.0)),
                SeriesValue(.cpuTemperature, Int64((52 + total * 6.5) * 1_000)),
                SeriesValue(.memoryPressure, build > 3 ? 1 : 0),
                SeriesValue(.thermalPressure, total > 5.4 ? 1 : 0),
            ]))
            let readings = zip(owners, rates).map { owner, rate in
                OwnerReading(owner: owner, values: [.cpuTime: OwnerValue(Int64(rate * 15e9)), .energy: OwnerValue(Int64(rate * 3.4 * 15e9)),
                                                    .memory: OwnerValue(Int64((owner.name == "Xcode" ? 3.4 : 0.9) * gib))])
            }
            await h.record(UsageSample(time: t, durationNanoseconds: d, owners: readings))
        }
        await h.recordGap(Gap(start: start.addingTimeInterval(34 * 60), end: start.addingTimeInterval(41 * 60), reason: .sleep))
        await h.addMarker(Marker(time: start.addingTimeInterval(12 * 60), kind: .launch, owner: owners[0]))
        await h.addMarker(Marker(time: start.addingTimeInterval(14 * 60), kind: .spike, series: "cpu.total", owner: owners[0], value: 4.1))
        await h.addMarker(Marker(time: start.addingTimeInterval(22 * 60), kind: .finding, detail: "Memory pressure reached warning"))
        await h.flush()
        return h
    }

    func series(_ d: SeriesDescriptor, in r: DateInterval, step: TimeInterval) async throws -> SeriesResult {
        try await ready.value.series(d, in: r, step: step)
    }
    func stackedOwners(_ m: OwnerMeasure, in r: DateInterval, step: TimeInterval, top: Int) async throws -> StackedOwners {
        try await ready.value.stackedOwners(m, in: r, step: step, top: top)
    }
    func ranking(_ m: OwnerMeasure, at t: Date, limit: Int) async throws -> OwnerRanking? {
        try await ready.value.ranking(m, at: t, limit: limit)
    }
    func totals(_ d: SeriesDescriptor, in r: DateInterval) async throws -> SeriesTotals { try await ready.value.totals(d, in: r) }
    func ownerTotals(_ m: OwnerMeasure, in r: DateInterval, limit: Int) async throws -> OwnerTotals {
        try await ready.value.ownerTotals(m, in: r, limit: limit)
    }
    func markers(in r: DateInterval, kinds: Set<MarkerKind>) async throws -> [Marker] { await ready.value.markers(in: r, kinds: kinds) }
    func gaps(in r: DateInterval) async throws -> [Gap] { await ready.value.gaps(in: r) }
    func baseline(_ s: BaselineSubject, window: BaselineWindow, asOf: Date, timeZone: TimeZone) async throws -> Baseline {
        try await ready.value.baseline(s, window: window, asOf: asOf, timeZone: timeZone)
    }
    func sustained(_ s: BaselineSubject, above threshold: Double, minutes: Double, in r: DateInterval) async throws -> SustainedRun? {
        try await ready.value.sustained(s, above: threshold, minutes: minutes, in: r)
    }
    func receipt(_ s: ReceiptSubject, in r: DateInterval) async throws -> SightglassHistory.Receipt { try await ready.value.receipt(s, in: r) }
    func replayFrames(series: [SeriesDescriptor], measures: [OwnerMeasure], in r: DateInterval, step: TimeInterval,
                      top: Int) async throws -> [ReplayFrame] {
        try await ready.value.replayFrames(series: series, measures: measures, in: r, step: step, top: top)
    }
}

/// The app's own recorded history, opened read-only, for renders of real data.
enum RecordedPreview {
    static func reader() -> (any HistoryQuerying)? { try? HistoryReader(configuration: HistoryConfiguration()) }
}
