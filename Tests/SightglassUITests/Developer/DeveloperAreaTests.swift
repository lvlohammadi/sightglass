import Foundation
import SightglassDeveloper
import SightglassEngine
import SwiftUI
import Testing
@testable import SightglassUI

@MainActor @Suite struct DeveloperAreaTests {
    @Test func receiptsCarryThePreviousSimilarRun() throws {
        let rows = DeveloperAreaRows(update: DeveloperPreviewData.update, finished: DeveloperPreviewData.finished.reversed(), query: "")
        #expect(rows.receipts.count == 4)
        let newest = try #require(rows.receipts.first { $0.id == "u4" })
        #expect(newest.duration == Shown(text: Format.duration(seconds: 58)))
        #expect(newest.previousDuration == Shown(text: Format.duration(seconds: 74)) && newest.similarity == .sameCommand)
        #expect(rows.receipts.first { $0.id == "u1" }?.previousDuration == nil)
        #expect(rows.receipts.first { $0.id == "u3" }?.failed == true)
        // Totals the history store owns are unavailable with a reason, never zero.
        #expect(newest.coreTime.state == .unavailable(Receipt.needsHistory))
    }

    @Test func containersGroupByComposeProject() {
        let rows = DeveloperAreaRows(update: DeveloperPreviewData.update, finished: [], query: "")
        #expect(rows.groups.map(\.title) == ["shop"])
        #expect(rows.groups.first?.containers.map(\.name) == ["shop-cache", "shop-db", "shop-worker"])
        #expect(DeveloperAreaRows(update: DeveloperPreviewData.update, finished: [], query: "db").groups.first?.containers.map(\.name) == ["shop-db"])
    }

    @Test func receivingAccumulatesFinishedUnits() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        // The same snapshot again (what the store held, then the stream's first delivery of it):
        // a unit is one run, so it is kept once.
        vm.receive(DeveloperPreviewData.update)
        vm.receive(DeveloperPreviewData.update)
        #expect(vm.finishedUnits.map(\.id) == ["u4", "u3", "u2", "u1"])
        // Units that finish later are added in front.
        var next = DeveloperPreviewData.update
        next.snapshot.finishedWorkUnits = [DeveloperPreviewData.unit("u5", .test, ["swift", "test"], worktree: "/Users/dev/shop-wt/search",
                                                                     start: -30, seconds: 12, processes: 4)]
        vm.receive(next)
        #expect(vm.finishedUnits.count == 5 && vm.finishedUnits.first?.id == "u5")
    }

    @Test func removalIsGuarded() throws {
        let rows = DeveloperAreaRows(update: DeveloperPreviewData.update, finished: [], query: "")
        func blocked(_ suffix: String) throws -> String? {
            WorktreeDetail(worktree: try #require(rows.worktrees.first { $0.path.hasSuffix(suffix) }), agents: rows.agents, onRemove: {}).removalBlocked
        }
        #expect(try blocked("/shop") == "The main worktree holds the repository")
        // The search worktree has changes and an agent working in it: the agent is what blocks it.
        #expect(try blocked("search") == "Something is running in it")
        #expect(try blocked("checkout") == nil)
        // An unread change count never reads as clean.
        var unread = try #require(rows.worktrees.first { $0.path.hasSuffix("checkout") })
        unread.changedFiles = .unavailable("Waiting for its turn to be read")
        #expect(WorktreeDetail(worktree: unread, agents: [], onRemove: {}).removalBlocked == "Changes not read yet")
        var update = DeveloperPreviewData.update
        update.snapshot.worktrees = update.snapshot.worktrees.map { w in var w = w; w.changedFiles = .estimated(0); return w }
        #expect(DeveloperRows(update: update, query: "").worktrees.filter(\.removable).isEmpty)
    }

    @Test func headerShowsNoCountsBeforeTheFirstScan() {
        // The panel's subtitle is "—" until an update arrives: an unknown count is never zero.
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed(nil))
        #expect(vm.update == nil && vm.phase == .loading)
    }

    @Test func rendersLightAndDark() throws {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        vm.receive(DeveloperPreviewData.update)
        try DeveloperRender.write(DeveloperAreaContent(vm: vm, selection: .worktree("/Users/dev/shop-wt/checkout")).frame(width: 1180),
                                  name: "developer-area")
        try DeveloperRender.write(DeveloperAreaContent(vm: vm, selection: .container("shop-db" + String(repeating: "0", count: 52))).frame(width: 1180),
                                  name: "developer-area-container")
    }
}

/// The detail beside the tables follows its row.
@MainActor @Suite struct DeveloperSelectionTests {
    @Test func aSelectionIsKeptOnlyWhileARowMatchesIt() throws {
        let rows = DeveloperAreaRows(update: DeveloperPreviewData.update, finished: [], query: "")
        let container = try #require(rows.groups.first?.containers.first)
        #expect(rows.kept(.worktree("/Users/dev/shop-wt/checkout")) == .worktree("/Users/dev/shop-wt/checkout"))
        #expect(rows.kept(.container(container.id)) == .container(container.id))
        #expect(rows.kept(nil) == nil)
        // The worktree was removed and the container is gone: nothing is selected any more,
        // so the detail does not open by itself if they come back.
        var update = DeveloperPreviewData.update
        update.snapshot.worktrees = update.snapshot.worktrees.filter { !$0.path.hasSuffix("checkout") }
        update.snapshot.runtimes = []
        let later = DeveloperAreaRows(update: update, finished: [], query: "")
        #expect(later.kept(.worktree("/Users/dev/shop-wt/checkout")) == nil)
        #expect(later.kept(.container(container.id)) == nil)
        // A row the search leaves out is not selected either; before the first scan nothing is.
        #expect(DeveloperAreaRows(update: DeveloperPreviewData.update, finished: [], query: "infra").kept(.worktree("/Users/dev/shop-wt/checkout")) == nil)
        #expect(DeveloperAreaRows(update: nil, finished: [], query: "").kept(.container(container.id)) == nil)
    }
}
