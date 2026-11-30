import AppKit
import SightglassDeveloper
import SightglassEngine
import Synchronization
import SwiftUI

/// `--render` entries for the developer and packages views, drawn from live data once the
/// stores have their first result (or after a timeout, when the image then shows the loading state).
final class DeveloperGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [
            // Replaces the renderer's early capture of this panel, which is taken before the first scan returns.
            GalleryEntry("panel-developer") { context in
                DeveloperPanelContent(vm: developerModel(context), openArea: { _ in })
            },
            GalleryEntry("area-developer") { context in
                DeveloperAreaContent(vm: developerModel(context)).frame(width: 1180).frame(maxHeight: .infinity, alignment: .top)
            },
            GalleryEntry("detail-worktree") { context in
                let vm = developerModel(context)
                let rows = DeveloperAreaRows(update: vm.update, finished: [], query: "")
                if let w = rows.worktrees.first(where: { !$0.isMain }) ?? rows.worktrees.first {
                    WorktreeDetail(worktree: w, agents: rows.agents, onRemove: {}).frame(width: 340).padding(16)
                } else {
                    QuietNote(text: vm.update == nil ? "Developer data was not read." : "No worktrees found.").padding(16)
                }
            },
            GalleryEntry("detail-container") { context in
                let vm = developerModel(context)
                let runtimes = vm.update?.snapshot.runtimes ?? []
                if let r = runtimes.first(where: { $0.containers.contains { $0.state == "running" } }),
                   let c = r.containers.first(where: { $0.state == "running" }) {
                    ContainerDetail(container: c, runtime: r, onStop: {}).frame(width: 340).padding(16)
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
            GalleryEntry("area-packages") { _ in
                PackagesAreaContent(vm: packagesModel(), updates: AppUpdatesPreviewData.store()).frame(width: 1100).frame(maxHeight: .infinity, alignment: .top)
            },
        ]
    }

    /// The developer data, read the way the app's store reads it (`DeveloperMonitor.poll`), twice
    /// two seconds apart so rates exist. A gallery entry is built inside a job already running on
    /// the main queue, so the main-actor store cannot advance while it waits; the same poll runs
    /// on a background task instead, with a timeout.
    @MainActor private static var developer: DeveloperViewModel?

    @MainActor static func developerModel(_ context: GalleryContext, timeout: TimeInterval = 30) -> DeveloperViewModel {
        if let developer { return developer }
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed(nil))
        let update: DeveloperUpdate? = DemoMode.isOn ? DeveloperUpdate(snapshot: DemoFixtures.developer(now: Date()), ports: DemoMode.listeningPorts)
            : blocking(timeout) {
            let monitor = DeveloperMonitor(configuration: DeveloperConfiguration(folders: ScanFolders.paths()))
            _ = await monitor.poll()
            try? await Task.sleep(for: .seconds(2))
            let snapshot = await monitor.poll()
            return DeveloperUpdate(snapshot: snapshot, ports: SystemPortSource().listeningPorts(includeUDP: false))
        }
        if let update { vm.receive(update) } else { vm.markUnavailable("Not read within \(Int(timeout)) s") }
        developer = vm
        return vm
    }

    /// One packages scan for every entry that needs it, on a background task with a timeout.
    @MainActor private static var scanned: PackagesViewModel?

    @MainActor static func packagesModel(timeout: TimeInterval = 180) -> PackagesViewModel {
        if let scanned { return scanned }
        let vm = PackagesViewModel(feed: PreviewPackagesFeed())
        if let update = DemoMode.isOn ? DemoFixtures.packagesUpdate(now: Date())
            : blocking(timeout, { await LivePackagesFeed(roots: ScanFolders.paths()).scan() }) { vm.receive(update) }
        else { vm.markUnavailable("Not scanned within \(Int(timeout)) s") }
        scanned = vm
        return vm
    }

    /// Runs `work` off the main thread and waits for it, at most `timeout` seconds.
    private static func blocking<T: Sendable>(_ timeout: TimeInterval, _ work: @escaping @Sendable () async -> T) -> T? {
        let box = Mutex<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            let value = await work()
            box.withLock { $0 = value }
            done.signal()
        }
        _ = done.wait(timeout: .now() + timeout)
        return box.withLock { $0 }
    }
}
