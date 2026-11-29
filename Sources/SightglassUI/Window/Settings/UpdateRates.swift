import Foundation
import Observation
import SightglassEngine

/// How often each module may be read, chosen per module in Settings › Performance. "Auto"
/// leaves the interval to the performance mode; a number is the shortest interval, so a
/// choice can only slow a module down (and save energy), never read it faster than the mode.
@MainActor @Observable
final class UpdateRates {
    /// A module as Settings lists it, with the engine feeds it covers.
    enum Group: String, CaseIterable, Identifiable, Sendable {
        case cpu, memory, gpu, network, disk, power, processes

        var id: String { rawValue }

        var feeds: [Feed] {
            switch self {
            case .cpu: [.cpu]
            case .memory: [.memory]
            case .gpu: [.gpu]
            case .network: [.network]
            case .disk: [.diskIO, .diskSpace]
            case .power: [.sensors, .battery]
            case .processes: [.processes]
            }
        }

        var title: String {
            switch self {
            case .cpu: String(localized: "CPU")
            case .memory: String(localized: "Memory")
            case .gpu: String(localized: "GPU")
            case .network: String(localized: "Network")
            case .disk: String(localized: "Disk")
            case .power: String(localized: "Power and heat")
            case .processes: String(localized: "Apps and processes")
            }
        }
    }

    /// The choices offered: automatic (nil) or at most every 1, 2, 5, 10 or 30 seconds.
    static let choices: [Double?] = [nil, 1, 2, 5, 10, 30]
    static let shared = UpdateRates()

    private let defaults: UserDefaults
    private(set) var minimums: [Group: Double] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for group in Group.allCases {
            let value = defaults.double(forKey: Self.key(group))
            if value > 0 { minimums[group] = value }
        }
    }

    static func key(_ group: Group) -> String { "updateRate.\(group.rawValue)" }

    func minimum(_ group: Group) -> Double? { minimums[group] }

    func set(_ group: Group, _ seconds: Double?) {
        minimums[group] = seconds
        if let seconds { defaults.set(seconds, forKey: Self.key(group)) } else { defaults.removeObject(forKey: Self.key(group)) }
    }

    /// The plan with each chosen minimum applied. Feeds the plan does not read stay unread.
    func apply(to plan: SamplingPlan) -> SamplingPlan { Self.apply(minimums, to: plan) }

    static func apply(_ minimums: [Group: Double], to plan: SamplingPlan) -> SamplingPlan {
        var plan = plan
        for (group, minimum) in minimums {
            for feed in group.feeds {
                if let interval = plan.intervals[feed] { plan.intervals[feed] = max(interval, minimum) }
            }
        }
        return plan
    }
}
