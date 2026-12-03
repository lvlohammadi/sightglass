import Foundation
import Observation
import SightglassEngine

/// What battery impact is computed from: measured system power, the battery's own time
/// remaining, and each owner's power.
struct BatteryImpactInput: Sendable, Equatable {
    struct OwnerPower: Sendable, Equatable {
        var id: OwnerID
        var name: String
        var watts: Reading<Double>
    }

    var onBattery: Reading<Bool>
    var systemWatts: Reading<Double>
    var timeRemainingSeconds: Reading<Double>
    var owners: [OwnerPower]
}

/// One owner's cost in battery time.
struct BatteryImpactRow: Sendable, Equatable, Identifiable {
    var id: OwnerID
    var name: String
    /// Minutes of battery its current draw costs. Always an estimate.
    var minutes: Double
    var share: Double
}

/// Battery impact (DESIGN 15.7): each owner's share of measured system power, as the battery
/// time its draw is costing. With battery time T at system power P, an owner drawing p costs
/// T·p / (P − p): the time the battery would last longer without it. Always an estimate (≈),
/// and hidden on mains power or when system power or the battery's estimate is unavailable.
enum BatteryImpact {
    enum Result: Sendable, Equatable {
        case shown([BatteryImpactRow])
        case hidden(reason: String)
    }

    static func compute(_ input: BatteryImpactInput, limit: Int = 8) -> Result {
        guard let onBattery = input.onBattery.value else { return .hidden(reason: input.onBattery.reason ?? String(localized: "Power source unknown")) }
        guard onBattery else { return .hidden(reason: String(localized: "On mains power")) }
        guard let power = input.systemWatts.value, power > 0 else {
            return .hidden(reason: input.systemWatts.reason ?? String(localized: "System power is not reported"))
        }
        guard let remaining = input.timeRemainingSeconds.value, remaining > 0 else {
            return .hidden(reason: input.timeRemainingSeconds.reason ?? String(localized: "The battery has not estimated its time yet"))
        }
        let rows = input.owners.compactMap { owner -> BatteryImpactRow? in
            guard let watts = owner.watts.value, watts > 0, watts < power else { return nil }
            let seconds = remaining * watts / (power - watts)
            return BatteryImpactRow(id: owner.id, name: owner.name, minutes: seconds / 60, share: watts / power)
        }
        .sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.name < $1.name }
        return .shown(Array(rows.prefix(limit)))
    }

    /// "≈ 38 m" and "≈ 1 h 12 m", but "<1 m" alone: one qualifier at a time.
    static func marked(minutes: Double) -> String {
        Int(minutes.rounded()) < 1 ? text(minutes: minutes) : "≈ " + text(minutes: minutes)
    }

    /// The app's one duration style: "38 m", "1 h 12 m", "2 h", "<1 m".
    static func text(minutes: Double) -> String {
        let rounded = Int(minutes.rounded())
        if rounded < 1 { return "<1 m" }
        return Format.duration(seconds: Double(rounded) * 60)
    }
}

/// Where battery impact reads its input; the app model in the app, fixed input in previews.
@MainActor
protocol BatteryImpactSource: AnyObject {
    var batteryImpactInput: BatteryImpactInput? { get }
}

/// Recomputes from the source each time a view reads it, so it follows the live snapshot.
@MainActor @Observable
final class BatteryImpactModel {
    @ObservationIgnored private let source: any BatteryImpactSource
    var limit = 8

    init(source: any BatteryImpactSource) { self.source = source }

    var result: BatteryImpact.Result {
        guard let input = source.batteryImpactInput else { return .hidden(reason: String(localized: "Waiting for the first sample")) }
        return BatteryImpact.compute(input, limit: limit)
    }

    /// One owner's cost, for a row in another list; nil when hidden or not drawing power.
    func minutes(for owner: OwnerID) -> Double? {
        guard case .shown(let rows) = result else { return nil }
        return rows.first { $0.id == owner }?.minutes
    }
}
