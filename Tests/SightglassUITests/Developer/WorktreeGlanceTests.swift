import Foundation
import SightglassDeveloper
import SightglassEngine
import Testing
@testable import SightglassUI

/// What a worktree row says at a glance: ahead and behind, the last commit's age, the stale mark.
@MainActor @Suite struct WorktreeGlanceTests {
    private let now = DeveloperPreviewData.now
    private let month: TimeInterval = 30 * 86_400

    private func worktree(changed: Int = 0, ahead: Int = 0, behind: Int = 0, main: Bool = false, commitAgo: TimeInterval = 3_600) -> Worktree {
        var w = DeveloperPreviewData.worktree("/Users/dev/shop-wt/old", branch: "feat/old", main: main, changed: changed, ahead: ahead, behind: behind)
        w.lastCommit = .measured(now.addingTimeInterval(-commitAgo))
        return w
    }

    @Test func aheadAndBehindReadAsArrowsAndUnreadIsADash() {
        #expect(DeveloperRows.sync(worktree(ahead: 2, behind: 1)) == Shown(text: "↑2 ↓1"))
        #expect(DeveloperRows.sync(worktree(ahead: 3)) == Shown(text: "↑3 ↓0"))
        // Level with its upstream: nothing to mark.
        #expect(DeveloperRows.sync(worktree()) == nil)
        // Unread, or no upstream: a dash with the reason, never "↑0 ↓0".
        var unread = worktree(ahead: 2)
        unread.behind = .unavailable("No upstream branch")
        #expect(DeveloperRows.sync(unread) == .dash("No upstream branch"))
        // A cached count stays marked as an estimate.
        var cached = worktree()
        cached.ahead = .estimated(4)
        #expect(DeveloperRows.sync(cached) == Shown(text: "↑4 ↓0", state: .estimated))
    }

    @Test func anAgeIsItsLargestWholeUnit() {
        #expect(DeveloperRows.age(0) == "0 s" && DeveloperRows.age(59.9) == "59 s")
        #expect(DeveloperRows.age(60) == "1 m" && DeveloperRows.age(3_599) == "59 m")
        #expect(DeveloperRows.age(3_600) == "1 h" && DeveloperRows.age(86_399) == "23 h")
        #expect(DeveloperRows.age(86_400) == "1 d" && DeveloperRows.age(29.9 * 86_400) == "29 d")
        #expect(DeveloperRows.age(400 * 86_400) == "400 d")
        #expect(DeveloperRows.age(-1) == "—" && DeveloperRows.age(.infinity) == "—" && DeveloperRows.age(.nan) == "—")
    }

    @Test func theLastCommitsAgeIsShownOrADashWithItsReason() {
        #expect(DeveloperRows.commitAge(worktree(commitAgo: 5 * 86_400 + 7_200), now: now) == Shown(text: "5 d ago"))
        #expect(DeveloperRows.commitAge(worktree(commitAgo: 90), now: now) == Shown(text: "1 m ago"))
        // A commit dated after "now" (a clock that moved) is no negative age.
        #expect(DeveloperRows.commitAge(worktree(commitAgo: -120), now: now) == Shown(text: "0 s ago"))
        var unread = worktree()
        unread.lastCommit = .unavailable("No commits yet")
        #expect(DeveloperRows.commitAge(unread, now: now) == .dash("No commits yet"))
    }

    @Test func theStateInWordsNeverCallsAnUnreadWorktreeClean() {
        #expect(DeveloperRows.changesText(worktree(changed: 3)) == "3 changed")
        #expect(DeveloperRows.changesText(worktree()) == "clean")
        var merged = worktree()
        merged.merged = .measured(true)
        #expect(DeveloperRows.changesText(merged) == "merged")
        #expect(DeveloperRows.changesText(worktree(main: true)) == "default")
        var unread = worktree()
        unread.changedFiles = .unavailable("Waiting for its turn to be read")
        #expect(DeveloperRows.changesText(unread) == "—")
        var missing = worktree(changed: 2)
        missing.isPrunable = true
        #expect(DeveloperRows.changesText(missing) == "missing")
    }

    @Test func staleIsACleanIdleLinkedWorktreeWithAnOldLastCommit() {
        let old = worktree(commitAgo: 45 * 86_400)
        #expect(DeveloperRows.isStale(old, busy: false, now: now, after: month))
        // Exactly the age is not yet older than it; a day more is.
        #expect(!DeveloperRows.isStale(worktree(commitAgo: month), busy: false, now: now, after: month))
        #expect(DeveloperRows.isStale(worktree(commitAgo: month + 86_400), busy: false, now: now, after: month))
        // Something running in it, changes, the main worktree, or a folder that is gone: not stale.
        #expect(!DeveloperRows.isStale(old, busy: true, now: now, after: month))
        #expect(!DeveloperRows.isStale(worktree(changed: 1, commitAgo: 45 * 86_400), busy: false, now: now, after: month))
        #expect(!DeveloperRows.isStale(worktree(main: true, commitAgo: 45 * 86_400), busy: false, now: now, after: month))
        var missing = old
        missing.isPrunable = true
        #expect(!DeveloperRows.isStale(missing, busy: false, now: now, after: month))
        // An unread status or commit time never makes a worktree stale.
        var unread = old
        unread.changedFiles = .unavailable("Waiting for its turn to be read")
        #expect(!DeveloperRows.isStale(unread, busy: false, now: now, after: month))
        var undated = old
        undated.lastCommit = .unavailable("No commits yet")
        #expect(!DeveloperRows.isStale(undated, busy: false, now: now, after: month))
    }

    @Test func rowsCarryTheGlanceAndFollowTheStaleAgeFromSettings() throws {
        var update = DeveloperPreviewData.update
        // The clean worktree's last commit is 20 days old.
        let infra = try #require(update.snapshot.worktrees.firstIndex { $0.path.hasSuffix("infra") })
        update.snapshot.worktrees[infra].lastCommit = .measured(now.addingTimeInterval(-20 * 86_400))
        let rows = DeveloperRows(update: update, query: "", now: now).worktrees
        let row = try #require(rows.first { $0.id.hasSuffix("infra") })
        #expect(row.changes == "clean" && row.sync == Shown(text: "↑1 ↓4") && row.age == Shown(text: "20 d ago"))
        // 30 days by default: not stale. Two weeks chosen in Settings: stale.
        #expect(!row.stale)
        var settings = DeveloperSettings()
        settings.staleWorktreeDays = 14
        let sooner = DeveloperRows(update: update, query: "", settings: settings, now: now).worktrees
        #expect(sooner.filter(\.stale).map(\.id) == ["/Users/dev/shop-wt/infra"])
        // The busy worktree keeps its words and has no stale mark however old its commit is.
        let search = try #require(rows.first { $0.id.hasSuffix("search") })
        #expect(search.changes == "3 changed" && search.sync == Shown(text: "↑2 ↓0") && search.age == Shown(text: "1 h ago") && !search.stale)
        // The row's older one-line status is unchanged.
        #expect(search.status == "3 changed · ↑2")
    }
}
