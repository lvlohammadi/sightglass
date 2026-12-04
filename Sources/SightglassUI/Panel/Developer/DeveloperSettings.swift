import Foundation
import SightglassDeveloper

/// The Developer panel's sections as Settings › Developer lists them. Four are the sections
/// Settings › Menu bar › Module panels already keeps (`PanelSection`); work units are the fifth.
enum DeveloperSection: String, CaseIterable, Identifiable, Sendable {
    case agents, worktrees, containers, ports, workUnits

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: String(localized: "Agents")
        case .worktrees: String(localized: "Worktrees")
        case .containers: String(localized: "Containers")
        case .ports: String(localized: "Listening ports")
        case .workUnits: String(localized: "Builds and tests")
        }
    }

    /// The module-panel section this is, or nil for work units, which that setting does not know.
    var panelSection: PanelSection? {
        switch self {
        case .agents: return PanelSection.agents
        case .worktrees: return PanelSection.worktrees
        case .containers: return PanelSection.containers
        case .ports: return PanelSection.ports
        case .workUnits: return nil
        }
    }

    init?(panel: PanelSection) {
        guard let match = DeveloperSection.allCases.first(where: { $0.panelSection == panel }) else { return nil }
        self = match
    }

    /// Rows the panel shows before "N more" when nothing was chosen: the limits the panel always
    /// had (0 is every row; agents were never cut short). Work units had no list before.
    var defaultRowLimit: Int {
        switch self {
        case .agents: 0
        case .worktrees, .containers: 6
        case .ports: 12
        case .workUnits: 5
        }
    }
}

/// How the worktrees are ordered, in the panel and in the area's table.
enum WorktreeOrder: String, CaseIterable, Identifiable, Sendable {
    /// As the scan lists them: by repository, the main worktree first, then by path.
    case repository
    /// Worktrees with something running first, then those with changes.
    case activity
    case name
    /// Largest on disk first; an unmeasured size goes last.
    case size
    /// Most changed files first; an unread count goes last.
    case changes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .repository: String(localized: "Repository")
        case .activity: String(localized: "Activity")
        case .name: String(localized: "Name")
        case .size: String(localized: "Size")
        case .changes: String(localized: "Changes")
        }
    }

    /// `worktrees` in this order. `busy` holds the paths with a running process or agent session.
    /// Worktrees that compare equal keep the scan's order.
    func sorted(_ worktrees: [Worktree], busy: Set<String> = []) -> [Worktree] {
        func ordered(_ before: (Worktree, Worktree) -> Bool?) -> [Worktree] {
            worktrees.enumerated().sorted { a, b in before(a.element, b.element) ?? (a.offset < b.offset) }.map(\.element)
        }
        /// Larger first; a missing value after every value; nil when the two are level.
        func larger<T: Comparable>(_ a: T?, _ b: T?) -> Bool? {
            guard let x = a else { return b == nil ? nil : false }
            guard let y = b else { return true }
            return x == y ? nil : x > y
        }
        switch self {
        case .repository:
            return worktrees
        case .activity:
            func rank(_ w: Worktree) -> Int {
                if busy.contains(w.path) || !w.activity.processes.isEmpty { return 0 }
                return (w.changedFiles.value ?? 0) > 0 ? 1 : 2
            }
            return ordered { a, b in rank(a) == rank(b) ? nil : rank(a) < rank(b) }
        case .name:
            return ordered { a, b in
                let order = a.title.localizedCaseInsensitiveCompare(b.title)
                return order == .orderedSame ? nil : order == .orderedAscending
            }
        case .size:
            return ordered { a, b in larger(a.size.value, b.size.value) }
        case .changes:
            return ordered { a, b in larger(a.changedFiles.value, b.changedFiles.value) }
        }
    }
}

/// The owner's choices for the Developer module (Settings › Developer). Every default is what
/// the module did before the setting existed.
struct DeveloperSettings: Equatable, Sendable {
    /// Whether the panel shows builds and test runs.
    var showsWorkUnits = true
    /// Where builds and tests sit among the panel's five sections: 0 first, 4 last.
    var workUnitsIndex = DeveloperSettings.lastIndex
    /// Rows shown per section before "N more"; a section not named here uses its default.
    var rowLimits: [DeveloperSection: Int] = [:]
    var worktreeOrder: WorktreeOrder = .repository
    /// Leaves clean, idle worktrees out of the panel; they are counted in one row instead.
    var hidesCleanWorktrees = false
    /// A clean, idle worktree whose last commit is older than this many days is marked stale.
    var staleWorktreeDays = DeveloperSettings.defaultStaleWorktreeDays
    /// An agent session waiting longer than this many minutes needs attention.
    var agentWaitingMinutes = DeveloperSettings.defaultAgentWaitingMinutes

    static let lastIndex = DeveloperSection.allCases.count - 1
    /// The choices offered for rows per section; 0 is every row.
    static let rowLimitChoices = [3, 5, 6, 12, 24, 0]
    static let staleWorktreeDayChoices = [7, 14, 30, 60, 90]
    static let defaultStaleWorktreeDays = 30
    static let agentWaitingMinuteChoices = [5, 10, 15, 30, 60]
    static let defaultAgentWaitingMinutes = 10

    func rowLimit(_ section: DeveloperSection) -> Int { rowLimits[section] ?? section.defaultRowLimit }

    /// Sets a section's limit; its default is not stored, so it follows a later change of the default.
    mutating func setRowLimit(_ section: DeveloperSection, _ limit: Int) {
        rowLimits[section] = limit == section.defaultRowLimit ? nil : limit
    }

