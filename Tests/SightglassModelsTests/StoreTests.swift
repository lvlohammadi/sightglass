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
        try await Task.sleep(for: .milliseconds(120))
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
