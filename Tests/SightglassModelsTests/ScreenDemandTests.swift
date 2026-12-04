import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// M2P: what is on screen, as the feeds the performance policy must keep fresh.
@Suite struct ScreenDemandTests {
    @Test func defaultMenuBarNeedsCPUMemoryAndNetwork() {
        let feeds = ScreenDemand.menuBarFeeds(enabled: [.overview], combined: [.cpu, .memory, .download], glyphOnly: false)
        #expect(feeds == [.cpu, .memory, .network])
    }

    @Test func glyphOnlyNeedsWhatTheGlyphFollows() {
        #expect(ScreenDemand.menuBarFeeds(enabled: [.overview], combined: [.gpu, .power, .upload], glyphOnly: true) == [.cpu, .memory])
    }

    @Test func eachValueAndItemMapsToItsFeed() {
        #expect(ScreenDemand.menuBarFeeds(enabled: [.overview], combined: [.temperature, .power, .gpu], glyphOnly: false)
                == [.cpu, .memory, .sensors, .battery, .gpu])
        #expect(ScreenDemand.menuBarFeeds(enabled: [.disk, .power], combined: [], glyphOnly: false) == [.diskSpace, .sensors])
    }

    @Test func panelsNeedTheirFeedsAndTheProcessSweep() {
        #expect(ScreenDemand.visibleFeeds(openPanels: [.cpu], windowShowing: false) == [.cpu, .processes])
        #expect(ScreenDemand.visibleFeeds(openPanels: [.disk], windowShowing: false) == [.diskIO, .diskSpace, .processes])
        #expect(ScreenDemand.visibleFeeds(openPanels: [], windowShowing: true) == Set(Feed.allCases))
        #expect(ScreenDemand.visibleFeeds(openPanels: [.overview], windowShowing: false) == Set(Feed.allCases))
        #expect(ScreenDemand.visibleFeeds(openPanels: [], windowShowing: false).isEmpty)
    }

    @Test func threadsOnlyForTheCPUPanelAndTheWindow() {
        func threads(_ panels: Set<Module>, _ window: Bool) -> Bool {
            ScreenDemand.demand(enabled: [.overview], combined: [.cpu, .memory, .download], glyphOnly: false,
                                menuBarRefresh: 2, openPanels: panels, windowShowing: window).showsThreads
        }
        #expect(threads([.cpu], false))
        #expect(threads([], true))
        #expect(!threads([.memory, .network], false))
        #expect(!threads([], false))
    }

    /// Nothing open: Efficient reads the menu bar every 2 s and nothing faster.
    @Test func menuBarOnlyPlanWakesEveryTwoSeconds() {
        let demand = ScreenDemand.demand(enabled: [.overview], combined: [.cpu, .memory, .download], glyphOnly: false,
                                         menuBarRefresh: 2, openPanels: [], windowShowing: false)
        let plan = PerformancePolicy.plan(mode: .efficient, power: .normal, demand: demand)
        #expect(plan.fastest == 2)
        #expect(plan.interval(.processes) == 30)
    }
}

@MainActor
@Suite struct ResolutionNoteTests {
    @Test func coarsePointsAreNamed() {
        var h = VitalsHistory()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        h.times = (0..<20).map { start.addingTimeInterval(Double($0)) }
        h.cpuTotal = Array(repeating: 0.2, count: 20)
        h.resolution[.cpu] = Array(repeating: 10, count: 10) + Array(repeating: 1, count: 10)
        let text = ResolutionNote.text(h, feed: .cpu, points: 120, mode: .efficient)
        #expect(text?.hasPrefix("10-second points before ") == true)
        #expect(text?.hasSuffix("(Efficient mode)") == true)
    }

    @Test func fineHistoryHasNoNote() {
        var h = VitalsHistory()
        h.times = [Date()]; h.cpuTotal = [0.1]; h.resolution[.cpu] = [1]
        #expect(ResolutionNote.text(h, feed: .cpu, points: 120, mode: .detailed) == nil)
    }
}

@MainActor
@Suite struct MenuBarRefreshTests {
    @Test func efficientRefreshesEveryThreeSecondsAtLeast() {
        let settings = AppSettings(defaults: TestDefaults.suite("sightglass.test.refresh-\(UUID().uuidString)")!)
        settings.performanceMode = .efficient
        settings.menuBarRefresh = 2
        #expect(settings.effectiveMenuBarRefresh == 3)
        settings.menuBarRefresh = 5
        #expect(settings.effectiveMenuBarRefresh == 5)
        settings.performanceMode = .balanced
        settings.menuBarRefresh = 2
        #expect(settings.effectiveMenuBarRefresh == 2)
    }
}
