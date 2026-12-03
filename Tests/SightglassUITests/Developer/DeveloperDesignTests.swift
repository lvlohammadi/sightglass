import Foundation
import SightglassDeveloper
import SwiftUI
import Testing
@testable import SightglassUI

/// The parts of the Developer panel and area that are text: section counts, table headers,
/// the words behind a state dot.
@MainActor @Suite struct DeveloperDesignTests {
    @Test func aSectionCountSaysHowManyAreShownOnlyWhenTheListIsCut() {
        #expect(DeveloperRows.countText(shown: 14, total: 14) == "14")
        #expect(DeveloperRows.countText(shown: 6, total: 14) == "6 of 14")
        #expect(DeveloperRows.countText(shown: 0, total: 0) == "0")
        // Clean worktrees hidden in Settings count in the total, so header and list add up.
        var settings = DeveloperSettings()
        settings.hidesCleanWorktrees = true
        let rows = DeveloperRows(update: DeveloperPreviewData.update, query: "", settings: settings)
        #expect(DeveloperRows.countText(shown: rows.worktrees.count, total: rows.worktreeCount) == "2 of 4")
    }

    @Test func everyWorktreeStateHasWordsForVoiceOver() {
        let states: [DeveloperRows.WorktreeRow.State] = [.active, .changed, .clean, .merged, .missing, .unknown]
        #expect(states.map { StateDot.label($0) } == ["active", "changed", "clean", "merged", "missing", "not read yet"])
    }

    @Test func tableHeadersNameTheirColumns() {
        #expect(WorktreesTable.columns(derived: false).map { $0.0 } == ["WORKTREE", "CHANGED", "↑ ↓", "LAST COMMIT", "SIZE", "PROCS"])
        #expect(WorktreesTable.columns(derived: true).map { $0.0 } == ["WORKTREE", "CHANGED", "↑ ↓", "LAST COMMIT", "SIZE", "DERIVED", "PROCS"])
        // Only the name column stretches; every figure column has its width.
        #expect(WorktreesTable.columns(derived: true).filter { $0.1 == nil }.count == 1)
        #expect(KubernetesSection.podColumns().map { $0.0 } == ["POD", "NAMESPACE", "STATE", "READY", "RESTARTS", "CPU", "MEMORY"])
        #expect(RuntimeDiskSection.columns(offered: false).map { $0.0 } == ["", "ITEMS", "IN USE", "SIZE", "RECLAIMABLE"])
        // The Clean buttons' column exists only where a prune is offered.
        #expect(RuntimeDiskSection.columns(offered: true).count == 6)
    }
}
