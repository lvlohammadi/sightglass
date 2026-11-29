import Foundation
import Observation
import SightglassAI

/// The owner's answer, per coding tool, to "may Sightglass read this tool's usage files?".
///
/// Asked once on the tool's card in the AI view; changed later in Settings › Privacy. Until the
/// owner allows it, the AI module opens none of the tool's files. Stored under the keys the module
/// reads (`AIUsageSettings.localFilesKey`), so both sides see one value.
@MainActor @Observable
final class LocalFileConsent {
    /// The owner's answer.
    enum Answer: Equatable { case notAsked, allowed, declined }

    static let shared = LocalFileConsent()

    private let defaults: UserDefaults
    private(set) var answers: [CodingTool: Answer]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var answers: [CodingTool: Answer] = [:]
        for tool in CodingTool.allCases {
            let stored = defaults.object(forKey: AIUsageSettings.localFilesKey(tool)) as? Bool
            answers[tool] = stored.map { $0 ? .allowed : .declined } ?? .notAsked
        }
        self.answers = answers
    }

    func answer(_ tool: CodingTool) -> Answer { answers[tool] ?? .notAsked }

    func isAllowed(_ tool: CodingTool) -> Bool { answer(tool) == .allowed }

    func set(_ tool: CodingTool, allowed: Bool) {
        answers[tool] = allowed ? .allowed : .declined
        defaults.set(allowed, forKey: AIUsageSettings.localFilesKey(tool))
    }

    /// The question asked on the card, in plain words.
    static func question(_ tool: CodingTool) -> String {
        String(localized: "Read \(tool.displayName)'s usage files on this Mac to show its limits and token counts? Nothing is sent anywhere.")
    }
}
