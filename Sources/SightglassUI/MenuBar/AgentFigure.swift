import SightglassDeveloper

/// The Developer item's own figure: how many coding-agent sessions run, and how many of
/// them wait for the user. Comes from the developer store, not the system snapshot.
struct AgentFigure: Equatable, Sendable {
    var running: Int
    var waiting: Int

    init(running: Int, waiting: Int) {
        self.running = running
        self.waiting = waiting
    }

    /// Counts `sessions`; a session waits when its activity reads as waiting.
    init(_ sessions: [AgentSession]) {
        running = sessions.count
        waiting = sessions.filter { $0.activity.value == .waiting }.count
    }
}

/// The latest agent figure for the menu bar. The status bar sets it from the developer
/// store before each redraw; nil until the store has read once, so the cell shows "—".
@MainActor
enum AgentFigureFeed {
    static var current: AgentFigure?
}
