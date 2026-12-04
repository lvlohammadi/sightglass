import AppKit
import Foundation
import SightglassDeveloper
import SightglassEngine
import SwiftUI
import Testing
@testable import SightglassUI

@MainActor @Suite struct DeveloperPanelTests {
    @Test func rowsFromPreviewData() throws {
        let rows = DeveloperRows(update: DeveloperPreviewData.update, query: "")
        #expect(rows.agents.map(\.tool) == ["Claude Code", "Codex"])
        #expect(rows.agents.map(\.waiting) == [false, true])
        // Only the merged, idle, clean linked worktree may be removed.
        #expect(rows.worktrees.filter(\.removable).map(\.id) == ["/Users/dev/shop-wt/checkout"])
        let search = try #require(rows.worktrees.first { $0.id.hasSuffix("search") })
        #expect(search.state == .active && search.status == "3 changed · ↑2")
        #expect(rows.worktrees.first { $0.id.hasSuffix("infra") }?.status == "↑1 · ↓4")
        #expect(rows.containers.map(\.name) == ["shop-cache", "shop-db", "shop-worker"])
        #expect(rows.containers.last?.cpu.state == .unavailable("Not running"))
        #expect(rows.ports.filter(\.reachable).map(\.port) == [5432])
    }

    @Test func searchFiltersEverySection() {
        let rows = DeveloperRows(update: DeveloperPreviewData.update, query: "checkout")
        #expect(rows.worktrees.map(\.id) == ["/Users/dev/shop-wt/checkout"])
        #expect(rows.agents.isEmpty && rows.containers.isEmpty && rows.ports.isEmpty)
        #expect(DeveloperRows(update: DeveloperPreviewData.update, query: "6379").ports.map(\.port) == [6379])
        #expect(DeveloperRows(update: nil, query: "").isEmpty)
    }

    @Test func phasesAndLifecycle() async throws {
        let feed = PreviewDeveloperFeed()
        let vm = DeveloperViewModel(feed: feed)
        #expect(vm.phase == .loading && !vm.isActive)
        vm.activate()
        for _ in 0..<100 where vm.phase == .loading { try await Task.sleep(for: .milliseconds(5)) }
        #expect(vm.phase == .ready && vm.update != nil)
        vm.checkStale(now: Date().addingTimeInterval(30))
        guard case .stale = vm.phase else { Issue.record("not stale"); return }
        vm.deactivate()
        #expect(!vm.isActive)
        vm.markUnavailable("Docker is not running")
        #expect(vm.phase == .unavailable("Docker is not running"))
    }

    @Test func retryReadsAgainAfterAFailure() async throws {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        vm.markUnavailable("Docker is not running")
        vm.retry()
        #expect(vm.isActive)
        for _ in 0..<100 where vm.phase != .ready { try await Task.sleep(for: .milliseconds(5)) }
        #expect(vm.phase == .ready)
        vm.deactivate()
    }

    @Test func actionsRunOnlyAfterConfirmation() async {
        let feed = PreviewDeveloperFeed()
        let vm = DeveloperViewModel(feed: feed)
        let action = DeveloperAction.removeWorktree(path: "/Users/dev/shop-wt/checkout", branch: "fix/checkout")
        vm.pending = action
        #expect(feed.actions.isEmpty)
        let c = Confirmation.of(action)
        #expect(c.lines.first == "git -C /Users/dev/shop-wt/checkout worktree remove /Users/dev/shop-wt/checkout" && c.irreversible && c.verb == "Remove")
        await vm.confirm()
        #expect(feed.actions == [action] && vm.pending == nil)
        // Restart names the exact request and runtime.
        let restart = Confirmation.of(.restartContainer(id: "abcdef1234567890", name: "shop-db", runtime: DeveloperPreviewData.runtime))
        #expect(restart.lines == ["POST /containers/abcdef123456/restart", "on Docker Desktop"])
    }

    @Test func rendersLightAndDark() throws {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed())
        vm.receive(DeveloperPreviewData.update)
        try DeveloperRender.write(DeveloperPanelContent(vm: vm, openArea: { _ in }), name: "developer-panel")
        let loading = DeveloperViewModel(feed: PreviewDeveloperFeed(nil))
        try DeveloperRender.write(DeveloperPanelContent(vm: loading, openArea: { _ in }), name: "developer-panel-loading")
    }
}

/// Writes PNGs to `SIGHTGLASS_RENDER_DIR` (skipped when unset), framed like the app's gallery.
@MainActor enum DeveloperRender {
    static func write<V: View>(_ view: V, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["SIGHTGLASS_RENDER_DIR"] else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (scheme, appearance) in [(ColorScheme.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
            let framed = view
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(scheme == .dark ? Color(red: 0.12, green: 0.125, blue: 0.15) : Color(red: 0.98, green: 0.985, blue: 1)))
                .padding(24)
                .background(scheme == .dark ? Color.black : Color(white: 0.85))
                .environment(\.colorScheme, scheme)
                .environment(\.isSnapshot, true)
            var data: Data?
            NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                let r = ImageRenderer(content: framed)
                r.scale = 2
                if let image = r.cgImage { data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) }
            }
            try data?.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(scheme == .dark ? "dark" : "light").png"))
        }
    }
}