    /// The stale age in seconds.
    var staleWorktreeAge: TimeInterval { TimeInterval(staleWorktreeDays) * 86_400 }
    /// The waiting threshold in seconds.
    var agentWaitingThreshold: TimeInterval { TimeInterval(agentWaitingMinutes) * 60 }

    // MARK: The panel's sections

    /// One row of the section list: a section and whether the panel shows it.
    struct SectionEntry: Equatable, Identifiable, Sendable {
        var section: DeveloperSection
        var shown: Bool
        var id: String { section.rawValue }
    }

    /// The panel's five sections in order: the four that Settings › Menu bar › Module panels
    /// keeps (`base`, which stays their one store), with builds and tests put in at its place.
    func panelEntries(base: PanelSections) -> [SectionEntry] {
        var entries: [SectionEntry] = []
        for entry in base.merged(.developer).entries {
            if let section = DeveloperSection(panel: entry.section) { entries.append(SectionEntry(section: section, shown: entry.shown)) }
        }
        entries.insert(SectionEntry(section: .workUnits, shown: showsWorkUnits), at: min(max(workUnitsIndex, 0), entries.count))
        return entries
    }

    /// The sections the panel shows, in order.
    func panelLayout(base: PanelSections) -> [DeveloperSection] {
        panelEntries(base: base).filter(\.shown).map(\.section)
    }

    /// Moves `section` one place up (`offset` -1) or down (+1) in the list of five. Builds and
    /// tests move here; the other four move in `base`, where the module panels keep their order.
    mutating func move(_ section: DeveloperSection, by offset: Int, base: inout PanelSections) {
        let entries = panelEntries(base: base)
        guard let from = entries.firstIndex(where: { $0.section == section }) else { return }
        let to = from + (offset < 0 ? -1 : 1)
        guard offset != 0, entries.indices.contains(to) else { return }
        if section == .workUnits {
            workUnitsIndex = to
        } else if entries[to].section == .workUnits {
            workUnitsIndex = from
        } else if let panel = section.panelSection {
            var merged = base.merged(.developer)
            merged.move(panel, by: offset < 0 ? -1 : 1)
            base = merged
        }
    }

    /// Shows or hides `section` in the panel.
    mutating func setShown(_ section: DeveloperSection, _ shown: Bool, base: inout PanelSections) {
        guard let panel = section.panelSection else { showsWorkUnits = shown; return }
        var merged = base.merged(.developer)
        merged.setShown(panel, shown)
        base = merged
    }

    // MARK: Stored in the app's defaults

    static let showsWorkUnitsKey = "developer.showsWorkUnits"
    static let workUnitsIndexKey = "developer.workUnitsIndex"
    static let worktreeOrderKey = "developer.worktreeOrder"
    static let hidesCleanWorktreesKey = "developer.hidesCleanWorktrees"
    static let staleWorktreeDaysKey = "developer.staleWorktreeDays"
    static let agentWaitingMinutesKey = "developer.agentWaitingMinutes"
    static func rowLimitKey(_ section: DeveloperSection) -> String { "developer.rowLimit.\(section.rawValue)" }

    /// The stored choices; anything missing, or not among the choices offered, is its default.
    init(defaults: UserDefaults) {
        if defaults.object(forKey: Self.showsWorkUnitsKey) != nil { showsWorkUnits = defaults.bool(forKey: Self.showsWorkUnitsKey) }
        if defaults.object(forKey: Self.workUnitsIndexKey) != nil {
            let index = defaults.integer(forKey: Self.workUnitsIndexKey)
            workUnitsIndex = (0...Self.lastIndex).contains(index) ? index : Self.lastIndex
        }
        for section in DeveloperSection.allCases where defaults.object(forKey: Self.rowLimitKey(section)) != nil {
            let limit = defaults.integer(forKey: Self.rowLimitKey(section))
            if Self.rowLimitChoices.contains(limit) { setRowLimit(section, limit) }
        }
        worktreeOrder = defaults.string(forKey: Self.worktreeOrderKey).flatMap(WorktreeOrder.init(rawValue:)) ?? .repository
        hidesCleanWorktrees = defaults.bool(forKey: Self.hidesCleanWorktreesKey)
        let days = defaults.integer(forKey: Self.staleWorktreeDaysKey)
        staleWorktreeDays = Self.staleWorktreeDayChoices.contains(days) ? days : Self.defaultStaleWorktreeDays
        let minutes = defaults.integer(forKey: Self.agentWaitingMinutesKey)
        agentWaitingMinutes = Self.agentWaitingMinuteChoices.contains(minutes) ? minutes : Self.defaultAgentWaitingMinutes
    }

    init() {}

    func save(to defaults: UserDefaults) {
        defaults.set(showsWorkUnits, forKey: Self.showsWorkUnitsKey)
        defaults.set(workUnitsIndex, forKey: Self.workUnitsIndexKey)
        for section in DeveloperSection.allCases {
            if let limit = rowLimits[section] { defaults.set(limit, forKey: Self.rowLimitKey(section)) } else { defaults.removeObject(forKey: Self.rowLimitKey(section)) }
        }
        defaults.set(worktreeOrder.rawValue, forKey: Self.worktreeOrderKey)
        defaults.set(hidesCleanWorktrees, forKey: Self.hidesCleanWorktreesKey)
        defaults.set(staleWorktreeDays, forKey: Self.staleWorktreeDaysKey)
        defaults.set(agentWaitingMinutes, forKey: Self.agentWaitingMinutesKey)
    }
}
