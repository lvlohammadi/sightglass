import Foundation
import SightglassDeveloper
import SightglassPackages
import Testing
@testable import SightglassUI

@MainActor @Suite struct Review2Tests {
    @Test func agesSayNowAndDropZeroParts() {
        #expect(PackagesRows.ago(5) == "now")
        #expect(PackagesRows.ago(142 * 86_400) == "142 d ago")
        #expect(PackagesRows.ago(3 * 3_600) == "3 h ago")
        #expect(PackagesRows.ago(4 * 3_600 + 48 * 60) == "4 h 48 m ago")
        #expect(AppUpdatesRows.relative(Date(timeIntervalSince1970: 0), now: Date(timeIntervalSince1970: 3 * 3_600)) == "3 h ago")
    }

    @Test func unknownVersionsNeverOfferUpdate() {
        #expect(AppUpdatesPreviewData.report.updates.allSatisfy { AppUpdatesRows.offersUpdate($0) })
        var u = AppUpdatesPreviewData.report.updates[0]
        u.available = .unavailable("Not listed")
        #expect(!AppUpdatesRows.offersUpdate(u))
        #expect(!AppUpdatesPreviewData.report.updates.contains { $0.name == "some-tool" })
    }

    @Test func legendHuesStayApart() {
        let hues = (0..<6).map { PackagesRows.hue($0, of: 6) }
        for i in hues.indices { for j in hues.indices where j > i {
            let d = abs(hues[i] - hues[j]); #expect(min(d, 1 - d) >= 0.06)
        } }
    }

    @Test func derivedColumnOnlyWhenMostHaveIt() {
        var a = DeveloperPreviewData.worktree("/Users/dev/a", branch: "a"); a.derivedData = ["/x"]
        let b = DeveloperPreviewData.worktree("/Users/dev/b", branch: "b")
        let c = DeveloperPreviewData.worktree("/Users/dev/c", branch: "c")
        #expect(!WorktreesTable.showsDerived([a, b, c]))
        #expect(WorktreesTable.showsDerived([a, b]))
    }

    @Test func demoKubernetesHasMixedStatesAndARemoteContext() {
        #expect(Set(DemoFixtures.kubernetes.pods.map(\.state)).count >= 3)
        #expect(DemoFixtures.kubernetesRemote.unreadReason != nil)
    }
}
