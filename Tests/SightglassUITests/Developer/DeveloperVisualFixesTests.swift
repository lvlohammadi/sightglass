import Foundation
import SightglassDeveloper
import Testing
@testable import SightglassUI

@MainActor @Suite struct DeveloperVisualFixesTests {
    @Test func aheadAndBehindCarryArrows() {
        let w = DeveloperPreviewData.worktree("/Users/dev/shop-wt/infra", branch: "chore/infra", ahead: 1, behind: 4)
        #expect(WorktreesTable.aheadBehind(w) == "↑1 ↓4")
    }

    @Test func stoppedContainersHaveNoHealth() {
        let containers = DeveloperPreviewData.update.snapshot.runtimes[0].containers
        let stopped = containers.first { $0.state != "running" }
        #expect(stopped?.health == "unhealthy")       // the runtime still reports the last check
        #expect(stopped.flatMap(ContainersTable.health) == nil)
        #expect(containers.first.flatMap(ContainersTable.health) == "healthy")
    }

    @Test func longPortListsAreCountedNotClipped() {
        let cache = DeveloperPreviewData.update.snapshot.runtimes[0].containers.first { $0.name == "shop-cache" }
        #expect(cache.map(ContainersTable.portsText) == "6379, 6380 +2")
    }

    @Test func homeIsWrittenAsTildeInCommands() {
        #expect(PackagesRows.tilde("/Users/me/.cargo/bin/cargo cache --autoclean", home: "/Users/me") == "~/.cargo/bin/cargo cache --autoclean")
        #expect(PackagesRows.tilde("/Users/meow/x", home: "/Users/me") == "/Users/meow/x")
    }

    @Test func everyCategoryGetsItsOwnHue() {
        for count in 1...12 {
            let hues = (0..<count).map { PackagesRows.hue($0, of: count) }
            #expect(Set(hues.map { Int(($0 * 1000).rounded()) }).count == count)
        }
    }

    @Test func gallerySeedsFixtureDataOnly() {
        let vm = DeveloperGallery.developerModel()
        #expect(vm.update?.snapshot.worktrees.map(\.path) == DeveloperPreviewData.update.snapshot.worktrees.map(\.path))
        #expect(!vm.disk.isEmpty)
    }
}
