import Foundation
import SightglassDeveloper
import SightglassPackages
import Testing
@testable import SightglassUI

@Suite struct DiskHoldingsFeedTests {
    @Test func worktreesAndDependencyFoldersBecomeHoldings() {
        var unmeasured = DeveloperPreviewData.worktree("/Users/dev/shop-wt/new", branch: "feat/new")
        unmeasured.size = .unavailable("Not measured yet")
        let worktrees = [DeveloperPreviewData.worktree("/Users/dev/shop", branch: "main", main: true, size: 2_000_000_000), unmeasured]
        let fromWorktrees = DiskHoldingsFeed.worktrees(worktrees)
        #expect(fromWorktrees.map(\.entity.key) == ["worktree:/Users/dev/shop"])
        #expect(fromWorktrees.first?.bytes == 2e9 && fromWorktrees.first?.lastActivity != nil)

        let folders = PackagesPreviewData.update.folders
        let measured = DiskHoldingsFeed.dependencies(folders, measuredAt: DeveloperPreviewData.now, worktrees: ["/Users/dev/shop"])
        #expect(measured.count == folders.filter { $0.size?.exclusiveBytes.value != nil }.count)
        let shop = measured.first { $0.entity.key.hasPrefix("worktree:/Users/dev/shop/") }
        #expect(shop?.worktreePath == "/Users/dev/shop")
        #expect(DiskHoldingsFeed.dependencies(folders, measuredAt: nil, worktrees: []).isEmpty)
    }
}
