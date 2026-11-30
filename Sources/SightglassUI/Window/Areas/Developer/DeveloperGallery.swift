import AppKit
import SightglassDeveloper
import SightglassEngine
import SwiftUI

/// `--render` entries for the developer and packages views, drawn from fixture data only: no
/// folder, branch or container of the Mac that renders them appears in an image.
final class DeveloperGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [
            // Replaces the renderer's early capture of this panel, which is taken before the first scan returns.
            GalleryEntry("panel-developer") { _ in
                DeveloperPanelContent(vm: developerModel(), openArea: { _ in })
            },
            GalleryEntry("area-developer") { _ in
                DeveloperAreaContent(vm: developerModel()).frame(width: 1180).frame(maxHeight: .infinity, alignment: .top)
            },
            GalleryEntry("detail-worktree") { _ in
                let vm = developerModel()
                let rows = DeveloperAreaRows(update: vm.update, finished: [], query: "")
                if let w = rows.worktrees.first(where: { !$0.isMain }) ?? rows.worktrees.first {
                    WorktreeDetail(worktree: w, agents: rows.agents, onRemove: {}, carded: false, breakdown: .sample(for: w)).frame(width: 340).padding(16)
                } else {
                    QuietNote(text: vm.update == nil ? "Developer data was not read." : "No worktrees found.").padding(16)
                }
            },
            GalleryEntry("detail-container") { _ in
                let vm = developerModel()
                let runtimes = vm.update?.snapshot.runtimes ?? []
                if let r = runtimes.first(where: { $0.containers.contains { $0.state == "running" } }),
                   let c = r.containers.first(where: { $0.state == "running" }) {
                    let feed = PreviewDeveloperFeed()
                    ContainerDetail(container: c, runtime: r, onStop: {},
                                    logs: { try await feed.logTail(containerID: c.id, runtime: r.endpoint) },
                                    initialLogs: PreviewDeveloperFeed.sampleLog, initialProcesses: PreviewDeveloperFeed.sampleProcesses, carded: false).frame(width: 340).padding(16)
                } else {
                    QuietNote(text: vm.update == nil ? "Developer data was not read."
                              : runtimes.isEmpty ? "No container runtime found." : "No running containers.").padding(16)
                }
            },
            // From fixture data: no host is contacted to draw these.
            GalleryEntry("section-updates") { _ in
                AppUpdatesSection(store: AppUpdatesPreviewData.store()).frame(width: 980).padding(20)
            },
            GalleryEntry("section-updates-first-use") { _ in
                AppUpdatesSection(store: AppUpdatesPreviewData.store(on: false)).frame(width: 980).padding(20)
            },
            // One state per image: the local cluster, then a context that is not on this Mac.
            GalleryEntry("area-kubernetes") { _ in
                KubernetesSection(state: DemoFixtures.kubernetes).frame(width: 900).padding(20)
            },
            GalleryEntry("area-kubernetes-remote") { _ in
                KubernetesSection(state: DemoFixtures.kubernetesRemote).frame(width: 900).padding(20)
            },
            GalleryEntry("area-packages") { _ in
                PackagesAreaContent(vm: packagesModel(), updates: AppUpdatesPreviewData.store()).frame(width: 1100).frame(maxHeight: .infinity, alignment: .top)
            },
        ]
    }

    /// The fixture developer data, with the runtimes' disk use, shared by every entry.
    @MainActor private static var developer: DeveloperViewModel?

    @MainActor static func developerModel() -> DeveloperViewModel {
        if let developer { return developer }
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        if DemoMode.isOn {
            let update = DeveloperUpdate(snapshot: DemoFixtures.developer(now: Date()), ports: DemoMode.listeningPorts)
            vm.receive(update)
            vm.receiveDisk(update.snapshot.runtimes.map { RuntimeDiskRow(runtime: $0.endpoint, disk: .measured(DemoFixtures.runtimeDisk)) })
            vm.receiveKubernetes(DemoFixtures.kubernetes)
        } else {
            vm.receive(DeveloperPreviewData.update)
            vm.receiveDisk(DeveloperPreviewData.update.snapshot.runtimes.map { RuntimeDiskRow(runtime: $0.endpoint, disk: .measured(DeveloperPreviewData.disk)) })
            vm.receiveKubernetes(DeveloperPreviewData.kubernetes)
        }
        developer = vm
        return vm
    }

    /// The fixture packages scan.
    @MainActor static func packagesModel() -> PackagesViewModel {
        let vm = PackagesViewModel(feed: PreviewPackagesFeed())
        vm.receive(DemoMode.isOn ? DemoFixtures.packagesUpdate(now: Date()) : PackagesPreviewData.update)
        return vm
    }
}
