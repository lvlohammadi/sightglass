import Foundation
import Testing
@testable import SightglassUI

@MainActor
struct UpdateCheckKeysTests {
    let defaults = UserDefaults(suiteName: "sightglass.test.updatekeys.\(UUID().uuidString)")!

    @Test func theTwoChecksKeepSeparateKeys() {
        #expect(UpdateChecker.lastCheckKey != AppUpdatesStore.lastCheckKey)
    }

    @Test func theSharedKeyMovesToBothAndIsRemoved() {
        let old = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(old, forKey: UpdateCheckKeys.legacy)
        let checker = UpdateChecker(defaults: defaults, isEnabled: { true })
        _ = AppUpdatesStore(defaults: defaults)
        #expect(checker.lastCheck == old)
        #expect(defaults.object(forKey: AppUpdatesStore.lastCheckKey) as? Date == old)
        #expect(defaults.object(forKey: UpdateCheckKeys.legacy) == nil)
    }

    @Test func oneCheckNoLongerPostponesTheOther() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(now, forKey: UpdateChecker.lastCheckKey)
        let store = AppUpdatesStore(defaults: defaults)
        #expect(store.lastCheck == nil)
        #expect(AppUpdatesStore.isDue(lastCheck: store.lastCheck, now: now, mode: .balanced, onBattery: false))
    }

    @Test func migrationKeepsANewerValue() {
        let old = Date(timeIntervalSince1970: 1_700_000_000), newer = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(old, forKey: UpdateCheckKeys.legacy)
        defaults.set(newer, forKey: UpdateCheckKeys.appUpdates)
        UpdateCheckKeys.migrate(defaults)
        #expect(defaults.object(forKey: UpdateCheckKeys.appUpdates) as? Date == newer)
        #expect(defaults.object(forKey: UpdateCheckKeys.selfUpdate) as? Date == old)
    }
}
