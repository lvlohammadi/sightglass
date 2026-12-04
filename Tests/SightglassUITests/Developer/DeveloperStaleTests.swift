import Foundation
import SightglassDeveloper
import Testing
@testable import SightglassUI

/// Yields fixed events, then stays open like a live feed.
final class ScriptedDeveloperFeed: DeveloperFeed {
    let events: [DeveloperEvent]
    init(_ events: [DeveloperEvent]) { self.events = events }

    func snapshots() -> AsyncStream<DeveloperEvent> {
        let events = events
        return AsyncStream { continuation in
            for event in events { continuation.yield(event) }
        }
    }

    func perform(_ action: DeveloperAction) async throws {}
}

/// Values that stop updating are marked stale; a slow read or a reopened view is not.
@MainActor @Suite struct DeveloperStaleTests {
    private let update = DeveloperPreviewData.update
    private let start = DeveloperPreviewData.now

    @Test func aFeedThatStopsUpdatingIsMarkedStaleFromItsOwnTick() async throws {
        // One update, then the feed only reports, long after, that it has nothing new. Far ahead, not
        // a minute on: on a busy runner the events can reach the model more than a minute after this line.
        let vm = DeveloperViewModel(feed: ScriptedDeveloperFeed([.update(update), .idle(.distantFuture)]))
        vm.activate()
        // The feed's events reach the model on the main actor, which other tests can hold for many
        // seconds on a busy runner; the rule itself is checked without that wait below.
        let deadline = Date().addingTimeInterval(60)
        while vm.phase == .loading || vm.phase == .ready, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        guard case .stale = vm.phase else { Issue.record("not stale"); return }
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
        let vm = DeveloperViewModel(feed: ScriptedDeveloperFeed([.update(update), .idle(Date().addingTimeInterval(5))]))
        vm.activate()
        for _ in 0..<200 where vm.phase == .loading { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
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
