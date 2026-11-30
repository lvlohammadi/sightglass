import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

@MainActor @Suite struct WindowShellTests {
    @Test func backAndForwardFollowTheAreasVisited() {
        let state = WindowState()
        #expect(!state.canGoBack && !state.canGoForward)
        state.area = .timeline
        state.area = .disk
        state.area = .disk   // the same area again is not a step
        #expect(state.back == [.overview, .timeline])
        state.goBack()
        #expect(state.area == .timeline && state.canGoForward)
        state.goBack()
        #expect(state.area == .overview && !state.canGoBack)
        state.goForward()
        #expect(state.area == .timeline)
        // Going somewhere new clears forward, as a browser does.
        state.area = .alerts
        #expect(!state.canGoForward)
        #expect(state.back == [.overview, .timeline])
    }

    @Test func historyIsBounded() {
        let state = WindowState()
        for i in 0..<120 { state.area = i % 2 == 0 ? .apps : .insights }
        #expect(state.back.count == WindowState.historyLimit)
    }

    @Test func breadcrumbAndRangeBelongToDetailViews() {
        #expect(WindowNavigation.parent(of: .disk) == .overview)
        #expect(WindowNavigation.parent(of: .memory) == .overview)
        #expect(WindowNavigation.parent(of: .timeline) == nil)
        #expect(WindowNavigation.followsRange(.power) && !WindowNavigation.followsRange(.apps))
    }

    @Test func volumesStartupFirstInFinderUnits() {
        let volumes = [
            VolumeSpace(name: "Backup", mountPoint: "/Volumes/Backup", totalBytes: 2_000_000_000_000, availableBytes: 500_000_000_000,
                        purgeableBytes: .unavailable("Not read"), isBoot: false),
            VolumeSpace(name: "Macintosh HD", mountPoint: "/", totalBytes: 494_000_000_000, availableBytes: 61_800_000_000,
                        purgeableBytes: .measured(9_000_000_000), isBoot: true),
        ]
        let rows = VolumeRow.rows(volumes)
        #expect(rows.map(\.name) == ["Macintosh HD", "Backup"])
        #expect(rows[0].free == "61.8 GB" && rows[0].capacity == "494 GB" && rows[0].used == "432 GB")
        #expect(rows[1].purgeable.text == "—", "unread purgeable space is a dash, never 0")
        #expect(abs(rows[1].usedFraction - 0.75) < 1e-9)
    }
}

@MainActor @Suite struct FocusRingTests {
    @Test func ringIsTwoPointsWide() {
        #expect(FocusRing.width == 2)
    }
}
