import Foundation
import SightglassDeveloper
import SightglassEngine
import Testing
@testable import SightglassUI

private func freshDefaults() -> UserDefaults {
    let name = "sightglass.test.developer.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

@MainActor @Suite struct DeveloperSettingsTests {
    private let all: [DeveloperSection] = [.agents, .worktrees, .containers, .ports, .workUnits]

    @Test func everyDefaultIsWhatTheModuleDidBefore() {
        let settings = DeveloperSettings(defaults: freshDefaults())
        #expect(settings == DeveloperSettings())
        // The limits the panel always had: agents never cut, six worktrees and containers, twelve ports.
        #expect(all.map(settings.rowLimit) == [0, 6, 6, 12, 5])
        #expect(settings.worktreeOrder == .repository && !settings.hidesCleanWorktrees)
        #expect(settings.staleWorktreeDays == 30 && settings.agentWaitingMinutes == 10)
        #expect(settings.staleWorktreeAge == 30 * 86_400 && settings.agentWaitingThreshold == 600)
        // The four sections in the module panels' order, builds and tests under them.
        #expect(settings.panelLayout(base: .standard(.developer)) == all)
        // And the rows are the rows without any settings.
        // One moment for both, so an age cannot tick over between them.
        let plain = DeveloperRows(update: DeveloperPreviewData.update, query: "", now: DeveloperPreviewData.now)
        let withDefaults = DeveloperRows(update: DeveloperPreviewData.update, query: "", settings: settings, now: DeveloperPreviewData.now)
        #expect(withDefaults.worktrees == plain.worktrees && withDefaults.hiddenCleanWorktrees == 0)
        #expect(AppSettings(defaults: freshDefaults()).developer == DeveloperSettings())
    }

    @Test func choicesAreStoredWithTheAppsSettingsAndReadBack() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.developer.worktreeOrder = .size
        settings.developer.hidesCleanWorktrees = true
        settings.developer.staleWorktreeDays = 14
        settings.developer.agentWaitingMinutes = 30
        settings.developer.setRowLimit(.worktrees, 12)
        settings.developer.showsWorkUnits = false
        settings.developer.workUnitsIndex = 1
        let again = AppSettings(defaults: defaults).developer
        #expect(again == settings.developer)
        #expect(again.rowLimit(.worktrees) == 12 && again.rowLimit(.containers) == 6)
        #expect(defaults.string(forKey: DeveloperSettings.worktreeOrderKey) == "size")
        // A limit put back to its default is not kept.
        settings.developer.setRowLimit(.worktrees, 6)
        #expect(defaults.object(forKey: DeveloperSettings.rowLimitKey(.worktrees)) == nil)
        #expect(AppSettings(defaults: defaults).developer.rowLimits.isEmpty)
    }

    @Test func storedValuesOutsideTheChoicesFallBackToTheDefaults() {
        let defaults = freshDefaults()
        defaults.set("newest", forKey: DeveloperSettings.worktreeOrderKey)
        defaults.set(3, forKey: DeveloperSettings.staleWorktreeDaysKey)
        defaults.set(-5, forKey: DeveloperSettings.agentWaitingMinutesKey)
        defaults.set(9, forKey: DeveloperSettings.workUnitsIndexKey)
        defaults.set(7, forKey: DeveloperSettings.rowLimitKey(.ports))
        let settings = DeveloperSettings(defaults: defaults)
        #expect(settings.worktreeOrder == .repository)
        #expect(settings.staleWorktreeDays == 30 && settings.agentWaitingMinutes == 10)
        #expect(settings.workUnitsIndex == DeveloperSettings.lastIndex && settings.rowLimit(.ports) == 12)
    }

    @Test func theChoicesTravelWithTheSettingsFile() throws {
        let name = "sightglass.test.developer.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.developer.worktreeOrder = .changes
        settings.developer.setRowLimit(.agents, 3)
        let domain = defaults.persistentDomain(forName: name) ?? [:]
        let imported = try SettingsTransfer.settings(from: SettingsTransfer.export(domain))
        #expect(imported[DeveloperSettings.worktreeOrderKey] as? String == "changes")
        #expect(imported[DeveloperSettings.rowLimitKey(.agents)] as? Int == 3)
        #expect(imported[DeveloperSettings.staleWorktreeDaysKey] as? Int == 30)
        #expect(!SettingsTransfer.isLocal(DeveloperSettings.hidesCleanWorktreesKey))
        // Written into another Mac's defaults, they read back the same.
        let other = freshDefaults()
        for (key, value) in imported { other.set(value, forKey: key) }
        #expect(DeveloperSettings(defaults: other) == settings.developer)
    }

    @Test func buildsAndTestsMoveAmongTheFourModulePanelSections() {
        var settings = DeveloperSettings()
        var base = PanelSections.standard(.developer)
        // Up one: between containers and ports. The module panels' own order is untouched.
        settings.move(.workUnits, by: -1, base: &base)
        #expect(settings.panelLayout(base: base) == [.agents, .worktrees, .containers, .workUnits, .ports])
        #expect(base == .standard(.developer))
        // A neighbour moving past builds and tests moves only builds and tests' place.
        settings.move(.ports, by: -1, base: &base)
        #expect(settings.panelLayout(base: base) == [.agents, .worktrees, .containers, .ports, .workUnits])
        #expect(base == .standard(.developer))
        // Two of the four change places in the module panels' store.
        settings.move(.agents, by: 1, base: &base)
        #expect(settings.panelLayout(base: base) == [.worktrees, .agents, .containers, .ports, .workUnits])
        #expect(base.visible(.developer) == [.worktrees, .agents, .containers, .ports])
        // Nothing moves past either end.
        settings.move(.worktrees, by: -1, base: &base)
        settings.move(.workUnits, by: 1, base: &base)
        #expect(settings.panelLayout(base: base) == [.worktrees, .agents, .containers, .ports, .workUnits])
    }

    @Test func aHiddenSectionLeavesThePanelAndKeepsItsPlace() {
        var settings = DeveloperSettings()
        var base = PanelSections.standard(.developer)
        settings.setShown(.containers, false, base: &base)
        settings.setShown(.workUnits, false, base: &base)
        #expect(settings.panelLayout(base: base) == [.agents, .worktrees, .ports])
        #expect(base.visible(.developer) == [.agents, .worktrees, .ports] && !settings.showsWorkUnits)
        #expect(settings.panelEntries(base: base).map(\.section) == all)
        settings.setShown(.containers, true, base: &base)
        settings.setShown(.workUnits, true, base: &base)
        #expect(settings.panelLayout(base: base) == all)
    }

    @Test func worktreesAreOrderedAsChosen() {
        var worktrees = DeveloperPreviewData.update.snapshot.worktrees
        func names(_ order: WorktreeOrder, busy: Set<String> = []) -> [String] {
            order.sorted(worktrees, busy: busy).map { DeveloperRows.folderName($0.path) }
        }
        #expect(names(.repository) == ["shop", "search", "checkout", "infra"])
        #expect(names(.size) == ["shop", "search", "checkout", "infra"])
        // Three changed files first; the rest are level and keep the scan's order.
        #expect(names(.changes) == ["search", "shop", "checkout", "infra"])
        // By title: chore/infra, feat/search, fix/checkout, main.
        #expect(names(.name) == ["infra", "search", "checkout", "shop"])
        // Something running first: a process, or an agent session named by the caller.
        #expect(names(.activity) == ["search", "shop", "checkout", "infra"])
        #expect(names(.activity, busy: ["/Users/dev/shop-wt/infra"]) == ["search", "infra", "shop", "checkout"])
        // An unmeasured size and an unread count go last, never first as if they were zero or huge.
        worktrees[0].size = .unavailable("Not measured yet")
        worktrees[1].changedFiles = .unavailable("Waiting for its turn to be read")
        #expect(names(.size) == ["search", "checkout", "infra", "shop"])
        #expect(names(.changes).last == "search")
    }

    @Test func cleanIdleWorktreesAreHiddenAndCounted() {
        var settings = DeveloperSettings()
        settings.hidesCleanWorktrees = true
        let rows = DeveloperRows(update: DeveloperPreviewData.update, query: "", settings: settings)
        // The two worktrees with an agent session are listed; the merged one and the clean one are counted.
        #expect(rows.worktrees.map(\.id) == ["/Users/dev/shop", "/Users/dev/shop-wt/search"])
        #expect(rows.hiddenCleanWorktrees == 2 && rows.worktreeCount == 4)
        #expect(DeveloperRows.hiddenCleanText(2) == "2 clean worktrees hidden" && DeveloperRows.hiddenCleanText(1) == "1 clean worktree hidden")
        // A search looks through all of them.
        let found = DeveloperRows(update: DeveloperPreviewData.update, query: "checkout", settings: settings)
        #expect(found.worktrees.map(\.id) == ["/Users/dev/shop-wt/checkout"] && found.hiddenCleanWorktrees == 0)
        // With every worktree hidden the panel still has its worktrees section, so it is not "empty".
        var update = DeveloperPreviewData.update
        update.snapshot.agents = []
        update.snapshot.runtimes = []
        update.ports = []
        update.snapshot.worktrees = update.snapshot.worktrees.filter { !$0.path.hasSuffix("search") }
        let allHidden = DeveloperRows(update: update, query: "", settings: settings)
        #expect(allHidden.worktrees.isEmpty && allHidden.hiddenCleanWorktrees == 3 && !allHidden.isEmpty)
    }

    @Test func aListIsCutAtItsLimitAndTheRestCounted() {
        let rows = Array(1...8)
        #expect(DeveloperRows.limited(rows, to: 6).shown == [1, 2, 3, 4, 5, 6] && DeveloperRows.limited(rows, to: 6).more == 2)
        #expect(DeveloperRows.limited(rows, to: 8).shown == rows && DeveloperRows.limited(rows, to: 8).more == 0)
        #expect(DeveloperRows.limited(rows, to: 12).more == 0)
        // 0 shows every row.
        #expect(DeveloperRows.limited(rows, to: 0).shown == rows && DeveloperRows.limited(rows, to: 0).more == 0)
    }

    @Test func theViewsReadTheChoicesThroughTheViewModel() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        vm.receive(DeveloperPreviewData.update)
        #expect(vm.rows.worktrees.count == 4)
        vm.settings.hidesCleanWorktrees = true
        vm.settings.worktreeOrder = .name
        #expect(vm.rows.worktrees.map(\.id) == ["/Users/dev/shop-wt/search", "/Users/dev/shop"] && vm.rows.hiddenCleanWorktrees == 2)
        let area = DeveloperAreaRows(update: vm.update, finished: [], query: "", settings: vm.settings)
        // The window lists every worktree, in the chosen order.
        #expect(area.worktrees.map { DeveloperRows.folderName($0.path) } == ["infra", "search", "checkout", "shop"])
    }

    @Test func theSectionHasItsPlaceInSettings() {
        #expect(SettingsSection.allCases.contains(.developer))
        #expect(SettingsSection.developer.title == "Developer")
        #expect(Set(DeveloperSection.allCases.compactMap(\.panelSection)) == Set(PanelSection.sections(of: .developer)))
        #expect(DeveloperSection(panel: .ports) == .ports && DeveloperSection(panel: .graph) == nil)
    }
}
