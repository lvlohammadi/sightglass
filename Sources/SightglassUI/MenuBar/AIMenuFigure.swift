import Foundation
import SightglassAI
import SightglassEngine

/// What the AI menu bar item shows: the used share of the coding-tool limit nearest to running
/// out when one is known and current, else the number of running coding agents, else the glyph only.
///
/// Built from what the AI and Developer stores last read; the menu bar never starts a read of
/// its own, so a figure appears once those views have read something.
enum AIMenuFigure: Equatable {
    /// 0…1 used, of the limit with the most used.
    case limit(Double)
    /// Coding agents running now.
    case agents(Int)
    /// Nothing known: the glyph alone.
    case none

    /// The figure the status items draw now; set by the status bar before each redraw.
    @MainActor static var current: AIMenuFigure = .none

    /// A limit figure older than this is not shown.
    static let limitMaxAge: TimeInterval = 15 * 60
    /// A running-agent count older than this is not shown.
    static let agentsMaxAge: TimeInterval = 60

    /// The figure from the stores' latest values.
    static func make(ai: AISnapshot?, agents: Int?, agentsReadAt: Date?, now: Date) -> AIMenuFigure {
        let shares = (ai?.usage ?? []).filter(\.installed).flatMap(\.limits).compactMap { w -> Double? in
            guard let used = w.used.current.value, let asOf = w.used.asOf,
                  now.timeIntervalSince(asOf) <= limitMaxAge, (w.resetsAt ?? .distantFuture) > now else { return nil }
            return used
        }
        if let nearest = shares.max() { return .limit(nearest) }
        if let ai, now.timeIntervalSince(ai.takenAt) <= agentsMaxAge, !ai.agents.isEmpty { return .agents(ai.agents.count) }
        if let agents, agents > 0, let at = agentsReadAt, now.timeIntervalSince(at) <= agentsMaxAge { return .agents(agents) }
        return .none
    }

    /// The cell's text and tone.
    func cell(label: String) -> StatusContent.Cell {
        switch self {
        case .limit(let used):
            var c = StatusContent.Cell(label: label, value: Format.percent(used) + "%")
            if used >= 0.9 { c.tone = .crit } else if used >= 0.75 { c.tone = .warn }
            return c
        case .agents(let n):
            return StatusContent.Cell(label: label, value: "\(n)")
        case .none:
            return StatusContent.Cell(label: label, value: "", tone: .normal)
        }
    }

    /// The level a ring or dot shows.
    var level: Double? {
        if case .limit(let used) = self { return used }
        return nil
    }

    /// For VoiceOver.
    var phrase: String {
        switch self {
        case .limit(let used): "coding-tool limit \(Format.percent(used)) percent used"
        case .agents(let n): n == 1 ? "1 coding agent running" : "\(n) coding agents running"
        case .none: ""
        }
    }
}
