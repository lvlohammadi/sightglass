import Foundation
import SightglassDeveloper
import SightglassEngine
import Testing
@testable import SightglassUI

@MainActor @Suite struct DeveloperActionTests {
    let runtime = DeveloperPreviewData.runtime

    @Test func worktreeActionsOpenTheFolderInTheRightApp() {
        let path = "/Users/dev/shop-wt/search"
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        // The first installed editor wins; with none installed, the default app opens the folder.
        #expect(DeveloperOpener.plan(.openInEditor(path: path), installed: { $0 == "com.microsoft.VSCode" || $0 == "dev.zed.Zed" }).kind
                == .open(target: folder, app: "com.microsoft.VSCode"))
        #expect(DeveloperOpener.plan(.openInEditor(path: path), installed: { _ in false }).kind == .open(target: folder, app: nil))
        // Terminal is the fallback terminal.
        #expect(DeveloperOpener.plan(.openInTerminal(path: path), installed: { _ in false }).kind == .open(target: folder, app: "com.apple.Terminal"))
        #expect(DeveloperOpener.plan(.openInTerminal(path: path), installed: { $0 == "com.googlecode.iterm2" }).kind
                == .open(target: folder, app: "com.googlecode.iterm2"))
        #expect(DeveloperOpener.plan(.revealInFinder(path: path)).kind == .reveal(URL(fileURLWithPath: path)))
    }

    @Test func portURLs() {
        func port(_ addresses: [String]) -> ListeningPort { ListeningPort(port: 3000, proto: "tcp", addresses: addresses, pid: 1, processName: "node") }
        #expect(DeveloperOpener.url(for: port(["127.0.0.1"])).absoluteString == "http://localhost:3000")
        #expect(DeveloperOpener.url(for: port(["*"])).absoluteString == "http://localhost:3000")
        #expect(DeveloperOpener.url(for: port(["192.168.1.20"])).absoluteString == "http://192.168.1.20:3000")
        #expect(DeveloperOpener.url(for: port(["fe80::1"])).absoluteString == "http://[fe80::1]:3000")
        #expect(DeveloperOpener.plan(.copyURL(port: port(["::1"]))).kind == .copy("http://localhost:3000"))
        #expect(DeveloperOpener.plan(.openInBrowser(port: port(["*"]))).kind == .open(target: URL(string: "http://localhost:3000")!, app: nil))
    }

    @Test func containerCopyAndLogsCommands() {
        #expect(DeveloperOpener.plan(.copyContainerID(id: "abc123")).kind == .copy("abc123"))
        let plan = DeveloperOpener.plan(.openLogs(containerID: "abc'123", socketPath: "/Users/dev/.docker/run/docker.sock"),
                                        exists: { $0 == "/opt/homebrew/bin/docker" })
        #expect(plan.kind == .runInTerminal(script:
            "#!/bin/sh\nexec '/opt/homebrew/bin/docker' -H 'unix:///Users/dev/.docker/run/docker.sock' logs --tail 200 --follow 'abc'\\''123'\n"))
    }

    @Test func startRunsAtOnceDestructiveActionsWaitForConfirmation() async {
        let feed = PreviewDeveloperFeed()
        let vm = DeveloperViewModel(feed: feed)
        let start = DeveloperAction.startContainer(id: "w", name: "shop-worker", runtime: runtime)
        await vm.request(start)
        #expect(feed.actions == [start] && vm.pending == nil)
        let stop = DeveloperAction.stopContainer(id: "d", name: "shop-db", runtime: runtime)
        await vm.request(stop)
        #expect(vm.pending == stop && feed.actions == [start])
        #expect(Confirmation.of(stop).lines.first == "POST /containers/d/stop")
        let quit = DeveloperAction.quitProcess(pid: 42, name: "node", port: 3000)
        await vm.request(quit)
        #expect(vm.pending == quit && Confirmation.of(quit).lines == ["kill -TERM 42", "Frees port 3000"])
    }

    @Test func runtimeDiskCountsInReclaimAndUnknownIsNotZero() async {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        #expect(vm.reclaimableInRuntimes == nil)           // not read: shown as nothing, not zero
        vm.receive(DeveloperPreviewData.update)
        await vm.refreshDisk()
        #expect(vm.disk.count == 1)
        #expect(vm.reclaimableInRuntimes == .measured(904_707_212 + 13_017_088 + 363_021_534 + 222_420_158))
        let empty = DeveloperClientEmpty.disk
        #expect(!empty.reclaimable.isAvailable)
    }

    @Test func logTailComesFromTheFeed() async throws {
        let lines = try await PreviewDeveloperFeed().logTail(containerID: "x", runtime: runtime)
        #expect(lines.count == 2)
    }
}

enum DeveloperClientEmpty { static var disk: RuntimeDisk { DockerClient.emptyDisk } }

@MainActor @Suite struct AppleContainerActionTests {
    let apple = ContainerRuntimeEndpoint(kind: .appleContainer, socketPath: "/usr/local/bin/container", resolvedPath: "/usr/local/bin/container")

    @Test func confirmationsAndLogsUseTheToolsOwnCommands() {
        #expect(Confirmation.of(.stopContainer(id: "db", name: "db", runtime: apple)).lines == ["/usr/local/bin/container stop db", "on Apple container"])
        #expect(Confirmation.of(.restartContainer(id: "db", name: "db", runtime: apple)).lines
                == ["/usr/local/bin/container stop db", "/usr/local/bin/container start db", "on Apple container"])
        #expect(DeveloperOpener.plan(.openLogs(containerID: "db", socketPath: apple.socketPath)).kind
                == .runInTerminal(script: "#!/bin/sh\nexec '/usr/local/bin/container' logs --follow -n 200 'db'\n"))
    }
}
