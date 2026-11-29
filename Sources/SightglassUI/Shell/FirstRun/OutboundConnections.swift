import Foundation
import Observation

/// Every connection Sightglass may make to another machine, with its switch (PRD §10). All
/// are off except the update check. The modules that make these calls read the switch here
/// before each call.
///
/// Hook in: the stores that call out read `OutboundConnections.shared.isOn(.publicAddress)` and
/// so on; `FirstRunView` and Settings show `OutboundConnectionsList(connections: .shared)`.
@MainActor @Observable
final class OutboundConnections {
    enum Connection: String, CaseIterable, Identifiable, Sendable {
        case updateCheck, publicAddress, providerStatus, codingToolLimits
        var id: String { rawValue }

        var defaultOn: Bool { self == .updateCheck }

        var title: String {
            switch self {
            case .updateCheck: String(localized: "Check for updates")
            case .publicAddress: String(localized: "Public address lookup")
            case .providerStatus: String(localized: "AI provider status pages")
            case .codingToolLimits: String(localized: "Coding-tool limits")
            }
        }

        /// Where the request goes, in a few words.
        var destination: String {
            switch self {
            case .updateCheck: "api.github.com, " + String(localized: "once a day")
            case .publicAddress: String(localized: "the lookup service you choose")
            case .providerStatus: "status.openai.com, status.claude.com, …"
            case .codingToolLimits: String(localized: "each tool's own service, after sign-in")
            }
        }
    }

    static let shared = OutboundConnections()

    private let defaults: UserDefaults
    private(set) var states: [Connection: Bool]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var states: [Connection: Bool] = [:]
        for connection in Connection.allCases {
            let key = Self.key(connection)
            states[connection] = defaults.object(forKey: key) == nil ? connection.defaultOn : defaults.bool(forKey: key)
        }
        self.states = states
    }

    static func key(_ connection: Connection) -> String { "outbound.\(connection.rawValue)" }

    func isOn(_ connection: Connection) -> Bool { states[connection] ?? connection.defaultOn }

    func set(_ connection: Connection, _ on: Bool) {
        states[connection] = on
        defaults.set(on, forKey: Self.key(connection))
    }
}
