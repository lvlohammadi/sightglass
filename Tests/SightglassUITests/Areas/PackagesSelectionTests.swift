import Foundation
import SightglassPackages
import Testing
@testable import SightglassUI

/// The Packages area's selection after a new scan.
@MainActor
struct PackagesSelectionTests {
    @Test func aSelectionTheNewScanNoLongerListsIsLetGo() throws {
        let vm = PackagesViewModel(feed: PreviewPackagesFeed())
        let first = PackagesPreviewData.update
        vm.receive(first)
        let folder = try #require(first.folders.first)
        let cache = try #require(first.caches.first)
        let toolchain = try #require(first.toolchains.first { !$0.isDefault })
        vm.selectedFolders = [folder.path]
        vm.selectedCaches = [cache.id]
        vm.selectedToolchains = [toolchain.id]

        // The same scan again keeps what is ticked.
        vm.receive(first)
        #expect(vm.selectedFolders == [folder.path] && vm.selectedCaches == [cache.id] && vm.selectedToolchains == [toolchain.id])

        // A scan without them: nothing is left selected, and nothing is offered for cleaning.
        var second = first
        second.folders.removeAll { $0.path == folder.path }
        second.caches.removeAll { $0.id == cache.id }
        second.toolchains.removeAll { $0.id == toolchain.id }
        vm.receive(second)
        #expect(vm.selectedFolders.isEmpty && vm.selectedCaches.isEmpty && vm.selectedToolchains.isEmpty)
        #expect(vm.selectedBytes == 0)
        vm.reviewSelection()
        #expect(vm.pending.isEmpty)
    }
}
