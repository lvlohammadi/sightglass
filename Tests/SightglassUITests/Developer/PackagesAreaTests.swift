import Foundation
import SightglassEngine
import SightglassPackages
import SwiftUI
import Testing
@testable import SightglassUI

@MainActor @Suite struct PackagesAreaTests {
    @Test func previewDataDecodesAndSummarises() throws {
        let u = PackagesPreviewData.update
        #expect(u.folders.allSatisfy { $0.size != nil })
        let parts = PackagesRows.languageParts(u.summaries)
        #expect(parts.first?.name == "JavaScript")
        // Own size excludes what is hard-linked into the pnpm store.
        let shop = try #require(u.folders.first { $0.path.hasSuffix("shop/node_modules") })
        #expect(PackagesRows.own(shop.size) == Shown(text: Format.diskBytes(120_000_000).text))
        #expect(PackagesRows.linked(shop.size) == Shown(text: Format.diskBytes(700_000_000).text))
        #expect(PackagesRows.size(nil).state == .unavailable(PackagesRows.notMeasured))
    }

    @Test func suggestionsFollowTheSwitches() {
        let u = PackagesPreviewData.update
        let now = PackagesPreviewData.now
        let both = PackagesRows.suggestions(u, unusedDays: 90, oldToolchains: true, now: now)
        #expect(both.count == 2 && both[0].contains("old-site") && both[1].contains("nvm uninstall 18.20.4"))
        #expect(PackagesRows.suggestions(u, unusedDays: nil, oldToolchains: false, now: now).isEmpty)
    }

    @Test func cleaningShowsExactCommandsAndPathsAndRunsOnlyAfterConfirmation() async throws {
        let feed = PreviewPackagesFeed()
        let vm = PackagesViewModel(feed: feed)
        vm.receive(PackagesPreviewData.update)
        vm.selectedCaches = ["npm-cache"]
        vm.selectedFolders = ["/Users/dev/old-site/node_modules"]
        #expect(vm.selectedBytes == 2_400_000_000 + 640_000_000)
        vm.reviewSelection()
        #expect(vm.pending.count == 2 && feed.runs.isEmpty)
        let c = Confirmation.of(vm.pending)
        print("CONFIRMATION \(c.title) | \(c.lines) | \(c.total ?? "") | \(c.verb)")
        #expect(c.lines.contains { $0.contains("npm cache clean --force") })
        #expect(c.lines.contains { $0.contains("/Users/dev/old-site/node_modules") })
        #expect(c.irreversible && c.verb == "Clean" && c.total != nil)
        await vm.confirm()
        #expect(feed.runs.count == vm.results.count && vm.pending.isEmpty && vm.selectedFolders.isEmpty)
        #expect(vm.results.allSatisfy { $0.hasSuffix("recorded, not run") })
    }

    @Test func toolchainUninstallIsShownAndConfirmedBeforeItRuns() async throws {
        let feed = PreviewPackagesFeed()
        let vm = PackagesViewModel(feed: feed)
        vm.receive(PackagesPreviewData.update)
        let old = try #require(PackagesPreviewData.update.toolchains.first { !$0.isDefault })
        vm.selectedToolchains = [old.id]
        #expect(vm.selectedBytes == 160_000_000)
        vm.reviewSelection()
        #expect(vm.pending.count == 1 && feed.runs.isEmpty)
        #expect(vm.pendingUninstalls == [old.id])
        let c = Confirmation.of(vm.pending, uninstalls: vm.pendingUninstalls)
        #expect(c.title == "Uninstall node 18.20.4?")
        #expect(c.lines.contains { $0.contains("nvm uninstall 18.20.4") })
        #expect(c.irreversible && c.verb == "Uninstall" && c.total != nil)
        await vm.confirm()
        #expect(feed.runs.map(\.id) == [old.id] && vm.selectedToolchains.isEmpty)
    }

    @Test func mixedSelectionStillReadsAsClean() {
        let vm = PackagesViewModel(feed: PreviewPackagesFeed())
        vm.receive(PackagesPreviewData.update)
        vm.selectedCaches = ["npm-cache"]
        vm.selectedToolchains = Set(PackagesPreviewData.update.toolchains.filter { !$0.isDefault }.map(\.id))
        vm.reviewSelection()
        let c = Confirmation.of(vm.pending, uninstalls: vm.pendingUninstalls)
        #expect(vm.pending.count == 2 && c.verb == "Clean" && c.title == "Clean 2 items?")
    }

    @Test func rendersLightAndDark() throws {
        let vm = PackagesViewModel(feed: PreviewPackagesFeed())
        vm.receive(PackagesPreviewData.update)
        vm.selectedFolders = ["/Users/dev/old-site/node_modules"]
        try DeveloperRender.write(PackagesAreaContent(vm: vm).frame(width: 1100), name: "packages-area")
    }
}
