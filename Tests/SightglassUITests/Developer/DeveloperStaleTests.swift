import Foundation
import SightglassDeveloper
import Testing
@testable import SightglassUI

/// Yields fixed events, then stays open like a live feed, or ends so a test can wait for the
/// model to have handled every event.
final class ScriptedDeveloperFeed: DeveloperFeed {
    let events: [DeveloperEvent]
    let ends: Bool
    init(_ events: [DeveloperEvent], ends: Bool = false) { self.events = events; self.ends = ends }

    func snapshots() -> AsyncStream<DeveloperEvent> {
        let events = events, ends = ends
        return AsyncStream { continuation in
            for event in events { continuation.yield(event) }
            if ends { continuation.finish() }
        }
    }

    func perform(_ action: DeveloperAction) async throws {}
}

/// Values that stop updating are marked stale; a slow read or a reopened view is not.
@MainActor @Suite struct DeveloperStaleTests {
    private let update = DeveloperPreviewData.update
    private let start = DeveloperPreviewData.now

    @Test func aFeedThatStopsUpdatingIsMarkedStaleFromItsOwnTick() async throws {
        // One update, then the feed only reports, long after, that it has nothing new. The feed
        // ends after that, so waiting for the model's reading task means both were handled: no
        // polling, whatever the runner's load.
        let vm = DeveloperViewModel(feed: ScriptedDeveloperFeed([.update(update), .idle(.distantFuture)], ends: true))
        vm.activate()
        await vm.task?.value
        guard case .stale = vm.phase else { Issue.record("not stale: \(vm.phase)"); return }
        // The values stay on screen, and the next update makes them current again.
        #expect(vm.update != nil)
        vm.receive(update)
        #expect(vm.phase == .ready)
        vm.deactivate()
    }

    @Test func anIdleTickPastTheThresholdMarksTheValuesStale() {
        let vm = DeveloperViewModel(feed: ScriptedDeveloperFeed([]))
        let at = Date()
        vm.receive(update, at: at)
        vm.feedIsIdle(at: at.addingTimeInterval(5))
        #expect(vm.phase == .ready)
        vm.feedIsIdle(at: at.addingTimeInterval(60))
        guard case .stale(let since) = vm.phase else { Issue.record("not stale: \(vm.phase)"); return }
        #expect(since == at)
    }

    @Test func aTickSoonAfterAnUpdateLeavesTheValuesCurrent() async throws {
        // The tick is five seconds after the update as the model received it, however late that is.
        let vm = DeveloperViewModel(feed: ScriptedDeveloperFeed([.update(update)], ends: true))
        vm.activate()
        await vm.task?.value
        vm.feedIsIdle(at: Date().addingTimeInterval(5))
        #expect(vm.phase == .ready)
        vm.deactivate()
    }

    @Test func staleComesAfterTenSecondsWithoutAnUpdate() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed(nil))
        vm.receive(update, at: start)
        vm.receive(update, at: start.addingTimeInterval(2))
        #expect(vm.staleThreshold == 10)
        vm.checkStale(now: start.addingTimeInterval(11))
        #expect(vm.phase == .ready)
        vm.checkStale(now: start.addingTimeInterval(13))
        #expect(vm.phase == .stale(since: start.addingTimeInterval(2)))
        vm.receive(update, at: start.addingTimeInterval(14))
        #expect(vm.phase == .ready)
    }

    @Test func aMacWhoseReadsAreSlowIsNotStaleBetweenTwoOfThem() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed(nil))
        vm.receive(update, at: start)
        vm.receive(update, at: start.addingTimeInterval(12))
        // Three times the slowest of the last few reads.
        #expect(vm.staleThreshold == 36)
        vm.checkStale(now: start.addingTimeInterval(32))
        #expect(vm.phase == .ready)
        vm.checkStale(now: start.addingTimeInterval(52))
        #expect(vm.phase == .stale(since: start.addingTimeInterval(12)))
        // Only the last few reads count: once they are quick again, so is the check.
        for step in 1...7 { vm.receive(update, at: start.addingTimeInterval(52 + Double(step) * 2)) }
        #expect(vm.staleThreshold == 10)
    }

    @Test func valuesKeptFromAnEarlierOpeningAreNotStaleTheMomentTheViewReopens() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed(nil))
        let earlier = Date().addingTimeInterval(-600)
        vm.receive(update, at: earlier)
        vm.activate()
        // The wait is counted from the reopening, and the mark still names the real last update.
        vm.checkStale(now: Date().addingTimeInterval(5))
        #expect(vm.phase == .ready)
        vm.checkStale(now: Date().addingTimeInterval(30))
        #expect(vm.phase == .stale(since: earlier))
        vm.deactivate()
    }

    @Test func aRenderWithFixedDataIsNeverMarkedStale() {
        let vm = DeveloperViewModel(feed: PreviewDeveloperFeed(nil))
        vm.receive(update, at: start)
        vm.watchesForStale = false
        vm.feedIsIdle(at: start.addingTimeInterval(600))
        #expect(vm.phase == .ready)
        vm.watchesForStale = true
        vm.feedIsIdle(at: start.addingTimeInterval(600))
        #expect(vm.phase == .stale(since: start))
    }
}
