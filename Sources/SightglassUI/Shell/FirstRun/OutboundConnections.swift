import Foundation
import Observation
import SightglassAI

/// Every connection Sightglass may make to another machine, with its switch (PRD §10). All
/// are off except the update check. The modules that make these calls read the switch here
/// before each call.
///
/// Each switch is the one stored value for that connection: the AI panel's provider-status
/// switch and the Codex card's Live limits switch read and write the same keys, so changing
/// either place changes both. Code that must react (the provider-status loop) uses `observe`.
@MainActor @Observable
final class OutboundConnections {
    enum Connection: String, CaseIterable, Identifiable, Sendable {
        case updateCheck, publicAddress, providerStatus, codexLimits
        var id: String { rawValue }

        var defaultOn: Bool { self == .updateCheck }

        var title: String {
            switch self {
            case .updateCheck: String(localized: "Check for updates")
            case .publicAddress: String(localized: "Public address lookup")
            case .providerStatus: String(localized: "AI provider status pages")
            case .codexLimits: String(localized: "Codex live limits")
            }
        }

        /// Where the request goes, in a few words.
        var destination: String {
            switch self {
            case .updateCheck: "api.github.com, " + String(localized: "once a day")
            case .publicAddress: String(localized: "the lookup service you choose")
            case .providerStatus: "status.openai.com, status.claude.com, …"
            case .codexLimits: String(localized: "Codex's server, through the codex command")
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

    /// The stored key. Provider status and Codex live limits keep the keys the AI module reads.
    static func key(_ connection: Connection) -> String {
        switch connection {
        case .providerStatus: AIPanelModel.providerStatusKey
        case .codexLimits: AIUsageSettings.codexCLIKey
        case .updateCheck, .publicAddress: "outbound.\(connection.rawValue)"
        }
    }

    @ObservationIgnored private var observers: [@MainActor (Connection, Bool) -> Void] = []

    /// Calls `handler` after every change made through `set`.
    func observe(_ handler: @escaping @MainActor (Connection, Bool) -> Void) { observers.append(handler) }

    func isOn(_ connection: Connection) -> Bool { states[connection] ?? connection.defaultOn }

    func set(_ connection: Connection, _ on: Bool) {
        guard states[connection] != on else { return }
        states[connection] = on
        defaults.set(on, forKey: Self.key(connection))
        for handler in observers { handler(connection, on) }
    }
}
