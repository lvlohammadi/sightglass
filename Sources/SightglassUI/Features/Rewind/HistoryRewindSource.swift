import Foundation
import SightglassEngine
import SightglassHistory

/// Rewind frames from recorded history: one `replayFrames` read per page.
struct HistoryRewindSource: RewindSource {
    let reader: any HistoryQuerying
    /// Cores on this Mac, to turn cores busy into a share of all cores.
    let cores: Int

    static let series: [SeriesDescriptor] = [.cpuTotal, .memoryUsed, .systemEnergy, .networkIn]

    func hasHistory(in range: DateInterval) async throws -> Bool {
        try await reader.hasHistory(in: range)
    }

    func frames(in range: DateInterval) async throws -> [RewindFrame] {
        try await reader.replayFrames(series: Self.series, measures: [.cpuTime], in: range, step: 1, top: 5)
            .map { Self.frame($0, cores: cores) }
    }

    static func frame(_ replay: ReplayFrame, cores: Int) -> RewindFrame {
        func reading<T>(_ key: SeriesKey, _ map: (Double) -> T) -> Reading<T> {
            guard let point = replay.values[key] else { return .unavailable(String(localized: "Not recorded at this moment")) }
            return point.estimated ? .estimated(map(point.average)) : .measured(map(point.average))
        }
        let owners = (replay.rankings[.cpuTime]?.owners ?? []).map {
            RewindOwner(id: "\($0.owner.id.kind.rawValue):\($0.owner.id.key)", name: $0.owner.name, cores: $0.value)
        }
        return RewindFrame(time: replay.start, width: replay.width,
                           cpu: reading(SeriesDescriptor.cpuTotal.key) { $0 / Double(max(1, cores)) },
                           memoryUsedBytes: reading(SeriesDescriptor.memoryUsed.key) { UInt64(max(0, $0.rounded())) },
                           powerWatts: reading(SeriesDescriptor.systemEnergy.key) { $0 },
                           networkInBytesPerSecond: reading(SeriesDescriptor.networkIn.key) { $0 },
                           owners: owners)
    }
}

/// A source for when recorded history cannot be opened: Rewind shows the reason.
struct UnavailableRewindSource: RewindSource {
    let reason: String
    func hasHistory(in range: DateInterval) async throws -> Bool { throw StoreError.unavailable(reason) }
    func frames(in range: DateInterval) async throws -> [RewindFrame] { throw StoreError.unavailable(reason) }
}

extension RewindModel {
    /// Rewind over the app's recorded history.
    static func recorded(_ model: AppModel) -> RewindModel {
        model.historyStore.open()
        let cores = model.snapshot?.machine.coreCount ?? ProcessInfo.processInfo.activeProcessorCount
        guard let reader = model.historyStore.reader else {
            return RewindModel(source: UnavailableRewindSource(reason: String(localized: "No recorded history yet")))
        }
        return RewindModel(source: HistoryRewindSource(reader: reader, cores: cores))
    }
}
