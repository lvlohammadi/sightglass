import Foundation
import SightglassAI
import SightglassEngine

/// The AI item's own figure, in the same way as the Developer item's `AgentFigure`: the used
/// share of the coding-tool limit nearest to running out when one is known and current, else the
/// number of running coding agents, else nothing (the glyph alone).
enum AIFigure: Equatable, Sendable {
    /// 0…1 used, of the limit with the most used.
    case limit(Double)
    /// Coding agents running now.
    case agents(Int)
    /// Nothing known.
    case none

    /// A limit figure older than this is not shown.
    static let limitMaxAge: TimeInterval = 15 * 60

    /// From the AI store's latest read and the developer store's agent figure.
    init(ai: AISnapshot?, agents: AgentFigure?, now: Date) {
        let shares = (ai?.usage ?? []).filter(\.installed).flatMap(\.limits).compactMap { w -> Double? in
            guard let used = w.used.current.value, let asOf = w.used.asOf,
                  now.timeIntervalSince(asOf) <= Self.limitMaxAge, (w.resetsAt ?? .distantFuture) > now else { return nil }
            return used
        }
        if let nearest = shares.max() { self = .limit(nearest) } else if let agents, agents.running > 0 { self = .agents(agents.running) } else { self = .none }
    }
}

/// The latest AI figure for the menu bar. The status bar sets it before each redraw while an AI
/// cell is shown; nil until then, so the cell shows "—".
@MainActor
enum AIFigureFeed {
    static var current: AIFigure?
    /// True while an enabled provider's status page reports an incident or degraded service
    /// (provider status is off by default, so this stays false until the owner turns it on).
    static var incident = false
}
