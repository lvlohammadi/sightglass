import AppKit
import Foundation
import Synchronization
import Testing
@testable import SightglassUI

@MainActor
@Suite struct ModuleStoreTests {
    @Test func readsOnlyWhileActiveAndGoesStaleAfter() async throws {
        let reads = Mutex(0)
        let store = ModuleStore<Int>(interval: .milliseconds(20)) { reads.withLock { $0 += 1; return $0 } }
        #expect(store.state == .idle)
        store.activate()
        // Utility-priority timers coalesce under load: wait for the second read, up to 15 s.
        let deadline = Date().addingTimeInterval(15)
        while (store.value ?? 0) < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.state == .ready)
        #expect((store.value ?? 0) >= 2)
        store.deactivate()
        let after = reads.withLock { $0 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(reads.withLock { $0 } <= after + 1)   // at most the read in flight
        if case .stale = store.state {} else { Issue.record("expected stale, got \(store.state)") }
    }

    @Test func twoViewersKeepItRunningUntilBothLeave() async throws {
        let store = ModuleStore<Int>(interval: .seconds(60)) { 1 }
        store.activate(); store.activate()
        store.deactivate()
        #expect(store.viewers == 1)
        store.deactivate()
        #expect(store.viewers == 0)
    }

    @Test func aFailedReadIsUnavailableWithItsReason() async {
        let store = ModuleStore<Int>(interval: .seconds(60)) { throw StoreError.unavailable("No recorded history yet") }
        await store.refresh()
        #expect(store.state == .unavailable(reason: "No recorded history yet"))
    }
}

/// The main window runs its content under a transparent title bar, and `--render` frames the
/// window the same way, so the gallery shows the window's real top edge.
@MainActor
@Suite struct MainWindowChromeTests {
    @Test func contentRunsUnderTheTitleBar() {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        MainWindowChrome.apply(to: window)
        #expect(window.styleMask.contains(.fullSizeContentView))
        #expect(window.titlebarAppearsTransparent)
        #expect(window.titleVisibility == .hidden)
    }

    @Test func galleryDrawsTheTopOfTheWindow() {
        let names = GalleryRegistry.all.filter { $0.frame == .mainWindow }.map(\.name)
        #expect(names.contains("window-overview") && names.contains("window-ai"))
    }
}

@Suite struct LazyBoxTests {
    /// Monitors are built on the first read only: a store that is never shown starts nothing
    /// (the network monitor opened the per-connection statistics feed when it was built).
    @Test func buildsOnFirstReadOnce() {
        let made = Mutex(0)
        let box = LazyBox { made.withLock { $0 += 1; return $0 } }
        #expect(!box.isMade)
        #expect(made.withLock { $0 } == 0)
        #expect(box.value == 1)
        #expect(box.value == 1)
        #expect(made.withLock { $0 } == 1)
    }

    @MainActor @Test func storesBuildNoMonitorUntilRead() {
        let stores = ModuleStores()
        #expect(stores.network.state == .idle)
        #expect(stores.developer.state == .idle)
    }
}
