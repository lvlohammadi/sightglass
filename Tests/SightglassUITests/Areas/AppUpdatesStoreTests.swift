import Foundation
import SightglassEngine
import SightglassPackages
import Testing
@testable import SightglassUI

private func updatesDefaults() -> UserDefaults {
    let name = "sightglass.tests.updates.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name) ?? .standard
    defaults.removePersistentDomain(forName: name)
    return defaults
}

/// Counts checks; answers with the fixture report.
private final class CountingChecker: AppUpdatesChecking, @unchecked Sendable {
    var calls: [Set<UpdateSourceKind>] = []
    func check(sources: Set<UpdateSourceKind>) async -> AppUpdatesReport {
        calls.append(sources)
        return await PreviewAppUpdatesChecker().check(sources: sources)
    }
}

@MainActor @Suite struct AppUpdatesStoreTests {
    @Test func automaticChecksAreSpacedAndPauseOnBatteryInEfficientMode() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(AppUpdatesStore.isDue(lastCheck: nil, now: now, mode: .balanced, onBattery: false))
        #expect(!AppUpdatesStore.isDue(lastCheck: now.addingTimeInterval(-3600), now: now, mode: .balanced, onBattery: false))
        #expect(AppUpdatesStore.isDue(lastCheck: now.addingTimeInterval(-AppUpdatesStore.interval), now: now, mode: .detailed, onBattery: true))
        #expect(!AppUpdatesStore.isDue(lastCheck: nil, now: now, mode: .efficient, onBattery: true))
        #expect(AppUpdatesStore.isDue(lastCheck: nil, now: now, mode: .efficient, onBattery: false))
    }

    @Test func offByDefaultChecksNothing() async {
        let defaults = updatesDefaults()
        let checker = CountingChecker()
        let store = AppUpdatesStore(connections: OutboundConnections(defaults: defaults), checker: checker, defaults: defaults)
        #expect(!store.isOn)
        await store.check()
        await store.checkIfDue()
        #expect(checker.calls.isEmpty)
        #expect(store.updates.isEmpty)
    }

    @Test func checksOnlyTheSourcesSwitchedOn() async {
        let defaults = updatesDefaults()
        let connections = OutboundConnections(defaults: defaults)
        connections.set(.appUpdatesHomebrew, true)
        connections.set(.appUpdatesFeeds, true)
        let checker = CountingChecker()
        let store = AppUpdatesStore(connections: connections, checker: checker, defaults: defaults)
        await store.check()
        #expect(checker.calls == [[.homebrew, .appFeed]])
        #expect(Set(store.updates.map(\.source)) == [.homebrew, .appFeed])
        #expect(store.lastCheck != nil)
        // A second automatic look right after is not due. "Right after" is a minute after the report's
        // own check time, which is fixed: the wall clock would make this fail once that date passes.
        await store.checkIfDue(now: (store.lastCheck ?? Date()).addingTimeInterval(60))
        #expect(checker.calls.count == 1)
        // The report survives a relaunch.
        #expect(AppUpdatesStore(connections: connections, checker: checker, defaults: defaults).updates.count == store.updates.count)
        // Switching a source off hides its rows at once.
        connections.set(.appUpdatesFeeds, false)
        #expect(Set(store.updates.map(\.source)) == [.homebrew])
    }

    @Test func notifiesOnceAndOnlyWhenAskedTo() async {
        let defaults = updatesDefaults()
        let connections = OutboundConnections(defaults: defaults)
        connections.set(.appUpdatesHomebrew, true)
        let store = AppUpdatesStore(connections: connections, checker: CountingChecker(), defaults: defaults)
        var posts: [String] = []
        store.post = { title, _, _ in posts.append(title) }
        await store.check(notify: true)
        #expect(posts.isEmpty, "notifications are off by default")
        defaults.set(true, forKey: AppUpdatesStore.notifyKey)
        defaults.removeObject(forKey: AppUpdatesStore.seenKey)
        await store.check(notify: true)
        #expect(posts.count == 1)
        await store.check(notify: true)
        #expect(posts.count == 1, "the same updates are announced once")
    }

    @Test func confirmationShowsEachActionAndFlagsRunningApps() {
        let updates = AppUpdatesPreviewData.report.updates
        let card = Confirmation.of(updates: updates)
        #expect(card.lines.first?.hasPrefix("Firefox is running") == true)
        #expect(card.lines.contains { $0.contains("/opt/homebrew/bin/brew upgrade --cask firefox") })
        #expect(card.lines.contains { $0.contains("Open System Settings › General › Software Update") })
        #expect(card.verb == "Update")
    }

    @Test func confirmingOpensPagesAndAppsAndNothingRunsBeforeIt() async {
        let defaults = updatesDefaults()
        let store = AppUpdatesStore(connections: OutboundConnections(defaults: defaults), checker: CountingChecker(), defaults: defaults)
        let pageOnly = AppUpdatesPreviewData.report.updates.filter { if case .command = $0.action { false } else { true } }
        var opened: [URL] = []
        store.review(pageOnly)
        #expect(opened.isEmpty)
        await store.confirm(open: { opened.append($0) })
        #expect(opened.count == pageOnly.count)
        #expect(opened.contains(URL(fileURLWithPath: "/Applications/iTerm.app")))
        #expect(store.pending.isEmpty)
    }

    @Test func rowsSayHowOldTheSourceDataIs() {
        let u = AppUpdatesPreviewData.report.updates[0]
        let text = AppUpdatesRows.checked(u, now: AppUpdatesPreviewData.checkedAt.addingTimeInterval(60))
        #expect(text.contains("index from"))
        #expect(AppUpdatesRows.statusLine(UpdateSourceStatus(source: .appStore, state: .skipped("Switched off"), itemsChecked: 0, checkedAt: nil)) == nil)
        #expect(AppUpdatesRows.statusLine(UpdateSourceStatus(source: .appFeed, state: .failed("No app's feed could be read"), itemsChecked: 0, checkedAt: nil))
                == "App's own feed: No app's feed could be read")
    }
}
